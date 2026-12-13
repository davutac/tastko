import CoreGraphics

// MARK: - FunctionToolbarAction
nonisolated enum FunctionToolbarAction: Equatable {
    case key(Key)
    case system(SystemControl)
}

// MARK: - FunctionToolbarItem
nonisolated struct FunctionToolbarItem: Identifiable {
    let id: Int
    let title: String
    let symbol: String?
    let action: FunctionToolbarAction

    static let functionKeys: [Key] = [
        .f1, .f2, .f3, .f4, .f5, .f6, .f7, .f8, .f9, .f10, .f11, .f12,
    ]

    // MARK: - Physical Feedback
    func isPressed(in snapshot: PhysicalKeyboardSnapshot) -> Bool {
        switch action {
        case .key(let key):
            snapshot.pressedKeys.contains(key)
        case .system(let control):
            snapshot.pressedControls.contains(control)
                || control.virtualKey.map(snapshot.pressedKeys.contains) == true
                || (id > 0 && id <= Self.functionKeys.count
                    && snapshot.pressedKeys.contains(Self.functionKeys[id - 1]))
        }
    }

    // MARK: - Input
    var button: PanelEditorButton {
        let primary: KeyAction =
            switch action {
            case .key(let key): .keyStroke(KeyStroke(key))
            case .system(let control): .system(control)
            }
        return PanelEditorButton(
            id: "function-slot-\(id)",
            frame: .zero,
            title: title,
            secondaryTitle: nil,
            fontSize: 12,
            backgroundColor: nil,
            foregroundColor: nil,
            shape: .rectangle,
            primaryAction: primary,
            secondaryAction: primary.addingShiftModifier,
            pressBehavior: .pressAndRelease
        )
    }

    // MARK: - Rows
    static func items(
        functionIsActive: Bool,
        standardKeys: Bool = false,
        map: FunctionKeyMap = .fallback
    ) -> [FunctionToolbarItem] {
        let showNumbers = standardKeys != functionIsActive
        let escape = Self(id: 0, title: "esc", symbol: nil, action: .key(.escape))
        return [escape]
            + functionKeys.enumerated().map { index, key in
                let slot = index + 1
                if !showNumbers, let control = map.controls[slot] {
                    return Self(
                        id: slot,
                        title: control.presentation.title,
                        symbol: control.presentation.symbol,
                        action: .system(control)
                    )
                }
                return Self(id: slot, title: "F\(slot)", symbol: nil, action: .key(key))
            }
    }
}

// MARK: - System Key Labels
nonisolated extension SystemControl {
    var presentation: (title: String, symbol: String) {
        switch self {
        case .brightnessDown: ("Decrease brightness", "sun.min")
        case .brightnessUp: ("Increase brightness", "sun.max")
        case .missionControl: ("Mission Control", "rectangle.3.group")
        case .spotlight: ("Spotlight", "magnifyingglass")
        case .launchpad: ("Launchpad", "square.grid.3x3")
        case .dictation: ("Dictation", "mic")
        case .doNotDisturb: ("Do Not Disturb", "moon")
        case .keyboardLayoutSelect: ("Input source", "globe")
        case .illuminationDown: ("Decrease keyboard brightness", "light.min")
        case .illuminationUp: ("Increase keyboard brightness", "light.max")
        case .illuminationToggle: ("Toggle keyboard backlight", "keyboard")
        case .previousTrack: ("Previous track", "backward.end")
        case .playPause: ("Play or pause", "playpause")
        case .nextTrack: ("Next track", "forward.end")
        case .mute: ("Mute", "speaker.slash")
        case .volumeDown: ("Decrease volume", "speaker.wave.1")
        case .volumeUp: ("Increase volume", "speaker.wave.3")
        }
    }
}
