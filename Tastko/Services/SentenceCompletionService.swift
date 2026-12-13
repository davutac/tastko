import Foundation
import Observation

// MARK: - Sentence Completion Service
@Observable @MainActor
final class SentenceCompletionService {
    private(set) var suggestions: [String] = []
    private(set) var isGenerating = false
    private(set) var error: String?
    @ObservationIgnored private var scheduledRequest: Task<Void, Never>?
    @ObservationIgnored private var requests: [Int: Task<Void, Never>] = [:]
    @ObservationIgnored private var nextRequestID = 0
    @ObservationIgnored private var newestPublishedID = -1
    @ObservationIgnored private var revision = 0
    @ObservationIgnored private var running = false
    @ObservationIgnored private var displayedContext: PredictionContext?
    @ObservationIgnored private var lastContext: PredictionContext?
    @ObservationIgnored private var lastSelection: AIProviderSelection?
    @ObservationIgnored private let context: () -> PredictionContext?
    @ObservationIgnored private let selection: () -> AIProviderSelection?
    @ObservationIgnored private let generate: (String) async throws -> String
    @ObservationIgnored private let insert: (String, PredictionContext) -> Bool
    @ObservationIgnored private let minimumInterval: Duration
    @ObservationIgnored private let maximumConcurrentRequests: Int
    @ObservationIgnored private var lastStarted: ContinuousClock.Instant?
    @ObservationIgnored private var requestedContext: PredictionContext?

    private struct CacheKey: Hashable {
        let context: String
        let language: String
        let selection: AIProviderSelection
    }
    private static let cacheCapacity = 16
    @ObservationIgnored private var completionCache: [CacheKey: [String]] = [:]
    @ObservationIgnored private var completionCacheOrder: [CacheKey] = []

    // MARK: - Initialization
    init(
        minimumInterval: Duration = .milliseconds(250),
        maximumConcurrentRequests: Int = 2,
        context: @escaping () -> PredictionContext?,
        selection: @escaping () -> AIProviderSelection?,
        generate: @escaping (String) async throws -> String,
        insert: @escaping (String, PredictionContext) -> Bool
    ) {
        precondition(maximumConcurrentRequests > 0)
        self.maximumConcurrentRequests = maximumConcurrentRequests
        self.minimumInterval = minimumInterval
        self.context = context
        self.selection = selection
        self.generate = generate
        self.insert = insert
    }

    // MARK: - Lifecycle
    func start() {
        guard !running else { return }
        running = true
        observe()
    }

    func stop() {
        running = false
        cancel()
        lastContext = nil
        lastSelection = nil
    }

    // MARK: - Instruction Changes
    func instructionsDidChange() {
        completionCache.removeAll()
        completionCacheOrder.removeAll()
        cancel()
        lastContext = nil
        guard running else { return }
        update(context: context(), selection: selection())
    }

