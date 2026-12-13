import AppKit
import Synchronization

// MARK: - NativeWordPredicting
@MainActor
protocol NativeWordPredicting {
    func prewarm(language: String)
    func predictions(for input: PredictionInput) async -> [String]
}

// MARK: - NativeWordPredictionProvider
@MainActor
final class NativeWordPredictionProvider: NativeWordPredicting {
    /// Candidates stay empty for a moment after the checker switches language.
    private static let languageSwitchDelay: Duration = .milliseconds(300)
    private static let cacheCapacity = 32
    private var language: String?
    private var languageSwitched: ContinuousClock.Instant?
    /// The checker language that completes words, keyed by the requested language.
    private var spellLanguages: [String: String] = [:]
    private var orthographies: [String: NSOrthography] = [:]
    private var spellDocumentTag: Int?
    private var predictionCache: [PredictionInput: [String]] = [:]
    private var cacheOrder: [PredictionInput] = []

    isolated deinit {
        if let spellDocumentTag {
            NSSpellChecker.shared.closeSpellDocument(withTag: spellDocumentTag)
        }
    }

    // MARK: - Language Warm-Up
    func prewarm(language requested: String) {
        let language = spellLanguage(for: requested)
        guard language != self.language, selectLanguage(language),
            let input = PredictionInput(
                text: "",
                range: AccessibilityTextRange(location: 0, length: 0),
                language: requested
            )
        else { return }
        // A throwaway request starts loading the predictor before the first real one.
        Task { _ = await candidates(for: input, language: language) }
    }

    // MARK: - Native Candidates
    func predictions(for input: PredictionInput) async -> [String] {
        guard !Task.isCancelled else { return [] }
        if let cached = predictionCache[input] {
            return cached
        }
        let language = spellLanguage(for: input.language)
        let result: [String]
        guard selectLanguage(language) else {
            result = input.validated(
                dictionaryCompletions(for: input, language: language),
                limit: PredictionInput.maximumSuggestions
            )
            storeCached(result, for: input)
            return result
        }
        var words = await candidates(for: input, language: language)
        if words.isEmpty, let languageSwitched,
            languageSwitched.duration(to: .now) < .seconds(1)
        {
            try? await Task.sleep(for: Self.languageSwitchDelay)
            guard !Task.isCancelled else { return [] }
            words = await candidates(for: input, language: language)
        }
        guard !Task.isCancelled else { return [] }
        let validated = input.validated(words, limit: PredictionInput.maximumSuggestions)
        if validated.count >= PredictionInput.maximumSuggestions {
            result = validated
        }
        else {
            let fallback = dictionaryCompletions(for: input, language: language)
            if fallback.isEmpty {
                result = validated
            }
            else {
                result = input.validated(
                    validated + fallback,
                    limit: PredictionInput.maximumSuggestions
                )
            }
        }
        storeCached(result, for: input)
        return result
    }

    private func storeCached(_ words: [String], for input: PredictionInput) {
        // Avoid caching transiently empty responses during the brief language-switch warm-up.
        if words.isEmpty, let languageSwitched, languageSwitched.duration(to: .now) < .seconds(1) {
            return
        }
        if predictionCache[input] == nil {
            cacheOrder.append(input)
            if cacheOrder.count > Self.cacheCapacity {
                let evicted = cacheOrder.removeFirst()
                predictionCache.removeValue(forKey: evicted)
            }
        }
        predictionCache[input] = words
    }

    private func orthography(for language: String) -> NSOrthography {
        if let cached = orthographies[language] { return cached }
        let created = NSOrthography.defaultOrthography(forLanguage: language)
        orthographies[language] = created
        return created
    }

    private func documentTag() -> Int {
        if let spellDocumentTag { return spellDocumentTag }
        let tag = NSSpellChecker.uniqueSpellDocumentTag()
        spellDocumentTag = tag
        return tag
    }

