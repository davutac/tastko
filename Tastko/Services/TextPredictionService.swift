import AppKit
import Defaults
import Observation

// MARK: - TextPredictionService
@Observable
@MainActor
final class TextPredictionService {
    /// Native words that keep their positions ahead of contextual AI words.
    static let leadingNativeSuggestions = 3
    /// Fallback refresh for fields that do not report their own changes.
    static let pollInterval: Duration = .milliseconds(250)
    /// Fallback refresh for fields that report changes. Input events refresh on their
    /// own, so this only catches changes nothing reports, such as dictation.
    static let notifiedPollInterval: Duration = .seconds(1)

    static let shared: TextPredictionService = {
        let keyboard = KeyboardService.shared
        let contextProvider = AccessibilityPredictionContextProvider(
            focusMatches: AccessibilityPredictionContextProvider.accessibilityFocusMatches
        )
        keyboard.typingObserver = contextProvider
        let service = TextPredictionService(
            contextProvider: contextProvider,
            nativeProvider: NativeWordPredictionProvider(),
            modelProvider: FoundationWordPredictionProvider(),
            language: {
                KeyboardLanguageService.shared.selectedLanguage?.languageCodes.first
                    ?? Locale.current.identifier
            },
            enabled: { Defaults[.textPredictionEnabled] },
            shortcutsActive: {
                let shortcuts: CGEventFlags = [
                    .maskCommand, .maskAlternate, .maskControl, .maskSecondaryFn,
                ]
                let physical = CGEventSource.flagsState(.combinedSessionState)
                return !physical.intersection(shortcuts).isEmpty
                    || keyboard.effectiveModifiers.contains {
                        !$0.modifiers.intersection([.command, .option, .control, .function]).isEmpty
                    }
            },
            insert: { insertion, target in
                try keyboard.insertPrediction(
                    insertion.text,
                    deletingBackward: insertion.deleteBackwardCount,
                    into: target
                )
            }
        )
        keyboard.inputDidChange = { [weak service] in service?.keyboardDidChange() }
        return service
    }()

    @ObservationIgnored private var needsRefresh = true
    private(set) var completionContext: PredictionContext?
    private(set) var suggestions: [String] = []
    private(set) var typedPrefix = ""
    private(set) var hasTextContext = false
    private(set) var isRunning = false

    @ObservationIgnored private let contextProvider: any PredictionContextProviding
    @ObservationIgnored private let nativeProvider: any NativeWordPredicting
    @ObservationIgnored private let modelProvider: any ModelWordPredicting
    @ObservationIgnored private let language: () -> String
    @ObservationIgnored private let enabled: () -> Bool
    @ObservationIgnored private let shortcutsActive: () -> Bool
    @ObservationIgnored private let insert:
        (PredictionInsertion, FocusedKeyboardTarget) throws -> Void
    @ObservationIgnored private let debounce: Duration
    @ObservationIgnored private var displayedContext: PredictionContext?
    @ObservationIgnored private var revision = 0
    @ObservationIgnored private var nativeWords: [String] = []
    @ObservationIgnored private var modelWords: [String] = []
    @ObservationIgnored private var nativePending = false
    @ObservationIgnored private var modelPending = false
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var nativeTask: Task<Void, Never>?
    @ObservationIgnored private var debounceTask: Task<Void, Never>?
    @ObservationIgnored private var modelTask: Task<Void, Never>?
    @ObservationIgnored private var pendingModel: (revision: Int, input: PredictionInput)?
    @ObservationIgnored private var lastAvailability: String?
    @ObservationIgnored private var lastPrewarmedLanguage: String?
    @ObservationIgnored private var automaticSpace: PredictionSpace?
    @ObservationIgnored private var swipeAlternatives: SwipeAlternatives?

    // MARK: - Initialization
    init(
        contextProvider: any PredictionContextProviding,
        nativeProvider: any NativeWordPredicting,
        modelProvider: any ModelWordPredicting,
        language: @escaping () -> String,
        enabled: @escaping () -> Bool,
        shortcutsActive: @escaping () -> Bool,
        debounce: Duration = .milliseconds(150),
        insert: @escaping (PredictionInsertion, FocusedKeyboardTarget) throws -> Void
    ) {
        self.contextProvider = contextProvider
        self.nativeProvider = nativeProvider
        self.modelProvider = modelProvider
        self.language = language
        self.enabled = enabled
        self.shortcutsActive = shortcutsActive
        self.debounce = debounce
        self.insert = insert
    }

    // MARK: - Availability
    var modelStatus: String {
        modelProvider.unavailableReason(language: language())
            ?? "On-device AI predictions are ready."
    }

