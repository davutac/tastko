import AppKit
import Observation

// MARK: - KeyInputController
/// Pointer, VoiceOver and function-row buttons share the same activation and release path.
/// A press owns the key codes it started, even if a modifier changes the visible layout.
@Observable
@MainActor
final class KeyInputController {
    static let shared = KeyInputController(
        writing: .system,
        swipe: .shared,
        swipeContext: { TextPredictionService.shared.swipeContext() },
        insertSwipedWord: {
            TextPredictionService.shared.insertSwipedWord($0, alternatives: $1, context: $2)
        }
    )

    private let keyboard: KeyboardService
    private let languages: KeyboardLanguageService
    private let sounds: SoundService
    private let toggleFunctionToolbar: @MainActor () -> Void
    private let panelCommand: @MainActor (PanelCommand) -> Void
    private let timing: KeyRepeatTiming?
    private let pointerOptions: () -> KeyPointerOptions
    private let uptime: () -> TimeInterval
    private let writing: KeyboardWritingAssistance?
    private let swipe: SwipeTypingController?
    private let swipeContext: () -> PredictionContext?
    private let insertSwipedWord: (String, [String], PredictionContext) -> Bool

    private var stickySessions: [String: UUID] = [:]
    @ObservationIgnored private var holds: [String: Hold] = [:]
    @ObservationIgnored private var pointerOrigins:
        [String: (point: CGPoint, time: TimeInterval, clickCount: Int)] = [:]
    @ObservationIgnored private var deferredTaps: [String: DeferredTap] = [:]
    @ObservationIgnored private var lastLatch: (id: String, time: TimeInterval, session: UUID)?
    @ObservationIgnored private var modifierPresses: [String: ModifierPress] = [:]
    @ObservationIgnored private var swipedWordNeedsSpace = false

    // MARK: - Hold
    private struct Hold {
        enum Output {
            case key(KeyPress)
            case modifier(KeyPress)
            case macro(KeyboardMacroPress)
            case text(String)
        }

        let button: PanelEditorButton
        let trigger: KeyActionTrigger
        let latchedModifiers: Set<ModifierKey>
        let output: Output
        var repeatTask: Task<Void, Never>?
    }

    // MARK: - ModifierPress
    /// A one-shot modifier the pointer latched and still holds down.
    private struct ModifierPress {
        let modifier: ModifierKey
        let time: TimeInterval
        let session: UUID
    }

    // MARK: - DeferredTap
    private struct DeferredTap {
        let button: PanelEditorButton
        let trigger: KeyActionTrigger
        let action: KeyAction
        let latchedModifiers: Set<ModifierKey>
        let session: UUID
        let tracksSwipe: Bool
        let requiresInside: Bool
        let clickCount: Int?
        var holdTask: Task<Void, Never>?
    }

    // MARK: - Initialization
    init(
        keyboard: KeyboardService? = nil,
        languages: KeyboardLanguageService? = nil,
        sounds: SoundService? = nil,
        timing: KeyRepeatTiming? = nil,
        pointerOptions: @escaping () -> KeyPointerOptions = { .current },
        uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        writing: KeyboardWritingAssistance? = nil,
        swipe: SwipeTypingController? = nil,
        swipeContext: @escaping () -> PredictionContext? = { nil },
        insertSwipedWord: @escaping (String, [String], PredictionContext) -> Bool = { _, _, _ in
            false
        },
        panelCommand: (@MainActor (PanelCommand) -> Void)? = nil,
        toggleFunctionToolbar: (@MainActor () -> Void)? = nil
    ) {
        self.keyboard = keyboard ?? .shared
        self.languages = languages ?? .shared
        self.sounds = sounds ?? .shared
        self.timing = timing
        self.pointerOptions = pointerOptions
        self.uptime = uptime
        self.writing = writing
        self.swipe = swipe
        self.swipeContext = swipeContext
        self.insertSwipedWord = insertSwipedWord
        self.panelCommand = panelCommand ?? { FloatingWindowController.shared.perform($0) }
        self.toggleFunctionToolbar =
            toggleFunctionToolbar ?? { FloatingWindowController.shared.toggleFunctionToolbar() }
    }