    private func candidates(for input: PredictionInput, language: String) async -> [String] {
        let checker = NSSpellChecker.shared
        let tag = documentTag()
        let cancelled = Mutex(false)
        let ortho = orthography(for: language)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                checker.requestCandidates(
                    forSelectedRange: NSRange(location: input.contextUTF16Count, length: 0),
                    in: input.context,
                    types: NSTextCheckingResult.CheckingType([.replacement, .correction]).rawValue,
                    options: [
                        .orthography: ortho,
                        .generateInlinePredictionsKey: true,
                    ],
                    inSpellDocumentWithTag: tag
                ) { @Sendable _, candidates in
                    // AppKit calls back on a background queue, so this closure must not
                    // inherit main-actor isolation. Skip work if the task was cancelled.
                    if cancelled.withLock({ $0 }) {
                        continuation.resume(returning: [])
                        return
                    }
                    var raw: [String] = []
                    raw.reserveCapacity(candidates.count)
                    for candidate in candidates {
                        guard let replacement = candidate.replacementString,
                            let word = input.rawNativeCandidate(
                                replacement: replacement,
                                range: candidate.range
                            )
                        else { continue }
                        raw.append(word)
                    }
                    continuation.resume(returning: raw)
                }
            }
        } onCancel: {
            cancelled.withLock { $0 = true }
        }
    }

    // MARK: - Spell Language Resolution
    /// Resolves the checker language once per requested language. Some variants
    /// answer only with corrections: bundled apps can get no completions for `en`
    /// while `en_GB` works, so a variant must prove it completes a word first.
    private func spellLanguage(for requested: String) -> String {
        if let resolved = spellLanguages[requested] { return resolved }
        let checker = NSSpellChecker.shared
        let resolved = Self.spellLanguage(
            for: requested,
            preferred: checker.userPreferredLanguages,
            available: checker.availableLanguages
        ) { language, probe in
            !(checker.completions(
                forPartialWordRange: NSRange(location: 0, length: probe.utf16.count),
                in: probe,
                language: language,
                inSpellDocumentWithTag: 0
            ) ?? []).isEmpty
        }
        spellLanguages[requested] = resolved
        return resolved
    }

    /// Picks the first variant of `requested` that completes a probe word: the request
    /// itself, then the person's spelling preferences, then other installed variants.
    static func spellLanguage(
        for requested: String,
        preferred: [String],
        available: [String],
        completes: (_ language: String, _ probe: String) -> Bool
    ) -> String {
        let base = Locale(identifier: requested).language.languageCode
        // The language's own name is a word every dictionary for it can complete.
        guard let base,
            let name = Locale(identifier: requested).localizedString(
                forLanguageCode: base.identifier
            )
        else { return requested }
        let probe = String(name.lowercased().prefix(2))
        var variants = [requested]
        for language in preferred + available
        where Locale(identifier: language).language.languageCode == base
            && !variants.contains(language)
        {
            variants.append(language)
        }
        return variants.first { completes($0, probe) } ?? requested
    }

    // MARK: - Language Selection
    /// Selects the checker language and records when it last changed.
    private func selectLanguage(_ language: String) -> Bool {
        if language == self.language { return true }
        let checker = NSSpellChecker.shared
        // Orthography alone does not override candidate language detection for short
        // prefixes. This checker belongs to Tastko, not the external target app.
        checker.automaticallyIdentifiesLanguages = false
        guard checker.setLanguage(language) else { return false }
        self.language = language
        languageSwitched = .now
        return true
    }

    // MARK: - Dictionary Fallback
    private func dictionaryCompletions(for input: PredictionInput, language: String) -> [String] {
        guard !input.prefix.isEmpty else { return [] }
        return NSSpellChecker.shared.completions(
            forPartialWordRange: NSRange(
                location: input.contextUTF16Count - input.prefixUTF16Count,
                length: input.prefixUTF16Count
            ),
            in: input.context,
            language: language,
            inSpellDocumentWithTag: 0
        ) ?? []
    }
}
