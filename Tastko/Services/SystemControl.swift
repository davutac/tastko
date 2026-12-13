import AppKit
import CoreGraphics
import IOKit

// MARK: - SystemControl
nonisolated enum SystemControl: String, CaseIterable, Codable, Hashable, Sendable {
    case brightnessDown, brightnessUp, missionControl, spotlight
    case previousTrack, playPause, nextTrack, mute, volumeDown, volumeUp
    case dictation, doNotDisturb, launchpad, keyboardLayoutSelect
    case illuminationDown, illuminationUp, illuminationToggle

    // MARK: - Repeating Controls
    var isRepeatable: Bool {
        switch self {
        case .brightnessDown, .brightnessUp, .volumeDown, .volumeUp, .illuminationDown,
            .illuminationUp:
            true
        default:
            false
        }
    }

    // MARK: - Panel Editor Actions
    init?(panelAction: String) {
        switch panelAction {
        case "VolumeMute": self = .mute
        case "VolumeUp": self = .volumeUp
        case "VolumeDown": self = .volumeDown
        case "BrightnessUp": self = .brightnessUp
        case "BrightnessDown": self = .brightnessDown
        case "Rewind": self = .previousTrack
        case "PlayPause": self = .playPause
        case "FastForward": self = .nextTrack
        case "Search": self = .spotlight
        case "Expose": self = .missionControl
        case "DoNotDisturb": self = .doNotDisturb
        case "VoiceCommand": self = .dictation
        case "KeyboardLayoutSelect": self = .keyboardLayoutSelect
        case "LaunchPad": self = .launchpad
        case "IlluminationUp": self = .illuminationUp
        case "IlluminationDown": self = .illuminationDown
        case "IlluminationToggle": self = .illuminationToggle
        default: return nil
        }
    }

    // MARK: - System Key
    var keyType: Int? {
        switch self {
        case .previousTrack: Int(NX_KEYTYPE_REWIND)
        case .playPause: Int(NX_KEYTYPE_PLAY)
        case .nextTrack: Int(NX_KEYTYPE_FAST)
        case .mute: Int(NX_KEYTYPE_MUTE)
        case .volumeDown: Int(NX_KEYTYPE_SOUND_DOWN)
        case .volumeUp: Int(NX_KEYTYPE_SOUND_UP)
        case .illuminationUp: Int(NX_KEYTYPE_ILLUMINATION_UP)
        case .illuminationDown: Int(NX_KEYTYPE_ILLUMINATION_DOWN)
        case .illuminationToggle: Int(NX_KEYTYPE_ILLUMINATION_TOGGLE)
        default: nil
        }
    }

    // MARK: - Virtual Keys
    var virtualKey: Key? {
        switch self {
        case .missionControl: .missionControl
        case .spotlight: .spotlight
        case .dictation: .dictation
        case .doNotDisturb: .doNotDisturb
        case .launchpad: .launchpad
        case .keyboardLayoutSelect: .keyboardLayoutSelect
        default: nil
        }
    }
}

// MARK: - SystemControlPhase
nonisolated enum SystemControlPhase: Equatable, Sendable {
    case down, autoRepeat, up
}

// MARK: - SystemControlPerforming
@MainActor
protocol SystemControlPerforming {
    func send(_ control: SystemControl, phase: SystemControlPhase, modifiers: KeyModifiers) throws
}

// MARK: - MacOSSystemControlPerformer
nonisolated struct MacOSSystemControlPerformer: SystemControlPerforming {
    private let adjustBrightness: @MainActor (Float) throws -> Void

    // MARK: - Initialization
    init(adjustBrightness: @escaping @MainActor (Float) throws -> Void = DisplayBrightness.adjust) {
        self.adjustBrightness = adjustBrightness
    }

    // MARK: - Execution
    @MainActor func send(
        _ control: SystemControl,
        phase: SystemControlPhase,
        modifiers: KeyModifiers
    ) throws {
        if control == .brightnessDown || control == .brightnessUp {
            guard phase != .up else { return }
            let step: Float = modifiers.contains([.shift, .option]) ? 1 / 64 : 1 / 16
            try adjustBrightness(control == .brightnessUp ? step : -step)
            return
        }
        guard phase == .up || CGPreflightPostEventAccess() else {
            throw KeyboardServiceError.deliveryFailed(
                "Allow Accessibility access to use system controls."
            )
        }
        if let key = control.virtualKey {
            let poster = CGKeyboardEventPoster()
            if phase == .autoRepeat {
                try poster.postKeyRepeat(key, modifiers: modifiers)
            }
            else {
                try poster.postKey(key, modifiers: modifiers, keyDown: phase == .down)
            }
            return
        }
        let auxiliary = try Self.event(
            for: control,
            keyDown: phase != .up,
            modifiers: modifiers,
            isRepeat: phase == .autoRepeat
        )
        guard let event = auxiliary.cgEvent else { throw KeyboardServiceError.eventCreationFailed }
        event.setIntegerValueField(
            .eventSourceUserData,
            value: CGKeyboardEventPoster.predictionEventTag
        )
        event.post(tap: .cghidEventTap)
    }

    // MARK: - Auxiliary Key Events
    @MainActor static func event(
        for control: SystemControl,
        keyDown: Bool,
        modifiers: KeyModifiers = [],
        isRepeat: Bool = false
    ) throws -> NSEvent {
        let state = Int(keyDown ? NX_KEYDOWN : NX_KEYUP) << 8
        guard let keyType = control.keyType,
            let event = NSEvent.otherEvent(
                with: .systemDefined,
                location: .zero,
                modifierFlags: NSEvent.ModifierFlags(
                    rawValue: UInt(modifiers.cgEventFlags.rawValue)
                ),
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: 0,
                context: nil,
                subtype: Int16(NX_SUBTYPE_AUX_CONTROL_BUTTONS),
                data1: (keyType << 16) | state | (isRepeat ? 1 : 0),
                data2: -1
            )
        else { throw KeyboardServiceError.eventCreationFailed }
        return event
    }
}