    // MARK: - Lifecycle
    func start(polling: Bool = true) {
        guard !isRunning, enabled() else { return }
        isRunning = true
        let currentLanguage = language()
        prewarmNativeIfNeeded(language: currentLanguage)
        contextProvider.startObserving { [weak self] in self?.scheduleRefresh() }
        refresh()
        if modelTask == nil, modelProvider.unavailableReason(language: currentLanguage) == nil {
            modelProvider.prewarm()
        }
        guard polling else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: self?.pollInterval ?? Self.pollInterval) }
                catch { return }
                self?.refresh()
            }
        }
    }

    private func prewarmNativeIfNeeded(language: String) {
        guard lastPrewarmedLanguage != language else { return }
        lastPrewarmedLanguage = language
        nativeProvider.prewarm(language: language)
    }

    /// Each poll copies the field's text, so poll less while the field reports changes.
    var pollInterval: Duration {
        contextProvider.receivesChangeNotifications ? Self.notifiedPollInterval : Self.pollInterval
    }

    func stop() {
        if isRunning { isRunning = false }
        pollTask?.cancel()
        pollTask = nil
        refreshTask?.cancel()
        refreshTask = nil
        lastPrewarmedLanguage = nil
        contextProvider.stopObserving()
        invalidate()
        // An uncancellable provider may still be finishing. Its worker owns cleanup.
        if modelTask == nil { modelProvider.reset() }
    }

    // MARK: - Context Refresh
    func refresh() {
        guard isRunning else { return }
        guard enabled() else {
            stop()
            return
        }
        guard !shortcutsActive() else {
            invalidate()
            return
        }
        let language = language()
        // Switching the spell checker's language takes a moment before it predicts.
        prewarmNativeIfNeeded(language: language)
        let started = ContinuousClock.now
        let next = contextProvider.capture(language: language)
        if next != nil { PredictionTiming.record("context", since: started) }
        if replaceAutomaticSpace(before: next) { return }
        if keepSwipeAlternatives(next) { return }
        guard let next else {
            // A keypress may already have invalidated context while keeping its words.
            // Missing context must also clear that preserved presentation.
            invalidate()
            return
        }
        let availability = modelProvider.unavailableReason(language: language)
        guard needsRefresh || next != completionContext || availability != lastAvailability else {
            return
        }
        let sameSession =
            (completionContext ?? displayedContext).map { next.continuesPresentation(of: $0) }
            ?? false
        invalidate(keepingPresentation: sameSession)
        // Keep only preserved words that the new context can still accept.
        if !suggestions.isEmpty {
            let acceptable = suggestions.filter { next.acceptance(for: $0) != nil }
            if acceptable != suggestions { suggestions = acceptable }
        }
        if typedPrefix != next.input.prefix { typedPrefix = next.input.prefix }
        lastAvailability = availability
        if completionContext != next { completionContext = next }
        needsRefresh = false
        if !hasTextContext { hasTextContext = true }
        nativePending = true
        modelPending = availability == nil
        let revision = revision
        nativeTask = Task { [weak self, nativeProvider] in
            guard !Task.isCancelled else { return }
            let started = ContinuousClock.now
            let words = await nativeProvider.predictions(for: next.input)
            guard !Task.isCancelled, let self, self.revision == revision, self.isRunning else {
                return
            }
            PredictionTiming.record("native", since: started)
            self.nativePending = false
            self.nativeWords = next.input.validated(
                words,
                limit: PredictionInput.maximumSuggestions
            )
            self.publish()
        }
        guard availability == nil else { return }
        debounceTask = Task { [weak self, debounce] in
            do { try await Task.sleep(for: debounce) }
            catch { return }
            guard let self, self.revision == revision, self.isRunning else { return }
            self.pendingModel = (revision, next.input)
            self.runPendingModel()
        }
    }

    func keyboardDidChange() {
        guard isRunning else { return }
        invalidate(keepingPresentation: true)
        // Posted keyboard events are applied asynchronously by the receiving application.
        scheduleRefresh(delay: .milliseconds(20))
    }

    private func scheduleRefresh(delay: Duration = .zero) {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            do { try await Task.sleep(for: delay) }
            catch { return }
            self?.refresh()
        }
    }

    // MARK: - Model Worker
    private func runPendingModel() {
        guard modelTask == nil, let pendingModel, isRunning else { return }
        self.pendingModel = nil
        modelTask = Task { [weak self, modelProvider] in
            let started = ContinuousClock.now
            do {
                let words = try await modelProvider.predictions(for: pendingModel.input) {
                    [weak self] words in
                    guard !Task.isCancelled, let self, self.isRunning,
                        self.revision == pendingModel.revision
                    else { return }
                    let validWords = pendingModel.input.validated(
                        words,
                        limit: PredictionInput.maximumSuggestions
                    )
                    if validWords == self.modelWords { return }
                    if self.modelWords.isEmpty, !validWords.isEmpty {
                        PredictionTiming.record("model-first", since: started)
                    }
                    self.modelWords = validWords
                    self.publish()
                }
                if !Task.isCancelled, let self, self.isRunning,
                    self.revision == pendingModel.revision
                {
                    PredictionTiming.record("model", since: started)
                    self.modelWords = pendingModel.input.validated(
                        words,
                        limit: PredictionInput.maximumSuggestions
                    )
                }
            }
            catch {
                // Native completions remain available on refusal, cancellation, or generation failure.
            }
            if let self, self.isRunning, self.revision == pendingModel.revision {
                self.modelPending = false
                self.publish()
            }
            modelProvider.reset()
            guard let self else { return }
            self.modelTask = nil
            if self.pendingModel != nil {
                self.runPendingModel()
            }
            else if self.isRunning, self.enabled(),
                modelProvider.unavailableReason(language: self.language()) == nil
            {
                modelProvider.prewarm()
            }
        }
    }

    // MARK: - Publication
    private func publish() {
        guard let context = completionContext else { return }
        // Native candidates arrive first and are ranked by typing frequency. Keep the
        // top few in place and let contextual AI words follow them.
        let leading = Self.leadingNativeSuggestions
        let ranked: [String]
        if modelWords.isEmpty {
            ranked = nativeWords
        }
        else if nativeWords.isEmpty {
            ranked = modelWords
        }
        else {
            var merged: [String] = []
            merged.reserveCapacity(nativeWords.count + modelWords.count)
            merged.append(contentsOf: nativeWords.prefix(leading))
            merged.append(contentsOf: modelWords)
            merged.append(contentsOf: nativeWords.dropFirst(leading))
            ranked = context.input.validated(merged, limit: PredictionInput.maximumSuggestions)
        }
        let next =
            ranked.count > PredictionInput.maximumSuggestions
            ? Array(ranked.prefix(PredictionInput.maximumSuggestions)) : ranked
        guard !next.isEmpty || (!nativePending && !modelPending) else { return }
        if suggestions != next { suggestions = next }
        displayedContext = context
    }

    private func invalidate(keepingPresentation: Bool = false) {
        revision += 1
        nativeTask?.cancel()
        nativeTask = nil
        debounceTask?.cancel()
        debounceTask = nil
        modelTask?.cancel()
        pendingModel = nil
        needsRefresh = true
        if !keepingPresentation, completionContext != nil { completionContext = nil }
        nativeWords = []
        modelWords = []
        nativePending = false
        modelPending = false
        if !keepingPresentation {
            automaticSpace = nil
            swipeAlternatives = nil
            if !typedPrefix.isEmpty { typedPrefix = "" }
            if !suggestions.isEmpty { suggestions = [] }
            displayedContext = nil
            if hasTextContext { hasTextContext = false }
        }
    }

    // MARK: - Prediction Spacing
    private func replaceAutomaticSpace(before next: PredictionContext?) -> Bool {
        guard let pending = automaticSpace else { return false }
        guard let next, next.source == .accessibility,
            next.target.hasSameFocus(as: pending.before.target),
            next.input.language == pending.before.input.language, next.input.isAtLineEnd
        else {
            automaticSpace = nil
            return false
        }
        // Posted input is asynchronous. Wait for the accepted word to appear, but
        // stop tracking if the user later deletes back to the original fragment.
        if pending.awaitingInsertion, next == pending.before { return false }
        if pending.isInserted(in: next) {
            automaticSpace?.awaitingInsertion = false
            return false
        }
        automaticSpace = nil
        guard let punctuation = pending.typedAfterSpace(in: next), !punctuation.isEmpty,
            punctuation.allSatisfy(PredictionInput.isSentencePunctuation)
        else { return false }

        // Replace only our space and the punctuation just typed. Revalidate the
        // complete field and cursor immediately before posting to the same app.
        invalidate(keepingPresentation: true)
        do {
            try insert(
                PredictionInsertion(
                    text: punctuation,
                    deleteBackwardCount: punctuation.count + 1
                ),
                next.target
            )
            scheduleRefresh(delay: .milliseconds(20))
            return true
        }
        catch { return false }
    }

    // MARK: - Sentence Completion Acceptance
    @discardableResult
    func acceptCompletion(_ suffix: String, context expected: PredictionContext) -> Bool {
        guard isRunning, enabled(), !shortcutsActive(), !suffix.isEmpty,
            contextProvider.capture(language: language()) == expected
        else { return false }
        invalidate()
        do {
            try insert(PredictionInsertion(text: suffix, deleteBackwardCount: 0), expected.target)
            scheduleRefresh(delay: .milliseconds(20))
            return true
        }
        catch { return false }
    }

    // MARK: - Acceptance
    func choice(for word: String) -> PredictionChoice? {
        guard isRunning, enabled(), !shortcutsActive(), suggestions.contains(word),
            let displayedContext,
            let current = contextProvider.capture(language: language()),
            current.continuesPresentation(of: displayedContext),
            current.acceptance(for: word) != nil
        else { return nil }
        // Displayed words remain usable while a new request is running. Capture the
        // current prefix at activation, then revalidate it immediately before insertion.
        return PredictionChoice(word: word, context: current)
    }

    /// Accepts a visible word, capturing and validating the field once before posting.
    @discardableResult
    func accept(word: String) -> Bool {
        if let swipeAlternatives, swipeAlternatives.readings.contains(word) {
            return replaceSwipedWord(with: word)
        }
        guard let choice = choice(for: word) else { return false }
        return commit(choice.word, in: choice.context)
    }

    @discardableResult
    func accept(_ choice: PredictionChoice) -> Bool {
        guard isRunning, enabled(), !shortcutsActive(),
            let current = contextProvider.capture(language: language()),
            current == choice.context
        else {
            invalidate()
            return false
        }
        return commit(choice.word, in: current)
    }

    // MARK: - Insertion
    private func commit(_ word: String, in current: PredictionContext) -> Bool {
        guard let insertion = current.acceptance(for: word) else {
            invalidate()
            return false
        }
        // No suspension between revalidation and posting to the captured process.
        invalidate(keepingPresentation: true)
        automaticSpace = nil
        do {
            try insert(insertion, current.target)
            automaticSpace = PredictionSpace(insertion: insertion, context: current)
            scheduleRefresh(delay: .milliseconds(20))
            return true
        }
        catch { return false }
    }

    // MARK: - Swipe Typing
    /// The field around the cursor for a swiped word, or nil while predictions are off or the
    /// field can't be read.
    func swipeContext() -> PredictionContext? {
        guard isRunning, enabled() else { return nil }
        return contextProvider.capture(language: language())
    }

    /// Inserts a swiped word at `context`'s cursor, spaced as a suggestion is, and offers its
    /// other readings in place of the suggestions.
    @discardableResult
    func insertSwipedWord(
        _ word: String,
        alternatives: [String],
        context: PredictionContext
    ) -> Bool {
        guard let parts = context.input.swipedWordParts(word) else { return false }
        let insertion = PredictionInsertion(text: parts.text, deleteBackwardCount: 0)
        invalidate(keepingPresentation: true)
        automaticSpace = nil
        swipeAlternatives = nil
        do { try insert(insertion, context.target) }
        catch { return false }
        automaticSpace = PredictionSpace(insertion: insertion, context: context)
        offer(SwipeAlternatives(inserted: parts, readings: alternatives, context: context))
        scheduleRefresh(delay: .milliseconds(20))
        return true
    }

    /// Shows a swiped word's other readings as the suggestions.
    private func offer(_ alternatives: SwipeAlternatives?) {
        swipeAlternatives = alternatives
        guard let alternatives, isRunning else { return }
        suggestions = alternatives.readings
        typedPrefix = ""
        hasTextContext = true
        displayedContext = nil
    }

    /// Keeps a swiped word's readings while the field shows the word, or before it lands. Drops
    /// them, and lets suggestions follow the field again, once anything else changed it.
    private func keepSwipeAlternatives(_ next: PredictionContext?) -> Bool {
        guard let pending = swipeAlternatives else { return false }
        if let next, pending.awaitingInsertion, next == pending.before { return true }
        guard let next, pending.isShown(in: next) else {
            swipeAlternatives = nil
            suggestions = []
            return false
        }
        swipeAlternatives?.awaitingInsertion = false
        completionContext = next
        needsRefresh = false
        return true
    }

    /// Puts another reading of the swiped word in its place, once the field shows the word.
    private func replaceSwipedWord(with reading: String) -> Bool {
        guard let pending = swipeAlternatives, isRunning, enabled(), !shortcutsActive(),
            let current = contextProvider.capture(language: language()),
            pending.isShown(in: current)
        else {
            invalidate()
            return false
        }
        let replacement = pending.replacement(with: reading)
        invalidate(keepingPresentation: true)
        automaticSpace = nil
        swipeAlternatives = nil
        do { try insert(replacement, current.target) }
        catch { return false }
        automaticSpace = PredictionSpace(insertion: replacement, context: current)
        offer(pending.swapped(to: reading, at: current))
        scheduleRefresh(delay: .milliseconds(20))
        return true
    }
}
