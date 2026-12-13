// MARK: - Key Panel Editor Presentation
nonisolated extension Key {
    var panelEditorDisplayTitle: String {
        switch self {
        case .return:
            "↩"
        case .keypadEnter:
            "⌤"
        case .home:
            "↖"
        case .end:
            "↘"
        case .pageUp:
            "⇞"
        case .pageDown:
            "⇟"
        case .delete:
            "⌫"
        case .forwardDelete:
            "⌦"
        case .tab:
            "⇥"
        case .space:
            "Space"
        case .capsLock:
            "⇪"
        case .leftShift, .rightShift:
            "⇧"
        case .leftControl, .rightControl:
            "⌃"
        case .leftOption, .rightOption:
            "⌥"
        case .leftCommand, .rightCommand:
            "⌘"
        case .function:
            "fn"
        case .leftArrow:
            "←"
        case .rightArrow:
            "→"
        case .downArrow:
            "↓"
        case .upArrow:
            "↑"
        default:
            displayTitle
        }
    }

    // MARK: - Shifted Title
    var panelEditorShiftedTitle: String? {
        switch self {
        case .isoSection: "±"
        case .one: "!"
        case .two: "@"
        case .three: "#"
        case .four: "$"
        case .five: "%"
        case .six: "^"
        case .seven: "&"
        case .eight: "*"
        case .nine: "("
        case .zero: ")"
        case .minus: "_"
        case .equal: "+"
        case .leftBracket: "{"
        case .rightBracket: "}"
        case .semicolon: ":"
        case .quote: "\""
        case .backslash: "|"
        case .grave: "~"
        case .comma: "<"
        case .period: ">"
        case .slash: "?"
        default: nil
        }
    }

    // MARK: - Modifier
    var modifierKey: ModifierKey? {
        switch self {
        case .leftShift: .leftShift
        case .rightShift: .rightShift
        case .leftCommand: .leftCommand
        case .rightCommand: .rightCommand
        case .leftOption: .leftOption
        case .rightOption: .rightOption
        case .leftControl: .leftControl
        case .rightControl: .rightControl
        case .function: .function
        default: nil
        }
    }
}

// MARK: - KeyAction Shift
nonisolated extension KeyAction {
    var addingShiftModifier: KeyAction {
        guard case .keyStroke(let stroke) = self else {
            return .none
        }

        return .keyStroke(
            KeyStroke(
                stroke.key,
                modifiers: stroke.modifiers.union(.shift)
            )
        )
    }
}