    // MARK: - Cleanup
    isolated deinit {
        for tap in deferredTaps.values { tap.holdTask?.cancel() }
        for id in Array(holds.keys) { endHold(id) }
    }

    // MARK: - Resolution
    func resolve(
        _ button: PanelEditorButton,
        latchedModifiers: Set<ModifierKey>? = nil
    ) -> ResolvedKey {
        KeyResolver.resolve(
            button,
            in: KeyResolutionContext(
                language: KeyboardLanguageContext(language: languages.selectedLanguage),
                labels: languages.keyLabels,
                latchedModifiers: latchedModifiers ?? keyboard.latchedModifiers,
                heldModifiers: keyboard.heldModifiers,
                isCapsLockEnabled: keyboard.isCapsLockEnabled
            )
        )
    }

    // MARK: - Key Selection
    func isEngaged(_ button: PanelEditorButton) -> Bool {
        switch button.primaryAction {
        case .keyStroke(let stroke) where stroke.key == .capsLock:
            keyboard.isCapsLockEnabled
        case .modifier(let modifier):
            keyboard.effectiveModifiers.flags.contains(modifier.modifiers)
        default:
            isSticky(button)
        }
    }

    // MARK: - Modifier Lock
    func isLocked(_ button: PanelEditorButton) -> Bool {
        guard case .modifier(let modifier) = button.primaryAction else { return false }
        return keyboard.lockedModifiers.flags.contains(modifier.modifiers)
    }

    // MARK: - Modifier Selection
    /// Whether selecting the button again ends or locks its modifier. Physical keys don't count.
    func endsSelection(_ button: PanelEditorButton) -> Bool {
        guard button.pressBehavior == .oneShot, case .modifier(let modifier) = button.primaryAction
        else { return false }
        return keyboard.latchedModifiers.union(keyboard.lockedModifiers).flags
            .contains(modifier.modifiers)
    }

    // MARK: - Accessibility Lock Action
    func toggleLock(_ button: PanelEditorButton) {
        guard button.pressBehavior == .oneShot, case .modifier(let modifier) = button.primaryAction
        else { return }
        lastLatch = nil
        _ = try? keyboard.toggleLock(modifier)
    }

    // MARK: - Repeating Selection
    private func isSticky(_ button: PanelEditorButton) -> Bool {
        button.pressBehavior == .sticky && stickySessions[button.id] == keyboard.inputSession
    }

    // MARK: - Pointer Press
    func press(_ button: PanelEditorButton, with mouseButton: KeyActionTrigger) {
        let origin = pointerOrigins.removeValue(forKey: button.id)
        let options = pointerOptions()
        guard let trigger = mouseButton == .rightClick ? options.rightClick : .leftClick
        else { return }
        let action = resolve(button).action(for: trigger)
        guard !action.isNone else { return }
        let tracksSwipe: Bool
        if let swipe, let origin, button.pressBehavior != .sticky {
            tracksSwipe = swipe.begin(
                buttonID: button.id,
                action: action,
                at: origin.point,
                time: origin.time
            )
        }
        else {
            tracksSwipe = false
        }
        if tracksSwipe || options.enterOnRelease {
            deferredTaps[button.id]?.holdTask?.cancel()
            deferredTaps[button.id] = DeferredTap(
                button: button,
                trigger: trigger,
                action: action,
                latchedModifiers: keyboard.latchedModifiers,
                session: keyboard.inputSession,
                tracksSwipe: tracksSwipe,
                requiresInside: options.enterOnRelease,
                clickCount: origin?.clickCount
            )
            if tracksSwipe, !options.enterOnRelease, let timing = timing ?? .current {
                scheduleStationaryHold(button.id, delay: timing.delay)
            }
            return
        }
        sounds.play(.keyPress)
        start(button, trigger: trigger, action: action, hold: true, clickCount: origin?.clickCount)
    }

    // MARK: - Release
    func release(_ button: PanelEditorButton) {
        if let tap = removeDeferredTap(button.id) {
            if tap.tracksSwipe { swipe?.cancel() }
            type(tap)
            return
        }
        endModifierPress(button.id)
        if !isSticky(button) { endHold(button.id) }
    }

