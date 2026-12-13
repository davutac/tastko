import AppKit
import ApplicationServices
import IOKit
import Observation

// MARK: - PhysicalKeyboardState
@Observable
@MainActor
final class PhysicalKeyboardState {
    static let shared = PhysicalKeyboardState()

    // Stored separately so a view observes only the state it shows.
    private(set) var pressedKeys: Set<Key> = []
    private(set) var modifiers: Set<ModifierKey> = []
    private(set) var isCapsLockEnabled = false
    private(set) var pressedControls: Set<SystemControl> = []
    /// Created up front: reading one key never observes the whole `pressedKeys` set.
    @ObservationIgnored private let keyPressFlags = Dictionary(
        uniqueKeysWithValues: Key.allCases.map { ($0, KeyPressFlag()) }
    )
    /// Per-control pressed flags so toolbar items never observe the full `snapshot`.
    @ObservationIgnored private let controlPressFlags = Dictionary(
        uniqueKeysWithValues: SystemControl.allCases.map { ($0, KeyPressFlag()) }
    )
    @ObservationIgnored private static let modifierAndCapsKeys: [Key] =
        ModifierKey.allCases.map(\.key) + [.capsLock]
    @ObservationIgnored private var localMonitor: Any?
    @ObservationIgnored private var globalMonitor: Any?
    @ObservationIgnored var onExternalInput: (() -> Void)?
    @ObservationIgnored private var workspaceObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var controlDates: [SystemControl: Date] = [:]
    @ObservationIgnored private let readHardware: () -> PhysicalKeyboardSnapshot
    @ObservationIgnored private let usesDefaultHardware: Bool
    @ObservationIgnored private let canObserve: () -> Bool
    @ObservationIgnored private var isRunning = false
    @ObservationIgnored private var syntheticKeys: Set<Key> = []
    @ObservationIgnored private var syntheticKeysDown: Set<Key> = []
    @ObservationIgnored private var overlappingPhysicalKeys: Set<Key> = []

    // MARK: - Initialization
    init(
        readHardware: (() -> PhysicalKeyboardSnapshot)? = nil,
        canObserve: @escaping () -> Bool = {
            AXIsProcessTrusted() || CGPreflightListenEventAccess()
        }
    ) {
        self.usesDefaultHardware = readHardware == nil
        self.readHardware = readHardware ?? PhysicalKeyboardState.hardwareSnapshot
        self.canObserve = canObserve
    }

    // MARK: - State
    /// The complete state. Reading it observes every part, so views that show a
    /// single key use `isPressed(_:)` instead.
    private(set) var snapshot: PhysicalKeyboardSnapshot {
        get {
            PhysicalKeyboardSnapshot(
                pressedKeys: pressedKeys,
                modifiers: modifiers,
                isCapsLockEnabled: isCapsLockEnabled,
                pressedControls: pressedControls
            )
        }
        set {
            // Assign only changed parts, so unchanged ones notify no observers.
            if pressedKeys != newValue.pressedKeys {
                for key in pressedKeys.symmetricDifference(newValue.pressedKeys) {
                    keyPressFlags[key]?.isPressed = newValue.pressedKeys.contains(key)
                }
                pressedKeys = newValue.pressedKeys
            }
            if modifiers != newValue.modifiers { modifiers = newValue.modifiers }
            if isCapsLockEnabled != newValue.isCapsLockEnabled {
                isCapsLockEnabled = newValue.isCapsLockEnabled
            }
            if pressedControls != newValue.pressedControls {
                for control in pressedControls.symmetricDifference(newValue.pressedControls) {
                    controlPressFlags[control]?.isPressed = newValue.pressedControls.contains(
                        control
                    )
                }
                pressedControls = newValue.pressedControls
            }
        }
    }

    var modifierFlags: KeyModifiers {
        PhysicalKeyboardSnapshot(modifiers: modifiers, isCapsLockEnabled: isCapsLockEnabled)
            .modifierFlags
    }

