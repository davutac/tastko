import CoreGraphics
import Foundation
import Observation

// MARK: - KeyboardService
/// The single entry point for keyboard output.
///
/// Keystrokes arrive fully resolved: their flags already include latched, held, and
/// Caps Lock state (see `KeyResolver`), and they are delivered as given. The
/// service gates input on the lock screen, reports typing to the prediction
/// context, and records a receipt or error for every delivery.
@Observable
@MainActor
final class KeyboardService {
    static let shared = KeyboardService()

    let physicalKeyboard: PhysicalKeyboardState

    var inputDidChange: (() -> Void)?
    weak var typingObserver: (any KeyboardTypingObserving)?

    private(set) var isScreenLocked = false
    /// Changes whenever held input is cancelled, so pending UI work can tell it is stale.
    private(set) var inputSession = UUID()
    private(set) var lastError: KeyboardServiceError?
    private(set) var lastReceipt: KeyboardDeliveryReceipt?

    @ObservationIgnored private let synthesizer: KeyEventSynthesizer
    @ObservationIgnored private let targetResolver: any KeyboardTargetResolving
    @ObservationIgnored private let eventPoster: any KeyboardEventPosting
    @ObservationIgnored private let keyLabels: KeyboardLayoutTranslator?
    @ObservationIgnored private let systemControlPerformer: any SystemControlPerforming
    @ObservationIgnored private var systemPresses:
        [KeyPress: (control: SystemControl, flags: KeyModifiers)] = [:]
    @ObservationIgnored private let canPostEvents: () -> Bool
    @ObservationIgnored private let toggleSystemCapsLock: @MainActor () throws -> Bool
    @ObservationIgnored private var lockScreenInputEnabled = false
    @ObservationIgnored private var externalModifiers: ExternalModifierBridge?

    // MARK: - Initialization
    convenience init() {
        self.init(
            targetResolver: AccessibilityService.shared,
            eventPoster: CGKeyboardEventPoster(),
            canPostEvents: {
                (getuid() != 0 || LoginWindowSession.isActive) && CGPreflightPostEventAccess()
            },
            physicalKeyboard: .shared,
            keyLabels: KeyboardLanguageService.shared.keyLabels
        )
        externalModifiers = ExternalModifierBridge { [weak self] in
            self?.releaseLatchedModifiers()
        }
    }

    init(
        targetResolver: any KeyboardTargetResolving,
        eventPoster: any KeyboardEventPosting,
        systemControlPerformer: any SystemControlPerforming = MacOSSystemControlPerformer(),
        canPostEvents: @escaping () -> Bool = { CGPreflightPostEventAccess() },
        physicalKeyboard: PhysicalKeyboardState? = nil,
        keyLabels: KeyboardLayoutTranslator? = nil,
        toggleSystemCapsLock: @escaping @MainActor () throws -> Bool = SystemCapsLock.toggle
    ) {
        let physicalKeyboard = physicalKeyboard ?? PhysicalKeyboardState()
        self.physicalKeyboard = physicalKeyboard
        self.keyLabels = keyLabels
        if let keyLabels {
            physicalKeyboard.onExternalInput = { [weak keyLabels] in keyLabels?.resetComposition() }
        }
        self.synthesizer = KeyEventSynthesizer(poster: eventPoster) {
            physicalKeyboard.modifierFlags
        }
        self.targetResolver = targetResolver
        self.eventPoster = eventPoster
        self.systemControlPerformer = systemControlPerformer
        self.canPostEvents = canPostEvents
        self.toggleSystemCapsLock = toggleSystemCapsLock
    }

    // MARK: - Modifier State
    /// One-shot modifiers that apply to the next key.
    var latchedModifiers: Set<ModifierKey> { synthesizer.latchedModifiers }

    /// Persistent selections, including Fn, shown separately from one-shot keys.
    var lockedModifiers: Set<ModifierKey> { synthesizer.lockedModifiers }

    /// Includes physical keys and modifiers actively held for a key or macro.
    var heldModifiers: Set<ModifierKey> {
        physicalKeyboard.modifiers.union(synthesizer.heldModifiers)
    }

    var effectiveModifiers: Set<ModifierKey> {
        let latched = latchedModifiers
        let held = heldModifiers
        if latched.isEmpty { return held }
        if held.isEmpty { return latched }
        return latched.union(held)
    }

