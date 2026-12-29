import CoreGraphics
import Defaults
import Foundation
import Testing

@testable import Tastko

// MARK: - KeyInputControllerTests
@Suite(.serialized)
@MainActor
struct KeyInputControllerTests {
    private let poster = FakeKeyboardEventPoster()
    private let soundPlayer = FakeSystemSoundPlayer(soundID: 7)
    private let keyboard: KeyboardService

    init() {
        keyboard = KeyboardService(
            targetResolver: FakeKeyboardTargetResolver(target: keyboardServiceTarget()),
            eventPoster: poster
        )
    }

    // MARK: - Built-in Layouts
    @Test(arguments: BuiltInKeyboards.profile.panels)
    func builtInLayoutsDeliverShiftedAndPlainKeys(_ panel: PanelEditorPanel) throws {
        let controller = makeController()
        let shift = try #require(
            panel.buttons.first { $0.primaryAction == .modifier(.leftShift) }
        )
        let letter = try #require(
            panel.buttons.first { $0.primaryAction == .keyStroke(KeyStroke(.a)) }
        )
        for key in [shift, letter, letter] {
            controller.press(key, with: .leftClick)
            controller.release(key)
        }
        #expect(
            poster.events == [
                .key(.leftShift, [.shift], true),
                .key(.a, [.shift], true), .key(.a, [.shift], false),
                .key(.leftShift, [], false),
                .key(.a, [], true), .key(.a, [], false),
            ]
        )
    }

    // MARK: - Modifier Selection
    @Test func onlyASelectedOneShotModifierEndsOnTheNextClick() throws {
        let controller = makeController()
        let right = button(.modifier(.rightCommand), behavior: .oneShot)
        let left = button(.modifier(.leftCommand), behavior: .oneShot)
        let shift = button(.modifier(.leftShift), behavior: .oneShot)
        #expect(!controller.endsSelection(right))
        try keyboard.toggleLatch(.rightCommand)
        #expect(controller.endsSelection(right))
        #expect(controller.endsSelection(left))
        #expect(!controller.endsSelection(shift))
        #expect(!controller.endsSelection(button(.keyStroke(KeyStroke(.a)))))
        try keyboard.toggleLatch(.rightCommand, lockIfLatched: true)
        #expect(controller.endsSelection(right))
        try keyboard.toggleLatch(.rightCommand)
        #expect(!controller.endsSelection(right))
    }

    // MARK: - Taps
    @Test func oneShotModifierLatchesAndTheNextKeyConsumesIt() {
        let controller = makeController()
        controller.press(button(.modifier(.leftShift), behavior: .oneShot), with: .leftClick)
        #expect(keyboard.latchedModifiers == [.leftShift])

        let escape = button(.keyStroke(KeyStroke(.escape)))
        controller.press(escape, with: .leftClick)
        controller.release(escape)

        #expect(
            poster.events == [
                .key(.leftShift, [.shift], true),
                .key(.escape, [.shift], true), .key(.escape, [.shift], false),
                .key(.leftShift, [], false),
            ]
        )
        #expect(keyboard.latchedModifiers.isEmpty)
        #expect(soundPlayer.playedSoundIDs.count == 2)
    }

    @Test func pressAndReleaseModifierTapsWithoutLatching() {
        let controller = makeController()
        controller.press(button(.modifier(.leftOption)), with: .leftClick)
        #expect(
            poster.events == [.key(.leftOption, [.option], true), .key(.leftOption, [], false)]
        )
        #expect(keyboard.latchedModifiers.isEmpty)
    }

    // MARK: - Fn Selection
    @Test func functionModifierLatchesForOneKey() {
        let controller = makeController()
        let fn = button(.modifier(.function), behavior: .oneShot)
        controller.press(fn, with: .leftClick)
        #expect(keyboard.latchedModifiers == [.function])
        #expect(controller.isEngaged(fn))
        controller.release(fn)
        controller.activate(button(.keyStroke(KeyStroke(.f3))), with: .leftClick)
        #expect(keyboard.effectiveModifiers.isEmpty)
        #expect(poster.events.last == .key(.function, [], false))
    }

    @Test func accessibilityActivationTapsWithoutHoldingOrSound() {
        let controller = makeController()
        controller.activate(button(.keyStroke(KeyStroke(.delete))), with: .leftClick)
        #expect(poster.events == [.key(.delete, [], true), .key(.delete, [], false)])
        #expect(soundPlayer.playedSoundIDs.isEmpty)
    }

    @Test func functionToolbarToggleRunsTheWindowAction() {
        var toggles = 0
        let controller = makeController(toggleFunctionToolbar: { toggles += 1 })
        controller.press(button(.toggleFunctionToolbar), with: .leftClick)
        #expect(toggles == 1)
        #expect(poster.events.isEmpty)
    }

    // MARK: - Holds
    @Test func heldKeyStaysDownUntilReleaseAndReleasesItsLatch() {
        let controller = makeController()
        controller.press(button(.modifier(.leftCommand), behavior: .oneShot), with: .leftClick)
        let delete = button(.keyStroke(KeyStroke(.delete)))
        controller.press(delete, with: .leftClick)
        #expect(poster.events.last == .key(.delete, [.command], true))

        controller.release(delete)
        #expect(
            Array(poster.events.suffix(2)) == [
                .key(.delete, [.command], false), .key(.leftCommand, [], false),
            ]
        )
        controller.release(delete)
        #expect(poster.events.count == 4)
    }

    @Test func heldKeyRepeatsWithSoundAfterTheDelay() async throws {
        let controller = makeController(timing: KeyRepeatTiming(delay: .zero, interval: .zero))
        let delete = button(.keyStroke(KeyStroke(.delete)))
        controller.press(delete, with: .leftClick)
        try await waitUntil { poster.events.count >= 3 }
        controller.release(delete)

        let repeats = poster.events.filter { $0 == .keyRepeat(.delete, []) }
        #expect(repeats.count >= 2)
        #expect(poster.events.first == .key(.delete, [], true))
        #expect(poster.events.last == .key(.delete, [], false))
        #expect(soundPlayer.playedSoundIDs.count >= repeats.count + 1)
    }

    @Test func cancellingInputStopsRepeatingAndReleasesTheKey() async throws {
        let controller = makeController(timing: KeyRepeatTiming(delay: .zero, interval: .zero))
        let delete = button(.keyStroke(KeyStroke(.delete)))
        controller.press(delete, with: .leftClick)
        try await waitUntil { poster.events.count >= 2 }
        keyboard.cancelPresses()
        #expect(poster.events.last == .key(.delete, [], false))
        let count = poster.events.count
        try await Task.sleep(for: .milliseconds(20))
        #expect(poster.events.count == count)
        controller.release(delete)
        #expect(poster.events.count == count)
    }

    @Test func heldTextKeyTypesImmediatelyAndRepeatsUntilRelease() async throws {
        let controller = makeController(timing: KeyRepeatTiming(delay: .zero, interval: .zero))
        let text = button(.text("é"))
        controller.press(text, with: .leftClick)
        #expect(poster.events == [.text("é", 1234, .textElement)])
        try await waitUntil { poster.events.count >= 3 }
        controller.release(text)
        let count = poster.events.count
        try await Task.sleep(for: .milliseconds(20))
        #expect(poster.events.count == count)
    }

    // MARK: - Function Toolbar
    @Test func functionToolbarKeyCarriesLatchedModifiers() {
        let controller = makeController()
        controller.press(button(.modifier(.leftCommand), behavior: .oneShot), with: .leftClick)
        let slot = FunctionToolbarItem(id: 3, title: "F3", symbol: nil, action: .key(.f3)).button
        controller.press(slot, with: .leftClick)
        #expect(poster.events.last == .key(.f3, [.command], true))
        controller.release(slot)
        #expect(
            poster.events == [
                .key(.leftCommand, [.command], true),
                .key(.f3, [.command], true), .key(.f3, [.command], false),
                .key(.leftCommand, [], false),
            ]
        )
    }

    // MARK: - Modifier Selection
    @Test(arguments: ModifierKey.allCases)
    func doubleClickLocksWithoutAnotherKeyDown(_ modifier: ModifierKey) throws {
        var time: TimeInterval = 10
        let controller = makeController(uptime: { time })
        let key = button(.modifier(modifier), behavior: .oneShot)
        controller.press(key, with: .leftClick)
        controller.release(key)
        #expect(controller.isEngaged(key))
        #expect(!controller.isLocked(key))
        time += 0.01
        controller.press(key, with: .leftClick)
        controller.release(key)
        #expect(keyboard.latchedModifiers.isEmpty)
        #expect(keyboard.lockedModifiers == [modifier])
        #expect(controller.isLocked(key))
        #expect(poster.events == [.key(modifier.key, modifier.modifiers, true)])
        let escape = button(.keyStroke(KeyStroke(.escape)))
        for _ in 0..<2 { controller.activate(escape, with: .leftClick) }
        #expect(
            poster.events.suffix(4).allSatisfy {
                $0 == .key(.escape, modifier.modifiers, true)
                    || $0 == .key(.escape, modifier.modifiers, false)
            }
        )
        #expect(controller.isLocked(key))
        controller.activate(key, with: .leftClick)
        #expect(poster.events.last == .key(modifier.key, [], false))
        #expect(!controller.isEngaged(key))
        #expect(!controller.isLocked(key))
    }

    // MARK: - AppKit Multi-Click Gestures
    @Test(arguments: [false, true])
    func appKitClickCountSurvivesDelayedDeliveryAndMouseUpEntry(_ enterOnRelease: Bool) {
        var now: TimeInterval = 10
        let controller = makeController(
            options: .init(enterOnRelease: enterOnRelease, rightClick: .leftClick),
            uptime: { now }
        )
        let shift = button(.modifier(.leftShift), behavior: .oneShot)

        // MARK: - Pointer Activation
        func click(_ count: Int) {
            controller.pointerDown(shift, at: .zero, time: now, clickCount: count)
            controller.press(shift, with: .leftClick)
            controller.release(shift)
        }

        click(1)
        now += 10
        click(2)
        #expect(controller.isLocked(shift))
        click(3)
        #expect(!controller.isEngaged(shift))
        click(1)
        now += 0.01
        click(1)
        #expect(!controller.isEngaged(shift))
    }

    // MARK: - Separate Clicks
    @Test func slowSelectionAndOppositeSideReleaseTheOriginalModifier() {
        var time: TimeInterval = 10
        let controller = makeController(uptime: { time })
        let left = button(.modifier(.leftShift), behavior: .oneShot)
        let right = button(.modifier(.rightShift), behavior: .oneShot)
        controller.activate(left, with: .leftClick)
        #expect(controller.isEngaged(right))
        time += 5
        controller.activate(left, with: .leftClick)
        #expect(!controller.isEngaged(right))
        controller.toggleLock(right)
        #expect(controller.isLocked(left))
        controller.activate(left, with: .leftClick)
        #expect(keyboard.effectiveModifiers.isEmpty)
        #expect(
            poster.events == [
                .key(.leftShift, .shift, true), .key(.leftShift, [], false),
                .key(.rightShift, .shift, true), .key(.rightShift, [], false),
            ]
        )
    }

    // MARK: - Held One-Shot Modifiers
    @Test(arguments: [false, true])
    func holdingAOneShotModifierReleasesItWithTheMouseButton(_ driftsOffKey: Bool) {
        var now: TimeInterval = 10
        let controller = makeController(
            timing: KeyRepeatTiming(delay: .milliseconds(250), interval: .seconds(60)),
            uptime: { now }
        )
        let command = button(.modifier(.rightCommand), behavior: .oneShot)
        controller.pointerDown(command, at: .zero, time: now)
        controller.press(command, with: .leftClick)
        now += 2
        #expect(controller.isEngaged(command))
        if driftsOffKey {
            let outside = CGPoint(x: 400, y: 400)
            #expect(controller.pointerMoved(command, to: outside, time: now) == .tracking)
            #expect(controller.isEngaged(command))
            controller.pointerUp(command, at: outside, time: now, inside: false)
        }
        else {
            controller.release(command)
        }
        #expect(keyboard.effectiveModifiers.isEmpty)
        #expect(
            poster.events == [
                .key(.rightCommand, .command, true), .key(.rightCommand, [], false),
            ]
        )

        // The next click starts over instead of counting as a double-click.
        controller.press(command, with: .leftClick)
        controller.release(command)
        #expect(keyboard.latchedModifiers == [.rightCommand])
    }

    @Test(arguments: [(0.25, 0.7), (2.0, 1.9)])
    func slowClicksStillLatchBelowTheHoldThreshold(repeatDelay: Double, press: Double) {
        var now: TimeInterval = 10
        let controller = makeController(
            timing: KeyRepeatTiming(delay: .seconds(repeatDelay), interval: .seconds(60)),
            uptime: { now }
        )
        let command = button(.modifier(.leftCommand), behavior: .oneShot)
        controller.press(command, with: .leftClick)
        now += press
        controller.release(command)
        #expect(keyboard.latchedModifiers == [.leftCommand])
        #expect(poster.events == [.key(.leftCommand, .command, true)])
    }

    @Test func holdingTheSecondClickKeepsTheLock() {
        var now: TimeInterval = 10
        let controller = makeController(
            timing: KeyRepeatTiming(delay: .milliseconds(250), interval: .seconds(60)),
            uptime: { now }
        )
        let command = button(.modifier(.leftCommand), behavior: .oneShot)
        controller.press(command, with: .leftClick)
        controller.release(command)
        now += 0.01
        controller.press(command, with: .leftClick)
        now += 5
        controller.release(command)
        #expect(controller.isLocked(command))
        #expect(poster.events == [.key(.leftCommand, .command, true)])
    }

    @Test func aHeldModifierIsNotReleasedTwiceAfterAKeyConsumedIt() {
        var now: TimeInterval = 10
        let controller = makeController(
            timing: KeyRepeatTiming(delay: .milliseconds(250), interval: .seconds(60)),
            uptime: { now }
        )
        let command = button(.modifier(.leftCommand), behavior: .oneShot)
        controller.press(command, with: .leftClick)
        controller.activate(button(.keyStroke(KeyStroke(.a))), with: .leftClick)
        now += 5
        controller.release(command)
        #expect(keyboard.effectiveModifiers.isEmpty)
        #expect(
            poster.events == [
                .key(.leftCommand, .command, true),
                .key(.a, .command, true), .key(.a, .command, false),
                .key(.leftCommand, [], false),
            ]
        )
    }

    // MARK: - Do Not Lock
    @Test func momentaryModifiersOnlyApplyWhilePressed() {
        let controller = makeController()
        let shift = button(.modifier(.rightShift), behavior: .momentary)
        let a = button(.keyStroke(KeyStroke(.a)))
        controller.press(shift, with: .leftClick)
        #expect(controller.isEngaged(shift))
        #expect(keyboard.latchedModifiers.isEmpty)
        controller.activate(a, with: .leftClick)
        #expect(controller.isEngaged(shift))
        controller.release(shift)
        #expect(!controller.isEngaged(shift))
        #expect(
            poster.events == [
                .key(.rightShift, .shift, true), .key(.a, .shift, true),
                .key(.a, .shift, false), .key(.rightShift, [], false),
            ]
        )
    }

    // MARK: - Recorded Shortcuts
    @Test func explicitShortcutIgnoresUnrelatedLatchAndKeepsItsLabel() throws {
        let controller = makeController()
        let undo = button(.keyStroke(KeyStroke(.z, modifiers: .command)))
        try keyboard.toggleLatch(.leftShift)
        #expect(controller.resolve(undo).title == undo.title)
        controller.press(undo, with: .leftClick)
        controller.release(undo)
        #expect(
            poster.events == [
                .key(.leftShift, .shift, true), .key(.leftShift, [], false),
                .key(.leftCommand, .command, true), .key(.z, .command, true),
                .key(.z, .command, false), .key(.leftCommand, [], false),
            ]
        )
    }

    // MARK: - Fn Navigation
    @Test(arguments: [
        (Key.delete, Key.forwardDelete), (.return, .keypadEnter),
        (.upArrow, .pageUp), (.downArrow, .pageDown),
        (.leftArrow, .home), (.rightArrow, .end),
    ])
    func fnChangesTheLegendAndThePairedKey(_ source: Key, _ destination: Key) throws {
        let controller = makeController()
        let key = button(.keyStroke(KeyStroke(source)))
        try keyboard.toggleLatch(.function)
        #expect(controller.resolve(key).title == destination.panelEditorDisplayTitle)
        controller.press(key, with: .leftClick)
        controller.release(key)
        #expect(
            poster.events == [
                .key(.function, .function, true), .key(destination, .function, true),
                .key(destination, .function, false), .key(.function, [], false),
            ]
        )
        #expect(controller.resolve(key).leftClickAction == .keyStroke(KeyStroke(source)))
    }

    // MARK: - Mouse Up
    @Test func mouseUpOnlyTypesInsideAndNeverReplaysCancelledSessions() throws {
        let controller = makeController(
            options: .init(enterOnRelease: true, rightClick: .leftClick)
        )
        let escape = button(.keyStroke(KeyStroke(.escape)))
        controller.press(escape, with: .leftClick)
        #expect(poster.events.isEmpty)
        controller.cancel(escape)
        controller.release(escape)
        controller.press(escape, with: .leftClick)
        keyboard.cancelPresses()
        controller.release(escape)
        #expect(poster.events.isEmpty)
        controller.press(escape, with: .rightClick)
        #expect(poster.events.isEmpty)
        try keyboard.toggleLatch(.rightOption)
        controller.release(escape)
        #expect(
            poster.events == [
                .key(.rightOption, .option, true), .key(.escape, .option, true),
                .key(.escape, .option, false), .key(.rightOption, [], false),
            ]
        )
        #expect(soundPlayer.playedSoundIDs.count == 1)
    }

    // MARK: - Right Click
    @Test func ignoredRightClickLeavesTheLatchForTheNextRealPress() throws {
        let controller = makeController(options: .init(enterOnRelease: false, rightClick: nil))
        let key = button(.keyStroke(KeyStroke(.a)))
        try keyboard.toggleLatch(.leftCommand)
        controller.press(key, with: .rightClick)
        controller.release(key)
        #expect(poster.events.count == 1)
        #expect(keyboard.latchedModifiers == [.leftCommand])
        #expect(soundPlayer.playedSoundIDs.isEmpty)
        controller.activate(key, with: .leftClick)
        #expect(keyboard.effectiveModifiers.isEmpty)
    }

    // MARK: - Sticky Macro
    @Test func stickyMacroRepeatsUntilReactivated() async throws {
        let controller = makeController(timing: KeyRepeatTiming(delay: .zero, interval: .zero))
        let macro = button(.macro([.key(KeyStroke(.a)), .key(KeyStroke(.b))]), behavior: .sticky)
        controller.press(macro, with: .leftClick)
        controller.release(macro)
        #expect(controller.isEngaged(macro))
        try await waitUntil { poster.events.count >= 4 }
        controller.activate(macro, with: .leftClick)
        #expect(!controller.isEngaged(macro))
        #expect(
            poster.events.prefix(4) == [
                .key(.a, [], true), .key(.b, [], true), .keyRepeat(.a, []), .keyRepeat(.b, []),
            ]
        )
        #expect(poster.events.suffix(2) == [.key(.a, [], false), .key(.b, [], false)])
        let count = poster.events.count
        try await Task.sleep(for: .milliseconds(10))
        #expect(poster.events.count == count)
    }

    // MARK: - Sticky Key Cleanup
    @Test func stickyKeyStopsOnSessionChangeAndCanRestart() {
        let controller = makeController()
        let key = button(.keyStroke(KeyStroke(.delete)), behavior: .sticky)
        controller.activate(key, with: .leftClick)
        #expect(controller.isEngaged(key))
        keyboard.cancelPresses()
        #expect(!controller.isEngaged(key))
        controller.activate(key, with: .leftClick)
        #expect(controller.isEngaged(key))
        controller.cancel(key)
        #expect(
            poster.events == [
                .key(.delete, [], true), .key(.delete, [], false),
                .key(.delete, [], true), .key(.delete, [], false),
            ]
        )
    }

    // MARK: - Fixtures
    private func makeController(
        timing: KeyRepeatTiming = KeyRepeatTiming(delay: .seconds(60), interval: .seconds(60)),
        options: KeyPointerOptions = .init(enterOnRelease: false, rightClick: .rightClick),
        uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        toggleFunctionToolbar: @escaping @MainActor () -> Void = {}
    ) -> KeyInputController {
        let suite = UserDefaults(suiteName: "KeyInputControllerTests-\(UUID().uuidString)")!
        return KeyInputController(
            keyboard: keyboard,
            languages: KeyboardLanguageService(),
            sounds: SoundService(
                soundPlayer: soundPlayer,
                preference: Defaults.Key("buttonSound", default: .keyClick, suite: suite)
            ),
            timing: timing,
            pointerOptions: { options },
            uptime: uptime,
            toggleFunctionToolbar: toggleFunctionToolbar
        )
    }

    private func button(
        _ action: KeyAction,
        behavior: KeyPressBehavior = .pressAndRelease
    ) -> PanelEditorButton {
        PanelEditorButton(
            id: UUID().uuidString,
            frame: CGRect(x: 0, y: 0, width: 40, height: 40),
            title: "Key",
            secondaryTitle: nil,
            fontSize: 12,
            backgroundColor: nil,
            foregroundColor: nil,
            shape: .rectangle,
            primaryAction: action,
            secondaryAction: .none,
            pressBehavior: behavior
        )
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(2)
        while !condition() {
            guard ContinuousClock.now < deadline else {
                Issue.record("Timed out waiting for key repeat")
                return
            }
            try await Task.sleep(for: .milliseconds(1))
        }
    }
}