    // MARK: - Cancellation
    func cancel(_ button: PanelEditorButton) {
        pointerOrigins[button.id] = nil
        if removeDeferredTap(button.id)?.tracksSwipe == true { swipe?.cancel() }
        endModifierPress(button.id)
        endHold(button.id)
    }

    // MARK: - Pointer Positions
    func pointerDown(
        _ button: PanelEditorButton,
        at point: CGPoint,
        time: TimeInterval,
        clickCount: Int = 1
    ) {
        pointerOrigins[button.id] = (point, time, clickCount)
    }

    func pointerMoved(
        _ button: PanelEditorButton,
        to point: CGPoint,
        time: TimeInterval
    ) -> KeyPointerDisposition {
        // A held modifier must survive a drifting pointer until the button comes up.
        if modifierPresses[button.id] != nil { return .tracking }
        guard deferredTaps[button.id]?.tracksSwipe == true, let swipe else { return .standard }
        let swiping = swipe.move(buttonID: button.id, to: point, time: time)
        if swiping || !button.frame.contains(point) {
            deferredTaps[button.id]?.holdTask?.cancel()
        }
        return swiping ? .swiping : .tracking
    }

    // MARK: - Swipe Completion
    func pointerUp(
        _ button: PanelEditorButton,
        at point: CGPoint,
        time: TimeInterval,
        inside: Bool
    ) {
        guard let tap = removeDeferredTap(button.id) else {
            if inside {
                release(button)
            }
            else {
                cancel(button)
            }
            return
        }
        guard tap.session == keyboard.inputSession else {
            if tap.tracksSwipe { swipe?.cancel() }
            return
        }
        guard tap.tracksSwipe, let swipe, swipe.isSwiping(button.id) else {
            if tap.tracksSwipe { swipe?.cancel() }
            if inside || !tap.requiresInside { type(tap) }
            return
        }
        let context = swipeContext()
        let previous = context.flatMap { SwipeVocabulary.previousWord(before: $0.input.context) }
        switch swipe.finish(buttonID: button.id, at: point, time: time, previous: previous) {
        case .notSwiped, .tap:
            if inside || !tap.requiresInside { type(tap) }
        case .words(let words):
            lastLatch = nil
            sounds.play(.keyPress)
            typeSwipedWord(words.map { cased($0, for: tap) }, context: context)
            if tap.latchedModifiers.flags.contains(.shift) { keyboard.releaseLatchedModifiers() }
        case .nothing:
            break
        }
    }