    var isCapsLockEnabled: Bool { physicalKeyboard.isCapsLockEnabled }

    /// Flags a key pressed now would carry.
    var modifierFlags: KeyModifiers {
        effectiveModifiers.flags.union(isCapsLockEnabled ? .capsLock : [])
    }

    // MARK: - Keystrokes
    /// Presses and releases a key. Latched modifiers the stroke carries are consumed.
    @discardableResult
    func tap(_ stroke: KeyStroke) throws -> KeyboardDeliveryReceipt {
        if stroke.key == .capsLock { return try toggleCapsLock() }
        return try deliverInput {
            try checkSystemControl(stroke.key)
            notifyPreparingInput()
            reserveLatchedModifiers()
            try synthesizer.tap(stroke)
            notifyPosted(stroke)
            return .systemKeyEvent(summary: "key(\(stroke.key))")
        }
    }

    /// Holds a key down until `endPress(_:modifiers:)`.
    func beginPress(_ stroke: KeyStroke) throws -> KeyPress {
        var press: KeyPress?
        try deliverInput {
            try checkSystemControl(stroke.key)
            notifyPreparingInput()
            reserveLatchedModifiers()
            press = try synthesizer.beginPress(stroke)
            notifyPosted(stroke)
            return .systemKeyEvent(summary: "key(\(stroke.key)) pressed")
        }
        guard let press else { throw KeyboardServiceError.eventCreationFailed }
        return press
    }

    /// Posts an autorepeat for a held key. Pass `modifiers` to follow re-resolved
    /// flags; without them the press follows physical modifier changes.
    func repeatPress(_ press: KeyPress, modifiers: KeyModifiers? = nil) throws {
        do {
            try checkLockScreenInput()
            if let held = systemPresses[press] {
                guard !isScreenLocked, held.control.isRepeatable else { return }
                try systemControlPerformer.send(
                    held.control,
                    phase: .autoRepeat,
                    modifiers: held.flags
                )
                return
            }
            notifyPreparingInput()
            if let stroke = try synthesizer.repeatPress(press, modifiers: modifiers) {
                notifyPosted(stroke)
            }
        }
        catch { throw recordFailure(error) }
    }

    func endPress(_ press: KeyPress, modifiers: KeyModifiers? = nil) throws {
        guard synthesizer.isHolding(press) || systemPresses[press] != nil else { return }
        try deliver {
            if let held = systemPresses[press] {
                try systemControlPerformer.send(held.control, phase: .up, modifiers: held.flags)
                systemPresses[press] = nil
            }
            else {
                try synthesizer.endPress(press, modifiers: modifiers)
            }
            return .systemKeyEvent(summary: "key released")
        }
    }

    /// Releases every held key and invalidates the current input session.
    func cancelPresses() {
        keyLabels?.resetComposition()
        inputSession = UUID()
        guard synthesizer.hasPresses || !systemPresses.isEmpty else { return }
        _ = try? deliver {
            var failure: (any Error)?
            do { try synthesizer.endAllPresses() }
            catch { failure = error }
            for (press, held) in systemPresses {
                do {
                    try systemControlPerformer.send(held.control, phase: .up, modifiers: held.flags)
                    systemPresses[press] = nil
                }
                catch { failure = failure ?? error }
            }
            if let failure { throw failure }
            return .systemKeyEvent(summary: "held keys released")
        }
    }

    // MARK: - Modifier Keys
    /// Latches a one-shot modifier for the next key, or releases its latch.
    @discardableResult
    func toggleLatch(_ modifier: ModifierKey, lockIfLatched: Bool = false) throws
        -> KeyboardDeliveryReceipt
    {
        return try deliverInput {
            try synthesizer.toggleLatch(modifier, lockIfLatched: lockIfLatched)
            return .modifierState(summary: "modifier(\(modifier) toggled)")
        }
    }

    // MARK: - Modifier Lock
    @discardableResult
    func toggleLock(_ modifier: ModifierKey) throws -> KeyboardDeliveryReceipt {
        try deliverInput {
            try synthesizer.toggleLock(modifier)
            return .modifierState(summary: "modifier(\(modifier) lock toggled)")
        }
    }

