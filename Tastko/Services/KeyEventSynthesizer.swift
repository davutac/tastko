import Observation

// MARK: - KeyEventSynthesizer
/// Turns keystrokes and modifier changes into paired key events.
///
/// Strokes are delivered with exactly the flags they carry. The synthesizer presses
/// the modifier keys those flags need, like a hardware keyboard would, and always
/// releases what it pressed. It holds no policy: permission, lock-screen, and
/// receipt handling belong to `KeyboardService`.
@Observable
@MainActor
final class KeyEventSynthesizer {
    @ObservationIgnored private(set) var modifiers = ModifierLedger() {
        didSet { syncObservableModifiers() }
    }
    /// Observed separately from `modifiers.pressed` and guarded for equality so normal
    /// keystrokes never invalidate the keyboard view hierarchy.
    private(set) var latchedModifiers: Set<ModifierKey> = []
    private(set) var lockedModifiers: Set<ModifierKey> = []
    private(set) var heldModifiers: Set<ModifierKey> = []

    @ObservationIgnored private var presses: [KeyPress: HeldPress] = [:]
    @ObservationIgnored private var pressOrder: [KeyPress] = []
    @ObservationIgnored private let poster: any KeyboardEventPosting
    @ObservationIgnored private let physicalFlags: () -> KeyModifiers

    // MARK: - Observable State
    private func syncObservableModifiers() {
        let latched = Set(modifiers.latched)
        let locked = Set(modifiers.locked)
        let held = Set(modifiers.pressed).subtracting(latched)
        if latchedModifiers != latched { latchedModifiers = latched }
        if lockedModifiers != locked { lockedModifiers = locked }
        if heldModifiers != held { heldModifiers = held }
    }

    // MARK: - HeldPress
    private nonisolated struct HeldPress {
        let stroke: KeyStroke
        /// Modifier keys pressed for this key, released after its key up.
        let modifiers: [ModifierKey]
        let initialHeldFlags: KeyModifiers
        var isKeyDown = true
    }

    var hasPresses: Bool { !presses.isEmpty }

    /// Locks and explicit momentary keys apply outside Tastko. A shortcut's temporary
    /// modifiers belong only to the shortcut.
    var externalHeldFlags: KeyModifiers {
        presses.values.reduce(modifiers.locked.flags) { flags, held in
            guard held.stroke.key.modifierKey != nil else { return flags }
            return flags.union(held.modifiers.flags)
        }
    }

    // MARK: - Ownership
    func isHolding(_ press: KeyPress) -> Bool { presses[press] != nil }

    // MARK: - Shared Modifier Ownership
    private func isInUse(_ modifier: ModifierKey, excluding press: KeyPress? = nil) -> Bool {
        presses.contains { id, held in id != press && held.modifiers.contains(modifier) }
    }

    // MARK: - Initialization
    init(poster: any KeyboardEventPosting, physicalFlags: @escaping () -> KeyModifiers) {
        self.poster = poster
        self.physicalFlags = physicalFlags
    }

    // MARK: - Keystrokes
    func tap(_ stroke: KeyStroke) throws {
        let owned = try pressModifiers(for: stroke)
        var isKeyDown = false
        do {
            try poster.postKey(stroke.key, modifiers: stroke.modifiers, keyDown: true)
            isKeyDown = true
            try poster.postKey(stroke.key, modifiers: stroke.modifiers, keyDown: false)
            isKeyDown = false
            try release(owned)
        }
        catch {
            if isKeyDown {
                try? poster.postKey(stroke.key, modifiers: stroke.modifiers, keyDown: false)
            }
            releaseBestEffort(owned)
            throw error
        }
    }

    // MARK: - Held Keys
    /// A Panel Editor modifier with “Do not lock” is down only while the pointer is down.
    func beginModifier(_ modifier: ModifierKey) throws -> KeyPress {
        let press = KeyPress()
        var owned: [ModifierKey] = []
        if modifiers.selectedKey(for: modifier) == nil {
            try self.press(modifier)
            // Both sides share a flag. Subsequent momentary presses must keep
            // the side that actually went down until the last owner releases it.
            if let active = modifiers.pressed.first(where: { $0.modifiers == modifier.modifiers }) {
                owned = [active]
            }
        }
        presses[press] = HeldPress(
            stroke: KeyStroke(modifier.key),
            modifiers: owned,
            initialHeldFlags: [],
            isKeyDown: false
        )
        pressOrder.append(press)
        return press
    }

