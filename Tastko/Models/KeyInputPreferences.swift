import AppKit
import Defaults

// MARK: - KeyActivation
nonisolated enum KeyActivation: String, Defaults.Serializable, Sendable {
    case system, mouseDown, mouseUp
}

// MARK: - KeyRightClick
nonisolated enum KeyRightClick: String, Defaults.Serializable, Sendable {
    case system, primary, shifted, disabled
}

// MARK: - KeyPointerOptions
nonisolated struct KeyPointerOptions: Equatable, Sendable {
    var enterOnRelease: Bool
    var rightClick: KeyActionTrigger?

    // MARK: - System Settings
    @MainActor static let universalAccess = UserDefaults(suiteName: "com.apple.universalaccess")

    @MainActor static var current: Self {
        resolve(
            activation: Defaults[.keyActivation],
            rightClick: Defaults[.keyRightClick],
            systemMouseOption: universalAccess?.integer(forKey: "virtualKeyboardMouseOption") ?? 0,
            systemRightClick: universalAccess?.object(forKey: "virtualKeyboardUseRightClick")
                as? Bool
        )
    }

    // MARK: - Resolution
    static func resolve(
        activation: KeyActivation,
        rightClick: KeyRightClick,
        systemMouseOption: Int,
        systemRightClick: Bool?
    ) -> Self {
        let onRelease = activation == .mouseUp || (activation == .system && systemMouseOption == 1)
        let trigger: KeyActionTrigger? =
            switch rightClick {
            case .system: systemRightClick == true ? .leftClick : nil
            case .primary: .leftClick
            case .shifted: .rightClick
            case .disabled: nil
            }
        return Self(enterOnRelease: onRelease, rightClick: trigger)
    }
}

// MARK: - KeyRepeatTiming
nonisolated struct KeyRepeatTiming: Sendable {
    let delay: Duration
    let interval: Duration

    // MARK: - System Repeat
    @MainActor static var current: Self? {
        let delay = NSEvent.keyRepeatDelay
        let interval = NSEvent.keyRepeatInterval
        guard delay.isFinite, interval.isFinite, delay > 0, interval > 0 else { return nil }
        return Self(delay: .seconds(delay), interval: .seconds(interval))
    }
}