    // MARK: - Momentary Modifiers
    func beginModifier(_ modifier: ModifierKey) throws -> KeyPress {
        var press: KeyPress?
        try deliverInput {
            press = try synthesizer.beginModifier(modifier)
            return .modifierState(summary: "modifier(\(modifier) held)")
        }
        guard let press else { throw KeyboardServiceError.eventCreationFailed }
        return press
    }

    // MARK: - Tap Modifier
    @discardableResult
    func tapModifier(_ modifier: ModifierKey) throws -> KeyboardDeliveryReceipt {
        return try deliverInput {
            try synthesizer.tapModifier(modifier)
            return .systemKeyEvent(summary: "modifier(\(modifier))")
        }
    }

    // MARK: - Caps Lock
    @discardableResult
    func toggleCapsLock() throws -> KeyboardDeliveryReceipt {
        try deliverInput {
            let isEnabled = try toggleSystemCapsLock()
            physicalKeyboard.refresh()
            try synthesizer.postCapsLock(isEnabled: isEnabled)
            return .systemKeyEvent(summary: "caps lock \(isEnabled ? "enabled" : "disabled")")
        }
    }

    /// Releases latched modifiers that text inserted another way consumed, as `type(_:)` does.
    /// Failures are recorded, not thrown.
    func releaseLatchedModifiers() {
        do { try synthesizer.releaseModifiers() }
        catch { _ = recordFailure(error) }
        syncExternalModifiers()
    }

    // MARK: - Release All
    /// Releases held keys, latched modifiers, and locks. Failures are recorded, not thrown.
    func releaseAll() {
        cancelPresses()
        do { try synthesizer.releaseModifiers(includingLocks: true) }
        catch { _ = recordFailure(error) }
        externalModifiers?.reset()
    }

    // MARK: - Text
    /// Types text into the focused element and consumes latched modifiers.
    @discardableResult
    func type(_ text: String) throws -> KeyboardDeliveryReceipt {
        try type(text, mixedMacroProcess: nil)
    }

    // MARK: - Ordered Macro Text
    @discardableResult
    private func type(_ text: String, mixedMacroProcess: pid_t?) throws -> KeyboardDeliveryReceipt {
        guard !text.isEmpty else { return recordSuccess(.noOperation(summary: "empty text")) }
        return try deliverInput {
            keyLabels?.resetComposition()
            if isScreenLocked {
                try eventPoster.postTextToSystemFocus(text)
                try synthesizer.releaseModifiers()
                return .systemKeyEvent(summary: "Input submitted to system focus")
            }
            let target = try targetResolver.focusedKeyboardTarget()
            if let mixedMacroProcess, mixedMacroProcess != target.processIdentifier {
                throw KeyboardServiceError.deliveryFailed(
                    "The application changed during the macro."
                )
            }
            typingObserver?.prepareForInput()
            reserveLatchedModifiers()
            // Posting a literal directly to a process can overtake a preceding
            // keystroke. Keep mixed recordings on the same ordered event stream.
            if mixedMacroProcess != nil {
                try eventPoster.postTextToSystemFocus(text)
            }
            else {
                try eventPoster.postText(text, to: target)
            }
            typingObserver?.didPostText(text)
            try synthesizer.releaseModifiers()
            return KeyboardDeliveryReceipt(
                method: .textEvent,
                target: target,
                summary: "text(\(text.count) characters)"
            )
        }
    }

    /// Inserts a prediction into the target it was validated against.
    @discardableResult
    func insertPrediction(
        _ text: String,
        deletingBackward count: Int = 0,
        into target: FocusedKeyboardTarget
    ) throws -> KeyboardDeliveryReceipt {
        try deliver {
            guard !isScreenLocked else {
                throw KeyboardServiceError.deliveryFailed("Predictions are paused while locked.")
            }
            keyLabels?.resetComposition()
            if count > 0 || !text.isEmpty { reserveLatchedModifiers() }
            if count > 0 {
                typingObserver?.resetTypingSession()
                try eventPoster.replacePrefix(count, with: text, to: target)
            }
            else if !text.isEmpty {
                typingObserver?.prepareForInput()
                try eventPoster.postText(text, to: target)
                typingObserver?.didPostText(text)
            }
            if count > 0 || !text.isEmpty { try synthesizer.releaseModifiers() }
            return KeyboardDeliveryReceipt(
                method: .textEvent,
                target: target,
                summary: "prediction(\(text.count) characters)"
            )
        }
    }

