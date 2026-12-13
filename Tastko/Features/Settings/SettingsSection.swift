import Foundation

// MARK: - Settings Section
/// Sections are both form headings and destinations for sidebar search.
nonisolated enum SettingsSection: String, CaseIterable, Identifiable {
    case window = "Keyboard Window"
    case hotCorner = "Hot Corner"
    case app = "Startup & Updates"
    case themes = "Themes"
    case keys = "Key Style"
    case presses = "Key Presses"
    case pointer = "Dwell & Swipe"
    case writing = "Writing"
    case sounds = "Sounds"
    case words = "Word Predictions"
    case sentences = "Sentence Completions"
    case provider = "AI Model"
    case prompt = "Completion Prompt"
    case accessibility = "Accessibility"
    case lockScreen = "Lock Screen"
    #if DEBUG
        case debug = "AI Debug"
    #endif

    var id: Self { self }

    var pane: SettingsPane {
        switch self {
        case .window, .hotCorner, .app: .general
        case .themes, .keys: .appearance
        case .presses, .pointer, .writing, .sounds: .typing
        case .words, .sentences, .provider, .prompt: .ai
        case .accessibility, .lockScreen: .advanced
        #if DEBUG
            case .debug: .debug
        #endif
        }
    }

    // MARK: - Search
    private var keywords: String {
        switch self {
        case .window: "minimum scale size resize hide after autohide idle pointer delay"
        case .hotCorner: "screen bottom right dwell time show hide"
        case .app: "open tastko launch login log in automatically check version"
        case .themes:
            "keyboard color scheme light dark system contrast community built in "
                + galleryOptions.joined(separator: " ")
        case .keys:
            "keycap keyboard corners shape "
                + (galleryOptions + KeycapCorners.allCases.map(\.title))
                .joined(separator: " ")
        case .presses:
            "enter keys activation mouse down up right click shifted follow macOS modifier repeat lock"
        case .pointer: "select keys dwelling time movement tolerance pointer drag swipe typing"
        case .writing: "capitalize sentences capitalization adjust punctuation spacing follow macOS"
        case .sounds:
            "key button audio preview custom file mechanical switches "
                + ButtonSound.allCases.map(\.title).joined(separator: " ")
        case .words: "suggest words while typing text suggestions model"
        case .sentences: "active provider apple foundation model suggestions text"
        case .provider:
            "provider apple intelligence foundation model reasoning configuration status refresh"
        case .prompt: "sentence system instructions custom default tokens"
        case .accessibility:
            "access permissions allow type apps keystrokes system settings macOS keyboard"
        case .lockScreen: "experimental show keyboard locked"
        #if DEBUG
            case .debug: "test generate input output"
        #endif
        }
    }

    // MARK: - Appearance Gallery
    private var galleryOptions: [String] {
        switch self {
        case .themes: KeyboardTheme.all.map(\.name)
        case .keys: KeycapStyle.allCases.map(\.title)
        default: []
        }
    }

    // MARK: - Matching Option
    func galleryOption(matching query: String) -> String? {
        guard pane == .appearance else { return nil }
        let heading = Self.words(in: rawValue)
        let terms = Self.words(in: query).filter { term in
            !heading.contains { $0.hasPrefix(term) }
        }
        guard !terms.isEmpty else { return nil }
        return galleryOptions.first { option in
            let words = Self.words(in: option)
            return terms.allSatisfy { term in words.contains { $0.hasPrefix(term) } }
        }
    }

    // MARK: - Matching Sections
    static func matching(_ query: String) -> [Self] {
        let terms = words(in: query)
        guard !terms.isEmpty else { return [] }

        // Return opens the first result. Prefer visible headings, then keep sidebar order.
        return allCases.compactMap { section -> (section: Self, rank: Int)? in
            let heading = words(in: "\(section.rawValue) \(section.pane.title)")
            let remaining = terms.filter { term in !heading.contains { $0.hasPrefix(term) } }
            if !remaining.isEmpty {
                let keywords = words(in: section.keywords)
                guard remaining.allSatisfy({ term in keywords.contains { $0.hasPrefix(term) } })
                else { return nil }
            }
            return (section, terms.count - remaining.count)
        }.sorted { $0.rank > $1.rank }.map(\.section)
    }

    // MARK: - Search Terms
    private static func words(in text: String) -> [Substring] {
        text.lowercased().folding(options: .diacriticInsensitive, locale: nil)
            .split { !$0.isLetter && !$0.isNumber }
    }
}