    func beginPress(_ stroke: KeyStroke) throws -> KeyPress {
        let owned = try pressModifiers(for: stroke)
        do {
            try poster.postKey(stroke.key, modifiers: stroke.modifiers, keyDown: true)
        }
        catch {
            releaseBestEffort(owned)
            throw error
        }
        let press = KeyPress()
        presses[press] = HeldPress(
            stroke: stroke,
            modifiers: owned,
            initialHeldFlags: modifiers.heldFlags(physical: physicalFlags())
        )
        pressOrder.append(press)
        return press
    }

    /// Posts an autorepeat event and returns the repeated stroke, or `nil` for a
    /// press that already ended.
    func repeatPress(_ press: KeyPress, modifiers flags: KeyModifiers?) throws -> KeyStroke? {
        guard let held = presses[press], held.isKeyDown else { return nil }
        let stroke = KeyStroke(held.stroke.key, modifiers: currentFlags(for: held, flags))
        try poster.postKeyRepeat(stroke.key, modifiers: stroke.modifiers)
        return stroke
    }

    /// Releases the key, then its modifiers. A failed release keeps the press so a
    /// later call can retry it without repeating the parts that succeeded.
    func endPress(_ press: KeyPress, modifiers flags: KeyModifiers?) throws {
        guard let held = presses[press] else { return }
        if held.isKeyDown {
            try poster.postKey(
                held.stroke.key,
                modifiers: currentFlags(for: held, flags),
                keyDown: false
            )
            presses[press]?.isKeyDown = false
        }
        try release(held.modifiers, excluding: press)
        presses[press] = nil
        pressOrder.removeAll { $0 == press }
    }

    func endAllPresses() throws {
        try forEachCollectingFirstError(pressOrder) { try endPress($0, modifiers: nil) }
    }

    // MARK: - Held-Key Flags
    /// Follows physical modifier changes during a hold unless the caller re-resolved them.
    private func currentFlags(for held: HeldPress, _ resolved: KeyModifiers?) -> KeyModifiers {
        if let resolved { return resolved }
        let suppressed = held.initialHeldFlags.subtracting(held.stroke.modifiers)
        return held.stroke.modifiers.subtracting(held.initialHeldFlags)
            .union(modifiers.heldFlags(physical: physicalFlags()).subtracting(suppressed))
    }

    // MARK: - Modifier Selection
    /// A second activation of the same key within the double-click interval locks it.
    /// Promoting a latch does not synthesize a second key down.
    func toggleLatch(_ modifier: ModifierKey, lockIfLatched: Bool) throws {
        if let selected = modifiers.selectedKey(for: modifier) {
            if lockIfLatched, modifiers.latched.contains(selected) {
                modifiers.lock(selected)
            }
            else {
                try release(selected)
            }
        }
        else if !modifiers.isEngaged(modifier, physical: physicalFlags()) {
            try press(modifier)
            modifiers.latch(modifier)
        }
    }

    // MARK: - Explicit Lock
    func toggleLock(_ modifier: ModifierKey) throws {
        if let selected = modifiers.selectedKey(for: modifier) {
            try toggleLatch(selected, lockIfLatched: true)
        }
        else if !modifiers.isEngaged(modifier, physical: physicalFlags()) {
            try press(modifier)
            modifiers.lock(modifier)
        }
    }

    /// Presses and releases a modifier key. A modifier Tastko already holds stays down.
    func tapModifier(_ modifier: ModifierKey) throws {
        let wasPressed = modifiers.pressed.contains(modifier)
        try press(modifier)
        if !wasPressed { try release(modifier) }
    }

    // MARK: - Cleanup
    /// Text and system actions consume latches. A session boundary also releases locks.
    func releaseModifiers(includingLocks: Bool = false) throws {
        defer {
            if !modifiers.latched.isEmpty { _ = modifiers.takeLatched() }
        }
        guard !modifiers.pressed.isEmpty else { return }
        let releaseOrder = modifiers.pressed.reversed().filter {
            !modifiers.locked.contains($0) && !isInUse($0)
        }
        let locks = includingLocks ? Array(modifiers.locked.reversed()) : []
        try forEachCollectingFirstError(releaseOrder + locks, release)
    }