    // MARK: - System Controls
    @discardableResult
    func perform(_ control: SystemControl) throws -> KeyboardDeliveryReceipt {
        let press = try beginSystemControl(control)
        try endPress(press)
        return recordSuccess(.systemKeyEvent(summary: "system control \(control.rawValue)"))
    }

    // MARK: - Held System Controls
    func beginSystemControl(_ control: SystemControl) throws -> KeyPress {
        let press = KeyPress()
        try deliver {
            guard !isScreenLocked else {
                throw KeyboardServiceError.deliveryFailed(
                    "System controls are paused while locked."
                )
            }
            keyLabels?.resetComposition()
            let flags = modifierFlags.intersection([.command, .control, .shift, .option])
            reserveLatchedModifiers()
            try synthesizer.releaseModifiers()
            try systemControlPerformer.send(control, phase: .down, modifiers: flags)
            systemPresses[press] = (control, flags)
            return .systemKeyEvent(summary: "system control \(control.rawValue) pressed")
        }
        return press
    }

    // MARK: - Lock-Screen Input
    func setScreenLocked(_ locked: Bool, allowsInput: Bool) {
        guard isScreenLocked != locked || lockScreenInputEnabled != allowsInput else { return }
        lastError = nil
        releaseAll()
        eventPoster.setLockScreenDelivery(locked)
        isScreenLocked = locked
        lockScreenInputEnabled = allowsInput
        physicalKeyboard.reset()
        inputSession = UUID()
        typingObserver?.resetTypingSession()
        lastReceipt = nil
    }

    // MARK: - Raw System Keys
    /// A recorded virtual key can represent the same control as an ActionSystem button.
    private func checkSystemControl(_ key: Key) throws {
        if isScreenLocked && key.isSystemControl {
            throw KeyboardServiceError.deliveryFailed("System controls are paused while locked.")
        }
    }

    // MARK: - Lock-Screen Permission
    private func checkLockScreenInput() throws {
        guard isScreenLocked else { return }
        guard lockScreenInputEnabled else {
            throw KeyboardServiceError.deliveryFailed(
                "Lock-screen keyboard is disabled in Settings."
            )
        }
        guard canPostEvents() else {
            throw KeyboardServiceError.accessibility(.accessibilityNotAuthorized)
        }
    }

    // MARK: - Typing Observation
    private func notifyPreparingInput() {
        if !isScreenLocked { typingObserver?.prepareForInput() }
    }

    private func notifyPosted(_ stroke: KeyStroke) {
        guard !isScreenLocked else { return }
        keyLabels?.didPost(stroke)
        typingObserver?.didPostKey(stroke)
    }

    // MARK: - One-Shot Ownership
    private func reserveLatchedModifiers() {
        guard !isScreenLocked, !synthesizer.latchedModifiers.isEmpty else { return }
        // The on-screen action owns the latch before it posts. Disable the
        // outside hook before queuing the key down, while keeping locks active.
        // Recording success or failure reconciles the actual remaining state.
        externalModifiers?.update(latched: [], held: synthesizer.externalHeldFlags)
    }

    // MARK: - Delivery Recording
    private func syncExternalModifiers() {
        guard let externalModifiers, !isScreenLocked else { return }
        externalModifiers.update(
            latched: synthesizer.modifiers.latched.flags,
            held: synthesizer.externalHeldFlags
        )
    }

    /// Runs new input after the lock-screen check and records the outcome.
    @discardableResult
    private func deliverInput(
        _ body: () throws -> KeyboardDeliveryReceipt
    ) throws -> KeyboardDeliveryReceipt {
        try deliver {
            try checkLockScreenInput()
            return try body()
        }
    }

    /// Records the outcome of a delivery. Releases skip the lock-screen check so
    /// keys pressed before a lock can always come back up.
    @discardableResult
    private func deliver(
        _ body: () throws -> KeyboardDeliveryReceipt
    ) throws -> KeyboardDeliveryReceipt {
        do { return recordSuccess(try body()) }
        catch { throw recordFailure(error) }
    }

