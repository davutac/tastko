// MARK: - KeycapRole
/// Use the physical action so switching languages or holding a modifier never recolors the grid.
nonisolated enum KeycapRole: Sendable {
    case typing
    case control
    case returnKey

    // MARK: - Panel Keys
    init(button: PanelEditorButton) {
        // A profile may specify just the ink or just the face. Keep the usual fallback
        // for its missing component instead of inverting the pair on Return.
        guard button.backgroundColor == nil, button.foregroundColor == nil else {
            self = .typing
            return
        }

        switch button.primaryAction {
        case .keyStroke(let stroke):
            switch stroke.key {
            case .return, .keypadEnter:
                self = stroke.modifiers.isEmpty ? .returnKey : .control
            case .space:
                self = .typing
            default:
                self = KeyboardLayoutTranslator.isPrintable(stroke.key) ? .typing : .control
            }
        case .modifier, .system, .panel, .cycleKeyboardLanguage, .toggleFunctionToolbar:
            self = .control
        case .text, .macro, .none:
            self = .typing
        }
    }
}