    // MARK: - Stationary Letter Hold
    /// Let a drag take priority until the repeat delay elapses. A stationary
    /// press then becomes a regular held key and cannot also insert a swipe.
    private func scheduleStationaryHold(_ id: String, delay: Duration) {
        deferredTaps[id]?.holdTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self, let tap = deferredTaps[id],
                tap.session == keyboard.inputSession, swipe?.isTracking(id) == true,
                swipe?.isSwiping(id) == false
            else { return }
            deferredTaps[id] = nil
            swipe?.cancel()
            sounds.play(.keyPress)
            start(
                tap.button,
                trigger: tap.trigger,
                action: tap.action,
                hold: true,
                delayElapsed: true
            )
        }
    }

    // MARK: - Pending Press Cleanup
    private func removeDeferredTap(_ id: String) -> DeferredTap? {
        let tap = deferredTaps.removeValue(forKey: id)
        tap?.holdTask?.cancel()
        return tap
    }

    // MARK: - Deferred Taps
    private func type(_ tap: DeferredTap) {
        guard tap.session == keyboard.inputSession else { return }
        sounds.play(.keyPress)
        let action = tap.requiresInside ? resolve(tap.button).action(for: tap.trigger) : tap.action
        start(
            tap.button,
            trigger: tap.trigger,
            action: action,
            hold: false,
            clickCount: tap.clickCount
        )
    }

    /// Inserts a swiped word, spaced by the field's text when it can be read; else after a
    /// space when the last thing typed was a swiped word.
    private func typeSwipedWord(_ words: [String], context: PredictionContext?) {
        guard let word = words.first else { return }
        if let context, insertSwipedWord(word, Array(words.dropFirst()), context) {
            swipedWordNeedsSpace = false
            return
        }
        let text = (swipedWordNeedsSpace ? " " : "") + word
        swipedWordNeedsSpace = (try? keyboard.type(text)) != nil
    }

    /// A swiped word in the case the press asked for. Posted text ignores Caps Lock, so it is
    /// applied here: Caps Lock types the word in capitals, or in lowercase with a right-click;
    /// Shift or a right-click gives it a capital.
    private func cased(_ word: String, for tap: DeferredTap) -> String {
        if keyboard.isCapsLockEnabled {
            return tap.trigger == .rightClick ? word.lowercased() : word.uppercased()
        }
        let shifted =
            tap.trigger == .rightClick
            || tap.latchedModifiers.union(keyboard.heldModifiers)
                .contains { $0.modifiers.contains(.shift) }
        return shifted ? word.prefix(1).uppercased() + word.dropFirst() : word
    }

    // MARK: - Accessibility
    func activate(_ button: PanelEditorButton, with trigger: KeyActionTrigger) {
        start(button, trigger: trigger, action: resolve(button).action(for: trigger), hold: false)
    }

    // MARK: - Dwell Selection
    func dwell(_ button: PanelEditorButton) {
        guard !keyboard.isScreenLocked else { return }
        sounds.play(.keyPress)
        activate(button, with: .leftClick)
    }

    // MARK: - Activation
    private func start(
        _ button: PanelEditorButton,
        trigger: KeyActionTrigger,
        action: KeyAction,
        hold: Bool,
        clickCount: Int? = nil,
        delayElapsed: Bool = false
    ) {
        swipedWordNeedsSpace = false
        if isSticky(button) {
            endHold(button.id)
            return
        }
        endHold(button.id)
        guard holds[button.id] == nil else { return }
        let behavior = button.pressBehavior
        if case .modifier(let modifier) = action, behavior == .oneShot {
            select(modifier, on: button.id, clickCount: clickCount, hold: hold)
            return
        }
        lastLatch = nil
        let sticky = behavior == .sticky && !keyboard.isScreenLocked
        let keepDown = hold || sticky
        let latched = keyboard.latchedModifiers
        let output: Hold.Output
        do {
            switch action {
            case .none:
                return
            case .modifier(let modifier):
                guard behavior == .momentary, keepDown else {
                    try keyboard.tapModifier(modifier)
                    return
                }
                output = .modifier(try keyboard.beginModifier(modifier))
            case .keyStroke(var stroke):
                if let writing, behavior == .pressAndRelease, trigger == .leftClick,
                    case .keyStroke(let original) = button.primaryAction,
                    original.modifiers.isEmpty, KeyboardLayoutTranslator.isPrintable(stroke.key)
                {
                    stroke = try writing.prepare(
                        stroke,
                        keyboard: keyboard,
                        labels: languages.keyLabels,
                        language: languages.selectedLanguage?.languageCodes.first
                            ?? Locale.current.identifier
                    )
                }
                guard keepDown, stroke.key != .capsLock else {
                    try keyboard.tap(stroke)
                    return
                }
                output = .key(try keyboard.beginPress(stroke))
            case .macro(let steps):
                let group = try keyboard.beginMacro(steps)
                output = .macro(group)
            case .text(let text):
                try keyboard.type(text)
                guard keepDown else { return }
                output = .text(text)
            case .system(let control):
                output = .key(try keyboard.beginSystemControl(control))
            case .cycleKeyboardLanguage:
                languages.selectNextLanguage()
                return
            case .toggleFunctionToolbar:
                if !keyboard.isScreenLocked { toggleFunctionToolbar() }
                return
            case .panel(let command):
                if !keyboard.isScreenLocked { panelCommand(command) }
                return
            }
        }
        catch {
            // KeyboardService records the delivery failure for the status view.
            return
        }

        holds[button.id] = Hold(
            button: button,
            trigger: trigger,
            latchedModifiers: latched,
            output: output
        )
        guard keepDown else {
            endHold(button.id)
            return
        }
        if sticky { stickySessions[button.id] = keyboard.inputSession }
        if action.isRepeatable {
            holds[button.id]?.repeatTask = repeatTask(for: button.id, delayElapsed: delayElapsed)
        }
    }

    // MARK: - One-Shot and Locked Modifiers
    private func select(_ modifier: ModifierKey, on id: String, clickCount: Int?, hold: Bool) {
        modifierPresses[id] = nil
        let now = uptime()
        // AppKit counts clicks at the event source, including the user's timing
        // and movement thresholds. VoiceOver activations have no mouse event.
        let promote =
            lastLatch.map { previous in
                guard previous.id == id, previous.session == keyboard.inputSession else {
                    return false
                }
                if let clickCount { return clickCount == 2 }
                return (0...NSEvent.doubleClickInterval).contains(now - previous.time)
            } ?? false
        lastLatch = nil
        guard (try? keyboard.toggleLatch(modifier, lockIfLatched: promote)) != nil,
            keyboard.latchedModifiers.contains(modifier)
        else { return }
        lastLatch = (id, now, keyboard.inputSession)
        if hold {
            modifierPresses[id] = ModifierPress(
                modifier: modifier,
                time: now,
                session: keyboard.inputSession
            )
        }
    }

    // MARK: - Held One-Shot Modifiers
    /// A press at least this long holds the modifier like a hardware key instead of
    /// latching it. Slow clicks must keep latching, so it never undercuts the key
    /// repeat delay, which people who need longer presses raise.
    private var modifierHoldThreshold: TimeInterval {
        max(0.75, (timing ?? .current).map { $0.delay / .seconds(1) } ?? 0)
    }

    /// Releases a modifier held past the threshold. Other apps' hold-to-talk keys need the
    /// key up here, since they treat the second click that ends a latch as other input.
    private func endModifierPress(_ id: String) {
        guard let press = modifierPresses.removeValue(forKey: id),
            press.session == keyboard.inputSession,
            uptime() - press.time >= modifierHoldThreshold,
            keyboard.latchedModifiers.contains(press.modifier)
        else { return }
        lastLatch = nil
        // KeyboardService records a delivery failure for the status view.
        _ = try? keyboard.toggleLatch(press.modifier)
    }

    // MARK: - Held Key Flags
    /// Re-evaluate the live flags without changing the virtual key that went down.
    private func currentModifiers(of hold: Hold) -> KeyModifiers? {
        let key = resolve(hold.button, latchedModifiers: hold.latchedModifiers)
        guard case .keyStroke(let stroke) = key.action(for: hold.trigger) else { return nil }
        return stroke.modifiers
    }

    // MARK: - Held Key Release
    private func endHold(_ id: String) {
        guard let hold = holds[id] else { return }
        hold.repeatTask?.cancel()
        do {
            switch hold.output {
            case .key(let press):
                try keyboard.endPress(press, modifiers: currentModifiers(of: hold))
            case .modifier(let press):
                try keyboard.endPress(press)
            case .macro(let group):
                try keyboard.endMacro(group)
            case .text:
                break
            }
        }
        catch {
            // The service remembers which releases succeeded. Retry the rest on cleanup.
            return
        }
        holds[id] = nil
        if stickySessions[id] != nil { stickySessions[id] = nil }
    }

    // MARK: - Key Repeat
    private func repeatTask(for id: String, delayElapsed: Bool) -> Task<Void, Never>? {
        guard let timing = timing ?? .current else { return nil }
        let session = keyboard.inputSession
        return Task { [weak self] in
            try? await Task.sleep(for: delayElapsed ? timing.interval : timing.delay)
            while !Task.isCancelled, self?.repeatStep(id, session: session) == true {
                try? await Task.sleep(for: timing.interval)
            }
        }
    }

    // MARK: - Repeat Delivery
    private func repeatStep(_ id: String, session: UUID) -> Bool {
        guard session == keyboard.inputSession, let hold = holds[id] else { return false }
        do {
            switch hold.output {
            case .key(let press):
                try keyboard.repeatPress(press, modifiers: currentModifiers(of: hold))
            case .macro(let group):
                try keyboard.repeatMacro(group)
            case .text(let text):
                try keyboard.type(text)
            case .modifier:
                return false
            }
            sounds.play(.keyPress)
            return true
        }
        catch {
            endHold(id)
            return false
        }
    }
}