    private func recordSuccess(_ receipt: KeyboardDeliveryReceipt) -> KeyboardDeliveryReceipt {
        syncExternalModifiers()
        if lastError != nil { lastError = nil }
        guard !isScreenLocked else {
            if lastReceipt != nil { lastReceipt = nil }
            return KeyboardDeliveryReceipt(
                method: receipt.method,
                summary: "Lock-screen input; acceptance unverified"
            )
        }
        if lastReceipt != receipt { lastReceipt = receipt }
        inputDidChange?()
        return receipt
    }

    private func recordFailure(_ error: any Error) -> KeyboardServiceError {
        syncExternalModifiers()
        keyLabels?.resetComposition()
        typingObserver?.resetTypingSession()
        let serviceError = KeyboardServiceError(error)
        if lastError != serviceError { lastError = serviceError }
        return serviceError
    }
}

// MARK: - KeyboardMacroPress
@MainActor
final class KeyboardMacroPress {
    fileprivate enum Part {
        case press(KeyPress, KeyModifiers?)
        case text(String)
    }

    fileprivate var parts: [Part] = []
    fileprivate let session: UUID
    fileprivate var mixedMacroProcess: pid_t?
    fileprivate var hasEnded = false

    // MARK: - Initialization
    fileprivate init(session: UUID) {
        self.session = session
    }
}

// MARK: - Panel Editor Macros
extension KeyboardService {
    // MARK: - Macro Activation
    /// Activate all events in order. Only unmodified strokes use the keyboard's current
    /// selection. Explicit modifier events in the recording stay down through the group.
    func beginMacro(_ steps: [KeyMacroStep]) throws -> KeyboardMacroPress {
        let group = KeyboardMacroPress(session: inputSession)
        var recorded: KeyModifiers = []
        let selection = modifierFlags
        do {
            guard !isScreenLocked, !steps.isEmpty else {
                throw KeyboardServiceError.deliveryFailed("This keyboard macro is unavailable.")
            }
            let containsText = steps.contains {
                if case .text = $0 {
                    true
                }
                else {
                    false
                }
            }
            let containsKey = steps.contains {
                if case .key = $0 {
                    true
                }
                else {
                    false
                }
            }
            if containsText && containsKey {
                // Reject a secure or unavailable target before sending even the first key.
                group.mixedMacroProcess = try targetResolver.focusedKeyboardTarget()
                    .processIdentifier
            }
            for step in steps {
                switch step {
                case .key(let stroke):
                    if let modifier = stroke.key.modifierKey {
                        group.parts.append(.press(try beginModifier(modifier), nil))
                        recorded.formUnion(modifier.modifiers)
                    }
                    else if stroke.key == .capsLock {
                        try toggleCapsLock()
                    }
                    else {
                        let flags = (stroke.modifiers.isEmpty ? selection : stroke.modifiers)
                            .union(recorded)
                        let key = KeyStroke(stroke.key, modifiers: flags).applyingFunctionLayer
                        group.parts.append(.press(try beginPress(key), flags))
                    }
                case .text(let text):
                    try type(text, mixedMacroProcess: group.mixedMacroProcess)
                    group.parts.append(.text(text))
                }
            }
            return group
        }
        catch {
            try? endMacro(group)
            throw recordFailure(error)
        }
    }

    // MARK: - Macro Repeat
    func repeatMacro(_ group: KeyboardMacroPress) throws {
        guard !group.hasEnded, group.session == inputSession, !isScreenLocked else { return }
        for part in group.parts {
            switch part {
            case .press(let press, let flags):
                if let flags { try repeatPress(press, modifiers: flags) }
            case .text(let text):
                try type(text, mixedMacroProcess: group.mixedMacroProcess)
            }
        }
    }

    // MARK: - Macro Release
    /// Panel Editor deactivates in the same order as activation. Continue after a failed
    /// key up so a single posting failure can't strand all subsequent keys.
    func endMacro(_ group: KeyboardMacroPress) throws {
        group.hasEnded = true
        var failure: (any Error)?
        for case .press(let press, let flags) in group.parts {
            do { try endPress(press, modifiers: flags) }
            catch { failure = failure ?? error }
        }
        if let failure { throw recordFailure(failure) }
    }
}

// MARK: - AccessibilityService KeyboardTargetResolving
extension AccessibilityService: KeyboardTargetResolving {}
