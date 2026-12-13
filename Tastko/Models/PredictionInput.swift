import Foundation

// MARK: - PredictionInput
nonisolated struct PredictionInput: Equatable, Hashable, Sendable {
    static let maximumSuggestions = 8
    let context: String
    let prefix: String
    let language: String
    let isAtEnd: Bool
    /// Nothing but a line break follows the cursor, so a word can bring its own space.
    let isAtLineEnd: Bool

    /// Precomputed metadata derived from `context`, `prefix`, and `language`.
    private let preferredApostrophe: Character?
    let contextUTF16Count: Int
    let prefixUTF16Count: Int
    private let prefixCount: Int
    private let prefixIsASCII: Bool
    private let usesStandardASCIICasing: Bool

    // MARK: - Equatable & Hashable
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.isAtEnd == rhs.isAtEnd
            && lhs.isAtLineEnd == rhs.isAtLineEnd
            && lhs.prefixUTF16Count == rhs.prefixUTF16Count
            && lhs.contextUTF16Count == rhs.contextUTF16Count
            && lhs.language == rhs.language
            && lhs.prefix == rhs.prefix
            && lhs.context == rhs.context
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(isAtEnd)
        hasher.combine(isAtLineEnd)
        hasher.combine(language)
        hasher.combine(prefix)
        hasher.combine(context)
    }

    // MARK: - Cursor Context
    init?(text: String, range: AccessibilityTextRange, language: String) {
        guard range.isInsertionPoint, range.location >= 0,
            let utf16Cursor = text.utf16.index(
                text.startIndex,
                offsetBy: range.location,
                limitedBy: text.endIndex
            ),
            let cursor = utf16Cursor.samePosition(in: text)
        else { return nil }

        // Do not complete into the middle/start of an existing word.
        guard cursor == text.endIndex || !Self.isWordCharacter(text[cursor]) else {
            return nil
        }

        // Walk backward from cursor across the trailing word part after any hyphen without
        // allocating intermediate reversed arrays or split substrings.
        var partStart = cursor
        while partStart > text.startIndex {
            let prev = text.index(before: partStart)
            let ch = text[prev]
            if ch.isLetter || Self.isApostrophe(ch) {
                partStart = prev
            }
            else {
                break
            }
        }
        // Spell checking ignores opening apostrophes, so `'hel` completes `hel`.
        var prefixStart = partStart
        while prefixStart < cursor, Self.isApostrophe(text[prefixStart]) {
            prefixStart = text.index(after: prefixStart)
        }
        var prefixCharCount = 0
        var scan = prefixStart
        while scan < cursor {
            prefixCharCount += 1
            if prefixCharCount > 64 { return nil }
            scan = text.index(after: scan)
        }
        let prefix = prefixCharCount == 0 ? "" : String(text[prefixStart..<cursor])

        // Slice at most 512 characters before the cursor.
        let preceding = text[..<cursor]
        let context = String(preceding.suffix(512))
        self.context = context
        self.prefix = prefix
        self.language = language
        self.isAtEnd = cursor == text.endIndex
        self.isAtLineEnd = cursor == text.endIndex || text[cursor].isNewline
        self.preferredApostrophe = context.last(where: Self.isApostrophe)
        self.contextUTF16Count = context.utf16.count
        self.prefixUTF16Count = prefix.utf16.count
        self.prefixCount = prefixCharCount
        self.prefixIsASCII = prefix.utf8.allSatisfy { $0 < 0x80 }
        self.usesStandardASCIICasing = Self.isStandardASCIICasing(language: language)
    }

    // MARK: - Candidate Validation
    func validated(_ candidates: [String], limit: Int? = nil) -> [String] {
        guard !candidates.isEmpty else { return [] }
        if let limit, limit <= 0 { return [] }
        var seen = Set<String>()
        var result: [String] = []
        result.reserveCapacity(min(candidates.count, limit ?? candidates.count))
        var cachedLocale: Locale?
        func locale() -> Locale {
            if let cachedLocale { return cachedLocale }
            let l = Locale(identifier: language)
            cachedLocale = l
            return l
        }

        for candidate in candidates {
            guard let normalized = validatedSingle(candidate, locale: locale) else { continue }
            let dedupKey: String
            if usesStandardASCIICasing, normalized.utf8.allSatisfy({ $0 < 0x80 }) {
                dedupKey = Self.asciiLowercased(normalized)
            }
            else {
                dedupKey = normalized.lowercased(with: locale())
            }
            guard seen.insert(dedupKey).inserted else { continue }
            result.append(normalized)
            if let limit, result.count >= limit { break }
        }
        return result
    }

    /// Validates a single candidate without allocating a deduplication `Set` or `[String]`.
    func validatedSingle(_ candidate: String) -> String? {
        validatedSingle(candidate) { Locale(identifier: language) }
    }

    private func validatedSingle(_ candidate: String, locale: () -> Locale) -> String? {
        guard let normalized = Self.normalizedWord(candidate) else { return nil }
        var word = matchingApostrophes(normalized.word)
        if !prefix.isEmpty {
            if usesStandardASCIICasing && prefixIsASCII && normalized.isASCII {
                guard
                    let suffixStart = Self.asciiAnchoredCaseInsensitiveMatch(
                        word: word,
                        prefix: prefix
                    )
                else { return nil }
                guard suffixStart < word.endIndex else { return nil }
                if !word.hasPrefix(prefix) {
                    var combined = String()
                    combined.reserveCapacity(word.utf8.count)
                    combined.append(prefix)
                    combined.append(contentsOf: word[suffixStart...])
                    word = combined
                }
            }
            else {
                // Case changes are allowed in model output, but never rewrite what was typed.
                guard
                    let match = word.range(
                        of: prefix,
                        options: [.anchored, .caseInsensitive],
                        locale: locale()
                    )
                else { return nil }
                let suffixSlice = word[match.upperBound...]
                guard !suffixSlice.isEmpty else { return nil }
                if !word.hasPrefix(prefix) {
                    word = prefix + suffixSlice
                }
            }
        }
        return word
    }

    // MARK: - Insertion
    func insertion(for word: String) -> String? {
        guard let validated = validatedSingle(word) else { return nil }
        return acceptance(for: validated)?.text
    }

    // MARK: - Visible Suggestion Acceptance
    func acceptance(for candidate: String) -> PredictionInsertion? {
        guard let normalized = Self.normalizedWord(candidate) else { return nil }
        let word = matchingApostrophes(normalized.word)
        let suffix = isAtLineEnd ? " " : ""
        if prefix.isEmpty {
            return PredictionInsertion(text: leadingSpace + word + suffix, deleteBackwardCount: 0)
        }
        if usesStandardASCIICasing && prefixIsASCII && normalized.isASCII {
            if let suffixStart = Self.asciiAnchoredCaseInsensitiveMatch(word: word, prefix: prefix)
            {
                return PredictionInsertion(
                    text: String(word[suffixStart...]) + suffix,
                    deleteBackwardCount: 0
                )
            }
        }
        else if let match = word.range(
            of: prefix,
            options: [.anchored, .caseInsensitive],
            locale: Locale(identifier: language)
        ) {
            return PredictionInsertion(
                text: String(word[match.upperBound...]) + suffix,
                deleteBackwardCount: 0
            )
        }
        // A clicked word may outlive the prefix that originally produced it.
        // Replace only the current word fragment, never preceding words.
        return PredictionInsertion(text: word + suffix, deleteBackwardCount: prefixCount)
    }

    // MARK: - Swiped Words
    /// How a swiped word goes in at the cursor. It is always a new word: after a word fragment
    /// it takes a space before it, otherwise the space a suggestion would, and it brings its own
    /// space where a suggestion does. Nil for text that is no word.
    func swipedWordParts(_ candidate: String) -> SwipedWordParts? {
        guard let normalized = Self.normalizedWord(candidate) else { return nil }
        let word = matchingApostrophes(normalized.word)
        return SwipedWordParts(
            leading: prefix.isEmpty ? leadingSpace : " ",
            word: word,
            trailing: isAtLineEnd ? " " : ""
        )
    }

    // MARK: - Punctuation Spacing
    private var leadingSpace: String {
        guard prefix.isEmpty, let preceding = context.last, !preceding.isWhitespace else {
            return ""
        }
        let followsText =
            context.dropLast().last.map { !$0.isWhitespace && !Self.joinsNextWord($0) } ?? false
        switch preceding {
        case "\"", "'", "’":
            // A straight quote closes a quotation only when it follows text.
            return followsText ? " " : ""
        case "-", "–", "—":
            // A hyphen joins word parts, while a dash between spaces separates words.
            return followsText ? "" : " "
        default:
            return Self.joinsNextWord(preceding) ? "" : " "
        }
    }

    /// Characters that the next word attaches to without a space.
    private static func joinsNextWord(_ character: Character) -> Bool {
        "([{</@#_\\“‘„‚«‹¿¡".contains(character)
    }

    // MARK: - Apostrophe Style
    /// Uses the apostrophe already typed, so `don’` completes to `don’t`.
    private func matchingApostrophes(_ word: String) -> String {
        switch preferredApostrophe {
        case "’":
            return word.utf8.contains(0x27)
                ? word.replacingOccurrences(of: "'", with: "’") : word
        case "'":
            return word.contains("’")
                ? word.replacingOccurrences(of: "’", with: "'") : word
        default:
            return word
        }
    }

    // MARK: - Sentence Punctuation
    static func isSentencePunctuation(_ character: Character) -> Bool {
        ",.!?;:…".contains(character)
    }

    // MARK: - Word Validation
    private static func normalizedWord(_ candidate: String) -> (word: String, isASCII: Bool)? {
        // Ultra-fast path for untrimmed pure-ASCII words (99%+ of native completions):
        // single UTF-8 pass with zero grapheme decoding or Foundation bridging.
        let rawUTF8 = candidate.utf8
        if let first = rawUTF8.first, let last = rawUTF8.last, first < 0x80, last < 0x80 {
            if isASCIILetter(first) && isASCIILetter(last) {
                var allASCII = true
                var count = 0
                for b in rawUTF8 {
                    count &+= 1
                    if b >= 0x80 {
                        allASCII = false
                        break
                    }
                    if count > 64 || (!isASCIILetter(b) && b != 0x27 && b != 0x2D) {
                        return nil
                    }
                }
                if allASCII { return (candidate, true) }
            }
            else if !isASCIIWhitespace(first) && !isASCIIWhitespace(last) {
                // Non-letter, non-whitespace ASCII at start or end (e.g. digit/punctuation) can never be a word.
                return nil
            }
        }

        // Pure-Swift whitespace/newline trim avoids bridging every candidate to `NSString`.
        var start = candidate.startIndex
        var end = candidate.endIndex
        while start < end, candidate[start].isWhitespace || candidate[start].isNewline {
            start = candidate.index(after: start)
        }
        while end > start {
            let prev = candidate.index(before: end)
            if candidate[prev].isWhitespace || candidate[prev].isNewline {
                end = prev
            }
            else {
                break
            }
        }
        guard start < end else { return nil }
        let trimmed = candidate[start..<end]

        // Fast path for trimmed pure ASCII words: NFC is an identity and byte checks avoid ICU overhead.
        let utf8 = trimmed.utf8
        var allASCII = true
        var asciiCount = 0
        for b in utf8 {
            if b >= 0x80 {
                allASCII = false
                break
            }
            asciiCount &+= 1
        }
        if allASCII {
            guard asciiCount <= 64,
                let first = utf8.first, isASCIILetter(first),
                let last = utf8.last, isASCIILetter(last)
            else { return nil }
            for b in utf8 {
                if !isASCIILetter(b) && b != 0x27 && b != 0x2D { return nil }
            }
            let word =
                (start == candidate.startIndex && end == candidate.endIndex)
                ? candidate : String(trimmed)
            return (word, true)
        }

        let word = String(trimmed).precomposedStringWithCanonicalMapping
        guard !word.isEmpty, word.count <= 64,
            word.first?.isLetter == true, word.last?.isLetter == true,
            word.allSatisfy(isWordCharacter)
        else { return nil }
        return (word, false)
    }

    @inline(__always) private static func isASCIIWhitespace(_ byte: UInt8) -> Bool {
        byte == 0x20 || (byte >= 0x09 && byte <= 0x0D)
    }

    @inline(__always) private static func isASCIILetter(_ byte: UInt8) -> Bool {
        (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122)
    }

    private static func isStandardASCIICasing(language: String) -> Bool {
        var bytes = language.utf8.makeIterator()
        guard let b0 = bytes.next(), let b1 = bytes.next() else { return true }
        let c0 = (b0 >= 65 && b0 <= 90) ? b0 + 32 : b0
        let c1 = (b1 >= 65 && b1 <= 90) ? b1 + 32 : b1
        let isSepOrEnd: Bool =
            if let b2 = bytes.next() { b2 == 0x2D || b2 == 0x5F }
            else { true }
        guard isSepOrEnd else { return true }
        // Turkish (tr), Azerbaijani (az), and Lithuanian (lt) have locale-specific ASCII case rules.
        if (c0 == 0x74 && c1 == 0x72) || (c0 == 0x61 && c1 == 0x7A) || (c0 == 0x6C && c1 == 0x74) {
            return false
        }
        return true
    }

    private static func asciiAnchoredCaseInsensitiveMatch(
        word: String,
        prefix: String
    ) -> String.Index? {
        let pUTF8 = prefix.utf8
        let wUTF8 = word.utf8
        let pCount = pUTF8.count
        guard wUTF8.count >= pCount else { return nil }
        var wi = wUTF8.startIndex
        var pi = pUTF8.startIndex
        while pi < pUTF8.endIndex {
            let wb = wUTF8[wi]
            let pb = pUTF8[pi]
            let wl = (wb >= 65 && wb <= 90) ? wb &+ 32 : wb
            let pl = (pb >= 65 && pb <= 90) ? pb &+ 32 : pb
            if wl != pl { return nil }
            wi = wUTF8.index(after: wi)
            pi = pUTF8.index(after: pi)
        }
        return wi
    }

    private static func asciiLowercased(_ word: String) -> String {
        var hasUpper = false
        for b in word.utf8 where b >= 65 && b <= 90 {
            hasUpper = true
            break
        }
        guard hasUpper else { return word }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(word.utf8.count)
        for b in word.utf8 {
            bytes.append((b >= 65 && b <= 90) ? b &+ 32 : b)
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    // MARK: - Native Candidate Ranges
    func nativeCandidate(replacement: String, range: NSRange) -> String? {
        guard let raw = rawNativeCandidate(replacement: replacement, range: range) else {
            return nil
        }
        return validatedSingle(raw)
    }

    /// Resolves a candidate's combined word string before validation, allowing batch validation
    /// with a single locale and deduplication table.
    func rawNativeCandidate(replacement: String, range: NSRange) -> String? {
        let cursor = contextUTF16Count
        if range.location == cursor - prefixUTF16Count && range.length == prefixUTF16Count {
            return replacement
        }
        if range.location == cursor && range.length == 0 {
            return prefix.isEmpty ? replacement : prefix + replacement
        }
        // Ignore corrections to earlier text and replacements spanning multiple words.
        return nil
    }

    // MARK: - Word Boundaries
    private static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || isApostrophe(character) || character == "-"
    }

    private static func isApostrophe(_ character: Character) -> Bool {
        character == "'" || character == "’"
    }
}

// MARK: - PredictionInsertion
nonisolated struct PredictionInsertion: Equatable, Sendable {
    let text: String
    let deleteBackwardCount: Int
}

// MARK: - SwipedWordParts
/// A swiped word and the spaces around it.
nonisolated struct SwipedWordParts: Equatable, Sendable {
    let leading: String
    let word: String
    let trailing: String

    var text: String { leading + word + trailing }

    /// The same spacing around another word.
    func replacingWord(with word: String) -> Self {
        Self(leading: leading, word: word, trailing: trailing)
    }
}