    /// Whether an on-screen key's action is physically pressed. Observes only that
    /// key (and modifiers only when the stroke carries modifier requirements).
    func isPressed(_ action: KeyAction) -> Bool {
        switch action {
        case .keyStroke(let stroke):
            guard keyPressFlags[stroke.key]?.isPressed == true else { return false }
            if stroke.modifiers.isEmpty { return true }
            return PhysicalKeyboardSnapshot(
                pressedKeys: [stroke.key],
                modifiers: modifiers,
                isCapsLockEnabled: isCapsLockEnabled
            ).isPressed(action)
        case .modifier(let modifier):
            return modifiers.contains(modifier)
        case .system(let control):
            return isPressed(control)
        default:
            return false
        }
    }

    /// Whether a function-toolbar item is physically pressed. Observes only that item's key
    /// and/or control flag.
    func isPressed(_ item: FunctionToolbarItem) -> Bool {
        switch item.action {
        case .key(let key):
            return keyPressFlags[key]?.isPressed == true
        case .system(let control):
            if isPressed(control) { return true }
            guard item.id > 0, item.id <= FunctionToolbarItem.functionKeys.count else {
                return false
            }
            return keyPressFlags[FunctionToolbarItem.functionKeys[item.id - 1]]?.isPressed == true
        }
    }

    // MARK: - System Controls
    private func isPressed(_ control: SystemControl) -> Bool {
        if let key = control.virtualKey { return keyPressFlags[key]?.isPressed == true }
        return controlPressFlags[control]?.isPressed == true
    }