    private func observe() {
        guard running else { return }
        let snapshot = withObservationTracking {
            (context(), selection())
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.observe() }
        }
        update(context: snapshot.0, selection: snapshot.1)
    }

    // MARK: - Generation
    private func update(context next: PredictionContext?, selection selected: AIProviderSelection?)
    {
        guard next != lastContext || selected != lastSelection else { return }
        let previous = lastContext
        let providerChanged = selected != lastSelection
        lastContext = next
        lastSelection = selected
        guard let next, let selected, Self.canComplete(next) else {
            cancel()
            return
        }
        if providerChanged || previous.map({ !Self.canContinue(from: $0, to: next) }) == true {
            cancel()
        }
        else if let displayedContext, !suggestions.isEmpty {
            let nextSuggestions: [String] = suggestions.compactMap { suffix in
                let completed = displayedContext.input.context + suffix
                guard completed.hasPrefix(next.input.context) else { return nil }
                let remaining = String(completed.dropFirst(next.input.context.count))
                return remaining.allSatisfy({ $0.isWhitespace || $0.isNewline })
                    ? nil : remaining
            }
            if suggestions != nextSuggestions { suggestions = nextSuggestions }
            self.displayedContext = nextSuggestions.isEmpty ? nil : next
        }
        if error != nil { error = nil }
        let key = CacheKey(
            context: next.input.context,
            language: next.input.language,
            selection: selected
        )
        if let cached = completionCache[key] {
            cancel()
            if suggestions != cached { suggestions = cached }
            displayedContext = next
            requestedContext = next
            return
        }
        schedule()
    }

    private static func canComplete(_ context: PredictionContext) -> Bool {
        guard context.input.isAtEnd else { return false }
        var letters = 0
        for character in context.input.context where character.isLetter {
            letters += 1
            if letters >= 3 { return true }
        }
        return false
    }

    private static func canContinue(from previous: PredictionContext, to current: PredictionContext)
        -> Bool
    {
        guard current.input.isAtEnd,
            current.input.language == previous.input.language,
            current.hasSameSession(as: previous)
        else { return false }
        if let before = previous.value.text, let after = current.value.text {
            guard after.utf8.count >= before.utf8.count, after.hasPrefix(before) else {
                return false
            }
            return true
        }
        return current.input.context.utf8.count >= previous.input.context.utf8.count
            && current.input.context.hasPrefix(previous.input.context)
    }

    // MARK: - Request Scheduling
    private func schedule() {
        guard running, scheduledRequest == nil, requests.count < maximumConcurrentRequests,
            let next = lastContext, let selected = lastSelection,
            Self.canComplete(next), next != requestedContext
        else { return }
        let deadline = lastStarted.map { $0.advanced(by: minimumInterval) } ?? .now
        let token = revision
        scheduledRequest = Task { [weak self] in
            do { try await Task.sleep(until: deadline, clock: .continuous) }
            catch { return }
            guard let self, self.revision == token, !Task.isCancelled else { return }
            self.scheduledRequest = nil
            guard let current = self.context(), Self.canComplete(current),
                current != self.requestedContext, self.selection() == selected
            else { return }
            self.launch(context: current, selection: selected)
        }
    }

    // MARK: - Concurrent Requests
    private func launch(context current: PredictionContext, selection selected: AIProviderSelection)
    {
        let id = nextRequestID
        nextRequestID += 1
        let token = revision
        requestedContext = current
        lastStarted = .now
        requests[id] = Task { [weak self] in
            guard let self else { return }
            defer {
                self.requests[id] = nil
                self.updateGenerating()
                self.schedule()
            }
            do {
                try Task.checkCancellation()
                let output = try await self.generate(current.input.context)
                try Task.checkCancellation()
                guard self.revision == token, id > self.newestPublishedID,
                    let latest = self.context(), self.selection() == selected,
                    Self.canContinue(from: current, to: latest)
                else { return }
                let decoded = Self.decodeCandidates(from: output)
                let candidates = Self.completions(
                    fromDecoded: decoded,
                    input: latest.input.context
                )
                guard !candidates.isEmpty else {
                    if self.suggestions.isEmpty && latest == current {
                        if self.error != "No completion available" {
                            self.error = "No completion available"
                        }
                    }
                    return
                }
                let cachedSuggestions =
                    latest.input.context == current.input.context
                    ? candidates
                    : Self.completions(fromDecoded: decoded, input: current.input.context)
                self.storeCachedCompletion(
                    cachedSuggestions,
                    for: CacheKey(
                        context: current.input.context,
                        language: current.input.language,
                        selection: selected
                    )
                )
                self.cancelOlderRequests(than: id)
                if self.suggestions != candidates { self.suggestions = candidates }
                self.displayedContext = latest
                if self.error != nil { self.error = nil }
            }
            catch {
                guard self.revision == token, !Task.isCancelled, id > self.newestPublishedID else {
                    return
                }
                let message = error.localizedDescription
                if self.error != message { self.error = message }
            }
        }
        updateGenerating()
    }

    private func storeCachedCompletion(_ suggestions: [String], for key: CacheKey) {
        if completionCache[key] == nil {
            completionCacheOrder.append(key)
            if completionCacheOrder.count > Self.cacheCapacity {
                let evicted = completionCacheOrder.removeFirst()
                completionCache.removeValue(forKey: evicted)
            }
        }
        completionCache[key] = suggestions
    }

    // MARK: - Result Ordering
    private func cancelOlderRequests(than id: Int) {
        newestPublishedID = id
        for (olderID, request) in requests where olderID < id { request.cancel() }
    }

    private func updateGenerating() {
        let next = requests.values.contains { !$0.isCancelled }
        if isGenerating != next { isGenerating = next }
    }

    private func cancel() {
        revision += 1
        scheduledRequest?.cancel()
        scheduledRequest = nil
        for request in requests.values { request.cancel() }
        requestedContext = nil
        if !suggestions.isEmpty { suggestions = [] }
        displayedContext = nil
        if isGenerating { isGenerating = false }
        if error != nil { error = nil }
    }

    // MARK: - Insertion
    @discardableResult
    func accept(_ suggestion: String) -> Bool {
        guard suggestions.contains(suggestion), let displayedContext,
            context() == displayedContext, selection() == lastSelection
        else { return false }
        let accepted = insert(suggestion, displayedContext)
        cancel()
        requestedContext = lastContext
        return accepted
    }

    // MARK: - Response Validation
    static func completions(from output: String, input: String) -> [String] {
        completions(fromDecoded: decodeCandidates(from: output), input: input)
    }

    private static func decodeCandidates(from output: String) -> [String] {
        guard let data = output.data(using: .utf8),
            let candidates = try? JSONDecoder().decode([String].self, from: data)
        else { return [] }
        return candidates
    }

    private static func completions(fromDecoded candidates: [String], input: String) -> [String] {
        let inputUTF8Count = input.utf8.count
        for candidate in candidates {
            guard candidate.utf8.count > inputUTF8Count, candidate.hasPrefix(input) else {
                continue
            }
            let suffixStart = candidate.utf8.index(candidate.startIndex, offsetBy: inputUTF8Count)
            let suffixSlice = candidate[suffixStart...]
            var nonWhitespace = false
            var charCount = 0
            var valid = true
            for ch in suffixSlice {
                if ch.isNewline {
                    valid = false
                    break
                }
                charCount += 1
                if charCount > 240 {
                    valid = false
                    break
                }
                if !ch.isWhitespace { nonWhitespace = true }
            }
            guard valid, nonWhitespace,
                !suffixSlice.unicodeScalars.contains(where: {
                    $0.properties.generalCategory == .control
                })
            else { continue }
            return [String(suffixSlice)]
        }
        return []
    }
}
