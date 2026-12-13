// Ported from Hex (github.com/anomalyco/hex, revision 9338afc,
// ios/HEXShared/FullKeyboard/OffensiveWords.swift). MIT license: see
// Resources/TypingModel/LICENSE-hex.txt and SOURCE-hex.md.

import Foundation

// MARK: - OffensiveWords
/// Words swipe typing never reads (`Resources/TypingModel/never-suggest.tsv`: LDNOOBW, curated by
/// Hex). A swipe inserts its best reading without a click, so a listed word must never be one.
/// They stay in the word models, so a word typed with taps is unaffected.
nonisolated struct OffensiveWords: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case slur
        case swear
    }

    /// Lowercased spellings and two-word expressions (one space between), accents kept.
    private(set) var entries: [String: Kind] = [:]

    // MARK: - Loading
    init(entries: [String: Kind] = [:]) {
        self.entries = entries
    }

    /// Reads `layout<TAB>slur|swear<TAB>spelling` lines for `language`, and the `*` lines every
    /// layout shares; `#` starts a comment.
    init(tsv: String, language: String) {
        var entries: [String: Kind] = [:]
        let langSlice = language[...]
        for line in tsv.split(whereSeparator: \.isNewline) where !line.hasPrefix("#") {
            guard let tab1 = line.firstIndex(of: "\t") else { continue }
            let langField = line[..<tab1]
            guard langField == "*" || langField == langSlice else { continue }
            let afterTab1 = line.index(after: tab1)
            guard let tab2 = line[afterTab1...].firstIndex(of: "\t") else { continue }
            let kindField = line[afterTab1..<tab2]
            let kind: Kind
            switch kindField {
            case "slur": kind = .slur
            case "swear": kind = .swear
            default: continue
            }
            let rawSpelling = line[line.index(after: tab2)...]
            guard !rawSpelling.contains("\t") else { continue }
            let spelling = rawSpelling.lowercased().split(separator: " ").joined(separator: " ")
            guard !spelling.isEmpty else { continue }
            if entries[spelling] != .slur { entries[spelling] = kind }
        }
        self.init(entries: entries)
    }

    // MARK: - Blocked Words
    /// The spellings and two-word expressions to block: slurs always, swear words unless
    /// `allowSwearing`.
    func blocked(allowSwearing: Bool) -> [String] {
        entries.compactMap { word, kind in kind == .slur || !allowSwearing ? word : nil }
    }
}
