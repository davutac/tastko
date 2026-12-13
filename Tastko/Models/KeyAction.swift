// MARK: - KeyAction
nonisolated enum KeyAction: Codable, Hashable, Sendable {
    case none
    case text(String)
    case keyStroke(KeyStroke)
    case modifier(ModifierKey)
    case macro([KeyMacroStep])
    case system(SystemControl)
    case panel(PanelCommand)
    case cycleKeyboardLanguage
    case toggleFunctionToolbar
}

// MARK: - KeyMacroStep
/// A recorded key or literal text. A macro can never execute a script or open a file.
nonisolated enum KeyMacroStep: Codable, Hashable, Sendable {
    case key(KeyStroke)
    case text(String)
}

// MARK: - PanelCommand
nonisolated enum PanelCommand: Codable, Hashable, Sendable {
    case functionToolbar(visible: Bool)
    case suggestions(ToolbarVisibilityChange)
    case openEditor
    case open(String)
    case back
}

// MARK: - ToolbarVisibilityChange
nonisolated enum ToolbarVisibilityChange: Int, Codable, Hashable, Sendable {
    case show = 1
    case hide = 2
    case toggle = 3

    // MARK: - Visibility
    func applied(to visible: Bool) -> Bool {
        switch self {
        case .show: true
        case .hide: false
        case .toggle: !visible
        }
    }
}

// MARK: - KeyPressBehavior
nonisolated enum KeyPressBehavior: String, CaseIterable, Codable, Hashable, Sendable {
    case pressAndRelease
    case oneShot
    case momentary
    case sticky
}
