import Defaults
import Foundation

// MARK: - KeyboardWritingPreference
nonisolated enum KeyboardWritingPreference: String, Defaults.Serializable, CaseIterable {
    case system, on, off

    // MARK: - System Default
    func enabled(system: Bool) -> Bool {
        self == .system ? system : self == .on
    }
}

// MARK: - KeyboardWritingOptions
nonisolated struct KeyboardWritingOptions: Equatable, Sendable {
    let capitalize: Bool
    let spacing: Bool
    var isEnabled: Bool { capitalize || spacing }

    // MARK: - Preferences
    @MainActor static var current: Self {
        let settings = KeyPointerOptions.universalAccess
        return Self(
            capitalize: Defaults[.sentenceCapitalization].enabled(
                system: settings?.bool(forKey: "AssistiveControlAutomaticShiftEnabled") == true
            ),
            spacing: Defaults[.punctuationSpacing].enabled(
                system: settings?.bool(forKey: "AssistiveControlAutomaticSpaceEnabled") == true
            )
        )
    }

    // MARK: - Adjustment
    struct Adjustment: Equatable {
        var addShift = false
        var space: Space = .unchanged

        enum Space {
            case unchanged, insert, remove
        }
    }

    // MARK: - Sentence Boundaries
    /// Wait for the next letter before inserting a space. This leaves decimals, ellipses
    /// and punctuation typed in succession alone.
    func adjustment(before character: Character, following context: String, language: String)
        -> Adjustment
    {
        let line =
            context.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).last ?? ""
        var trimmed = line
        while trimmed.last?.isWhitespace == true { trimmed.removeLast() }
        guard let last = trimmed.last else {
            return Adjustment(addShift: capitalize && character.isLowercase)
        }

        let french = language.lowercased().hasPrefix("fr")
        if spacing, (french ? ".," : ".,!?;:").contains(character),
            line.last == " ", line.dropLast().last?.isWhitespace == false,
            last.isLetter || last.isNumber
        {
            return Adjustment(space: .remove)
        }
        guard character.isLetter else { return Adjustment() }
        let hadSpace = line.last?.isWhitespace == true
        var unquoted = trimmed
        while let last = unquoted.last, "”’»\"')]}".contains(last) { unquoted.removeLast() }
        guard let punctuation = unquoted.last else { return Adjustment() }
        let terminal = ".!?…。！？".contains(punctuation)
        guard terminal || ",;:".contains(punctuation) else { return Adjustment() }

        let word = unquoted.dropLast().split(whereSeparator: \.isWhitespace).last ?? ""
        guard !word.isEmpty,
            !word.contains(where: { "/\\@.:_".contains($0) }),
            !(punctuation == "." && word.count == 1 && word.first?.isUppercase == true),
            !(punctuation == "."
                && ["mr", "mrs", "ms", "dr", "prof", "sr", "jr"].contains(word.lowercased()))
        else { return Adjustment() }
        let insert =
            spacing && !hadSpace && ".,!?;:".contains(punctuation)
            && !language.lowercased().hasPrefix("zh") && !language.lowercased().hasPrefix("ja")
        return Adjustment(
            addShift: capitalize && character.isLowercase && terminal && (hadSpace || insert),
            space: insert ? .insert : .unchanged
        )
    }
}