    // MARK: - Caps Lock
    /// Reports a Caps Lock toggle that the system state already applied.
    func postCapsLock(isEnabled: Bool) throws {
        let flags = modifiers.flags(physical: physicalFlags())
            .subtracting(.capsLock).union(isEnabled ? .capsLock : [])
        try poster.postKey(.capsLock, modifiers: flags, keyDown: true)
        try poster.postKey(.capsLock, modifiers: flags, keyDown: false)
    }

    // MARK: - Chord Modifiers
    /// Presses the modifier keys a stroke needs and returns the ones to release after it.
    ///
    /// Latched modifiers whose flags the stroke carries transfer to it; the rest are
    /// released. Command, Control, and Option flags without a held key get a real
    /// key press, because hotkey handlers ignore a key event that only carries flags.
    private func pressModifiers(for stroke: KeyStroke) throws -> [ModifierKey] {
        // A held macro can have several keys sharing one modifier. Each owner
        // keeps it down until the last matching key up, independent of up order.
        var claimed: [ModifierKey] = []
        for modifier in modifiers.pressed where !modifiers.locked.contains(modifier) {
            if stroke.modifiers.isSuperset(of: modifier.modifiers) {
                claimed.append(modifier)
            }
        }
        for modifier in modifiers.pressed.reversed()
        where !claimed.contains(modifier) && !modifiers.locked.contains(modifier)
            && !isInUse(modifier)
        {
            try release(modifier)
        }
        if !modifiers.latched.isEmpty { _ = modifiers.takeLatched() }
        let chord = chordModifiers(for: stroke, claimed: claimed)
        guard !claimed.isEmpty || !chord.isEmpty else { return [] }
        let owned = claimed + chord
        do {
            for modifier in owned { try press(modifier) }
        }
        catch {
            releaseBestEffort(owned)
            throw error
        }
        return owned
    }

    private func chordModifiers(for stroke: KeyStroke, claimed: [ModifierKey]) -> [ModifierKey] {
        guard !stroke.modifiers.isDisjoint(with: [.command, .control, .option]) else { return [] }
        let covered = modifiers.flags(physical: physicalFlags()).union(claimed.flags)
        let order: [ModifierKey] = [.leftControl, .leftOption, .leftShift, .leftCommand]
        return order.filter {
            stroke.modifiers.isSuperset(of: $0.modifiers) && covered.isDisjoint(with: $0.modifiers)
        }
    }

    // MARK: - Modifier Transitions
    private func press(_ modifier: ModifierKey) throws {
        guard !modifiers.isEngaged(modifier, physical: physicalFlags()) else { return }
        try post(modifier.key, keyDown: true, committing: modifiers.pressing(modifier))
    }

    private func release(_ modifier: ModifierKey) throws {
        guard modifiers.pressed.contains(modifier) else { return }
        try post(modifier.key, keyDown: false, committing: modifiers.releasing(modifier))
    }

    // MARK: - Chord Release
    private func release(_ owned: [ModifierKey], excluding press: KeyPress? = nil) throws {
        for modifier in owned.reversed() where !isInUse(modifier, excluding: press) {
            try release(modifier)
        }
    }

    private func releaseBestEffort(_ owned: [ModifierKey]) {
        for modifier in owned.reversed() where !isInUse(modifier) { try? release(modifier) }
    }

    /// Posts a modifier event with the next state's flags, then commits that state.
    private func post(_ key: Key, keyDown: Bool, committing next: ModifierLedger) throws {
        try poster.postKey(key, modifiers: next.flags(physical: physicalFlags()), keyDown: keyDown)
        modifiers = next
    }
}

// MARK: - Error Collection
/// Runs every step, then rethrows the first failure.
@MainActor
private func forEachCollectingFirstError<S: Sequence>(
    _ elements: S,
    _ body: (S.Element) throws -> Void
) throws {
    var firstError: (any Error)?
    for element in elements {
        do { try body(element) }
        catch { firstError = firstError ?? error }
    }
    if let firstError { throw firstError }
}