    // MARK: - Lifecycle
    func start() {
        guard !isRunning else {
            refresh()
            return
        }
        isRunning = true
        let events: NSEvent.EventTypeMask = [.keyDown, .keyUp, .flagsChanged, .systemDefined]
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: events) { [weak self] event in
            MainActor.assumeIsolated { self?.receive(event) }
            return event
        }
        let center = NSWorkspace.shared.notificationCenter
        for name in [
            NSWorkspace.didActivateApplicationNotification, NSWorkspace.didWakeNotification,
            NSWorkspace.sessionDidBecomeActiveNotification,
        ] {
            workspaceObservers.append(
                center.addObserver(forName: name, object: nil, queue: .main) {
                    [weak self] _ in MainActor.assumeIsolated { self?.refresh() }
                }
            )
        }
        for name in [
            NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification,
        ] {
            workspaceObservers.append(
                center.addObserver(forName: name, object: nil, queue: .main) {
                    [weak self] _ in MainActor.assumeIsolated { self?.reset() }
                }
            )
        }
        refresh()
    }

    func stop() {
        isRunning = false
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        localMonitor = nil
        globalMonitor = nil
        workspaceObservers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        workspaceObservers.removeAll()
        reset()
    }

    func reset() {
        snapshot = PhysicalKeyboardSnapshot()
        controlDates.removeAll()
        overlappingPhysicalKeys.removeAll()
    }

    func refresh() {
        guard canObserve() else {
            if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
            globalMonitor = nil
            reset()
            return
        }
        if isRunning, globalMonitor == nil {
            globalMonitor = NSEvent.addGlobalMonitorForEvents(
                matching: [
                    .keyDown, .keyUp, .flagsChanged, .systemDefined,
                    .leftMouseDown, .rightMouseDown, .otherMouseDown,
                ]
            ) { [weak self] event in
                MainActor.assumeIsolated { self?.receive(event) }
            }
        }
        var current = filteringSyntheticKeys(from: readHardware())
        controlDates = controlDates.filter { Date().timeIntervalSince($0.value) < 2 }
        current.pressedControls = Set(controlDates.keys)
        if current != snapshot { snapshot = current }
    }

    // MARK: - Events
    func receive(_ event: NSEvent) {
        guard canObserve() else {
            reset()
            return
        }
        if event.cgEvent?.getIntegerValueField(.eventSourceUserData)
            == CGKeyboardEventPoster.predictionEventTag
        {
            if event.type == .keyDown || event.type == .keyUp,
                let key = Key(rawValue: event.keyCode)
            {
                // Observed events can lag behind a newer posted press.
                maskSyntheticKey(key)
            }
            return
        }
        switch event.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            onExternalInput?()
        case .keyDown, .keyUp:
            if event.type == .keyDown { onExternalInput?() }
            guard let key = Key(rawValue: event.keyCode) else { return }
            recordPhysicalKey(key, isDown: event.type == .keyDown)
            snapshot.setKey(key, isDown: event.type == .keyDown)
        case .flagsChanged:
            let rawHardware: PhysicalKeyboardSnapshot
            if usesDefaultHardware {
                rawHardware = Self.modifierHardwareSnapshot(
                    eventKeyCode: event.keyCode,
                    currentCapsLock: isCapsLockEnabled
                )
            }
            else {
                rawHardware = readHardware()
            }
            if let key = Key(rawValue: event.keyCode) {
                recordPhysicalKey(key, isDown: rawHardware.pressedKeys.contains(key))
            }
            let hardware = filteringSyntheticKeys(from: rawHardware)
            var next = snapshot
            next.modifiers = hardware.modifiers
            next.isCapsLockEnabled = hardware.isCapsLockEnabled
            for key in Self.modifierAndCapsKeys {
                next.setKey(key, isDown: hardware.pressedKeys.contains(key))
            }
            snapshot = next
        case .systemDefined:
            guard event.subtype.rawValue == Int16(NX_SUBTYPE_AUX_CONTROL_BUTTONS),
                let control = Self.control(for: (event.data1 >> 16) & 0xFFFF)
            else { return }
            let state = (event.data1 >> 8) & 0xFF
            if state == NX_KEYDOWN {
                snapshot.pressedControls.insert(control)
                controlDates[control] = Date()
            }
            else if state == NX_KEYUP {
                snapshot.pressedControls.remove(control)
                controlDates.removeValue(forKey: control)
            }
        default:
            break
        }
    }

    // MARK: - Synthetic Input
    func recordPostedKey(_ key: Key, isDown: Bool) {
        maskSyntheticKey(key)
        if isDown {
            syntheticKeysDown.insert(key)
        }
        else {
            syntheticKeysDown.remove(key)
        }
    }

    // MARK: - Posted Flags
    /// System-focus delivery on the lock screen can mark a modifier down in
    /// the HID state without a flagsChanged event. Exclude these synthetic flags
    /// during polling, and keep independently observed physical keys.
    func recordPostedFlags(_ flags: CGEventFlags) {
        guard !flags.isEmpty else { return }
        if flags.contains(.maskShift) { maskSyntheticKey(.leftShift) }
        if flags.contains(.maskControl) { maskSyntheticKey(.leftControl) }
        if flags.contains(.maskAlternate) { maskSyntheticKey(.leftOption) }
        if flags.contains(.maskCommand) { maskSyntheticKey(.leftCommand) }
        if flags.contains(.maskSecondaryFn) { maskSyntheticKey(.function) }
    }

    // MARK: - Poll Masking
    private func maskSyntheticKey(_ key: Key) {
        if syntheticKeys.insert(key).inserted, pressedKeys.contains(key) {
            overlappingPhysicalKeys.insert(key)
        }
    }

    // MARK: - Physical Overlap
    private func recordPhysicalKey(_ key: Key, isDown: Bool) {
        guard syntheticKeys.contains(key) else { return }
        if isDown {
            overlappingPhysicalKeys.insert(key)
        }
        else {
            overlappingPhysicalKeys.remove(key)
        }
    }

    // MARK: - Poll Reconciliation
    private func filteringSyntheticKeys(from hardware: PhysicalKeyboardSnapshot)
        -> PhysicalKeyboardSnapshot
    {
        guard !syntheticKeys.isEmpty else { return hardware }
        // Posting is asynchronous: keep masking a released virtual key until the
        // system state catches up. Real key events still track overlapping presses.
        let released = syntheticKeys.subtracting(syntheticKeysDown)
            .subtracting(hardware.pressedKeys).subtracting(overlappingPhysicalKeys)
        syntheticKeys.subtract(released)
        let excluded = syntheticKeys.subtracting(overlappingPhysicalKeys)
        var current = hardware
        current.pressedKeys.subtract(excluded)
        current.pressedKeys.formUnion(overlappingPhysicalKeys)
        current.modifiers = Set(
            ModifierKey.allCases.filter { current.pressedKeys.contains($0.key) }
        )
        return current
    }

    // MARK: - Hardware
    /// Polls only the 9 modifier keys and skips IOKit Caps Lock reads unless Caps Lock changed,
    /// avoiding 108 redundant `CGEventSource.keyState` calls on every physical modifier event.
    nonisolated private static func modifierHardwareSnapshot(
        eventKeyCode: UInt16,
        currentCapsLock: Bool
    ) -> PhysicalKeyboardSnapshot {
        var keys: Set<Key> = []
        for modifier in ModifierKey.allCases {
            let key = modifier.key
            if key != .function, CGEventSource.keyState(.hidSystemState, key: key.cgKeyCode) {
                keys.insert(key)
            }
        }
        let hidFlags = CGEventSource.flagsState(.hidSystemState)
        let combinedCapsLock = CGEventSource.flagsState(.combinedSessionState)
            .contains(.maskAlphaShift)
        let capsLockEnabled: Bool
        if eventKeyCode == Key.capsLock.rawValue || combinedCapsLock != currentCapsLock {
            capsLockEnabled = SystemCapsLock.currentState() ?? combinedCapsLock
        }
        else {
            capsLockEnabled = currentCapsLock
        }
        return hardwareSnapshot(
            pressedKeys: keys,
            flags: hidFlags,
            capsLockEnabled: capsLockEnabled
        )
    }
    nonisolated static func hardwareSnapshot() -> PhysicalKeyboardSnapshot {
        let keys = Set(
            Key.allCases.filter {
                CGEventSource.keyState(.hidSystemState, key: $0.cgKeyCode)
            }
        )
        // Caps Lock is a system latch, not a physical key-down flag. Read the same
        // IOHID state that SystemCapsLock.toggle verifies; HID event flags can disagree.
        let capsLockEnabled =
            SystemCapsLock.currentState()
            ?? CGEventSource.flagsState(.combinedSessionState).contains(.maskAlphaShift)
        return hardwareSnapshot(
            pressedKeys: keys,
            flags: CGEventSource.flagsState(.hidSystemState),
            capsLockEnabled: capsLockEnabled
        )
    }

    // MARK: - Hardware State Reconciliation
    nonisolated static func hardwareSnapshot(
        pressedKeys: Set<Key>,
        flags: CGEventFlags,
        capsLockEnabled: Bool? = nil
    ) -> PhysicalKeyboardSnapshot {
        var keys = pressedKeys
        // Caps Lock's keycode bit can stay set after the key is released, even
        // while the lock is off. Its separate latch state drives the highlight.
        keys.remove(.capsLock)
        // Fn's keycode bit can remain set while Fn is up, or be absent while Fn is down.
        // Its modifier flag is authoritative in both cases.
        keys.remove(.function)
        if flags.contains(.maskSecondaryFn) { keys.insert(.function) }
        let modifiers = Set(ModifierKey.allCases.filter { keys.contains($0.key) })
        return PhysicalKeyboardSnapshot(
            pressedKeys: keys,
            modifiers: modifiers,
            isCapsLockEnabled: capsLockEnabled ?? flags.contains(.maskAlphaShift)
        )
    }

    // MARK: - Media Keys
    nonisolated static func control(for keyType: Int) -> SystemControl? {
        switch Int32(keyType) {
        case NX_KEYTYPE_BRIGHTNESS_DOWN: .brightnessDown
        case NX_KEYTYPE_BRIGHTNESS_UP: .brightnessUp
        case NX_KEYTYPE_SOUND_DOWN: .volumeDown
        case NX_KEYTYPE_SOUND_UP: .volumeUp
        case NX_KEYTYPE_ILLUMINATION_UP: .illuminationUp
        case NX_KEYTYPE_ILLUMINATION_DOWN: .illuminationDown
        case NX_KEYTYPE_ILLUMINATION_TOGGLE: .illuminationToggle
        case NX_KEYTYPE_MUTE: .mute
        case NX_KEYTYPE_PLAY: .playPause
        case NX_KEYTYPE_PREVIOUS, NX_KEYTYPE_REWIND: .previousTrack
        case NX_KEYTYPE_NEXT, NX_KEYTYPE_FAST: .nextTrack
        default: nil
        }
    }
}

// MARK: - KeyPressFlag
/// One key's pressed state, observed on its own.
@Observable
@MainActor
private final class KeyPressFlag {
    var isPressed = false
}
