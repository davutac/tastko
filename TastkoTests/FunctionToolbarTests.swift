import AppKit
import CoreGraphics
import SwiftUI
import Testing

@testable import Tastko

// MARK: - FunctionToolbarTests
@MainActor
struct FunctionToolbarTests {
    // MARK: - Key Layers
    @Test func fnReplacesOnlyTheTwelveFunctionSlots() throws {
        let system = FunctionToolbarItem.items(functionIsActive: false)
        let function = FunctionToolbarItem.items(functionIsActive: true)
        #expect(system.count == 13)
        #expect(system.map(\.id) == function.map(\.id))
        #expect(function.first?.action == .key(.escape))
        #expect(
            function.dropFirst().map(\.action)
                == FunctionToolbarItem.functionKeys.map { .key($0) }
        )
        #expect(system[1].action == .system(.brightnessDown))
        #expect(system[8].action == .system(.playPause))
        #expect(system[12].action == .system(.volumeUp))
        let action = KeyAction.toggleFunctionToolbar
        #expect(
            try JSONDecoder().decode(KeyAction.self, from: JSONEncoder().encode(action)) == action
        )
        #expect(!action.isRepeatable)
    }

    // MARK: - Hardware Function Map
    @Test func modernAndPartialKeyboardMapsRespectTheStandardFKeyPreference() throws {
        let map = try #require(
            FunctionKeyMap(
                usageMap: """
                    0x0007003a,0xff010021,0x0007003b,0xff010020,0x0007003c,0xff010010,
                    0x0007003d,0x000c0221,0x0007003e,0x000c00cf,0x0007003f,0x0001009b,
                    0x00070040,0x000c00b4,0x00070041,0x000c00cd,0x00070042,0x000c00b3,
                    0x00070043,0x000c00e2,0x00070044,0x000c00ea,0x00070045,0x000c00e9
                    """
            )
        )
        for standard in [true, false] {
            let controls = FunctionToolbarItem.items(
                functionIsActive: standard,
                standardKeys: standard,
                map: map
            )
            let numbers = FunctionToolbarItem.items(
                functionIsActive: !standard,
                standardKeys: standard,
                map: map
            )
            #expect(
                controls.map(\.action) == [
                    .key(.escape), .system(.brightnessDown), .system(.brightnessUp),
                    .system(.missionControl), .system(.spotlight), .system(.dictation),
                    .system(.doNotDisturb), .system(.previousTrack), .system(.playPause),
                    .system(.nextTrack), .system(.mute), .system(.volumeDown), .system(.volumeUp),
                ]
            )
            #expect(
                numbers.dropFirst().map(\.action)
                    == FunctionToolbarItem.functionKeys.map { .key($0) }
            )
            #expect(controls.map(\.button.id) == numbers.map(\.button.id))
        }
        let partial = try #require(
            FunctionKeyMap(
                usageMap: "0x0007003a,0x000c00e2,bad,0x000c00ea,0x0007003c,0xfefefefe,0x0007003d"
            )
        )
        let items = FunctionToolbarItem.items(functionIsActive: false, map: partial)
        #expect(items[1].action == .system(.mute))
        #expect(items[2].action == .key(.f2))
        #expect(items[3].action == .key(.f3))
        #expect(FunctionKeyMap(usageMap: "bad,0x000c00e2") == nil)
    }

    // MARK: - Pointer Delivery
    @Test func toolbarHitTargetsDeliverPairedFKeysThroughTheSharedController() throws {
        let poster = FakeKeyboardEventPoster()
        let controls = FakeSystemControlPerformer()
        let service = KeyboardService(
            targetResolver: FakeKeyboardTargetResolver(),
            eventPoster: poster,
            systemControlPerformer: controls
        )
        let input = KeyInputController(
            keyboard: service,
            sounds: SoundService(soundPlayer: FakeSystemSoundPlayer(soundID: 1)),
            pointerOptions: { KeyPointerOptions(enterOnRelease: false, rightClick: nil) }
        )
        let suite = "Tastko.FunctionToolbarTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.set(true, forKey: "com.apple.keyboard.fnState")
        defer { defaults.removePersistentDomain(forName: suite) }
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 820, height: 54),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        let host = NSHostingView(
            rootView: FunctionToolbarView(scale: 1)
                .defaultAppStorage(defaults)
                .environment(\.keyboardService, service)
                .environment(\.keyInputController, input)
        )
        window.contentView = host
        window.orderFront(nil)
        defer { window.close() }
        host.layoutSubtreeIfNeeded()

        for (index, key) in FunctionToolbarItem.functionKeys.enumerated() {
            let slot = (CGFloat(index) + 1.5) / 13
            let center = CGPoint(x: host.bounds.width * slot, y: host.bounds.midY)
            let target = try #require(host.hitTest(center) as? KeyMouseEventNSView)
            let point = host.convert(center, to: nil)
            let count = poster.events.count
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try #require(
                    NSEvent.mouseEvent(
                        with: type,
                        location: point,
                        modifierFlags: [],
                        timestamp: 0,
                        windowNumber: window.windowNumber,
                        context: nil,
                        eventNumber: 0,
                        clickCount: 1,
                        pressure: 1
                    )
                )
                if type == .leftMouseDown {
                    target.mouseDown(with: event)
                    #expect(poster.events.count == count + 1)
                    #expect(poster.events.last == .key(key, [], true))
                }
                else {
                    target.mouseUp(with: event)
                    #expect(poster.events.count == count + 2)
                    #expect(poster.events.last == .key(key, [], false))
                }
                host.layoutSubtreeIfNeeded()
            }
        }
        #expect(controls.controls.isEmpty)
    }

    // MARK: - System Events
    @Test(arguments: SystemControl.allCases.filter { $0.keyType != nil })
    func systemKeysUsePairedAuxiliaryEvents(_ control: SystemControl) throws {
        let down = try MacOSSystemControlPerformer.event(for: control, keyDown: true)
        let up = try MacOSSystemControlPerformer.event(for: control, keyDown: false)
        #expect(down.type == .systemDefined)
        #expect(up.type == .systemDefined)
        #expect(down.subtype.rawValue == 8)
        #expect(down.data1 >> 16 == control.keyType)
        #expect(up.data1 >> 16 == control.keyType)
        #expect((down.data1 >> 8) & 0xff == 10)
        #expect((up.data1 >> 8) & 0xff == 11)
        #expect(down.cgEvent != nil)
        #expect(up.cgEvent != nil)
    }

    // MARK: - Brightness Delivery
    @Test func fineBrightnessAndVolumeRepeatsCarryTheirModifierFlags() throws {
        let flags: KeyModifiers = [.shift, .option]
        var adjustments: [Float] = []
        let performer = MacOSSystemControlPerformer(adjustBrightness: { adjustments.append($0) })
        for phase in [SystemControlPhase.down, .autoRepeat, .up] {
            try performer.send(.brightnessDown, phase: phase, modifiers: flags)
        }
        #expect(adjustments == [-1.0 / 64, -1.0 / 64])
        let event = try MacOSSystemControlPerformer.event(
            for: .volumeDown,
            keyDown: true,
            modifiers: flags,
            isRepeat: true
        )
        #expect(event.modifierFlags.contains([.shift, .option]))
        #expect(event.data1 & 0xFF == 1)
    }

    // MARK: - Control Lifecycle
    @Test(arguments: SystemControl.allCases)
    func systemControlsKeepTheirPressUntilTheMatchingRelease(_ control: SystemControl) throws {
        let performer = FakeSystemControlPerformer()
        let keyboard = KeyboardService(
            targetResolver: FakeKeyboardTargetResolver(),
            eventPoster: FakeKeyboardEventPoster(),
            systemControlPerformer: performer
        )
        try keyboard.toggleLatch(.rightShift)
        let press = try keyboard.beginSystemControl(control)
        #expect(performer.phases == [.down])
        #expect(keyboard.latchedModifiers.isEmpty)
        try keyboard.repeatPress(press)
        keyboard.cancelPresses()
        try keyboard.endPress(press)
        let expected: [SystemControlPhase] =
            control.isRepeatable ? [.down, .autoRepeat, .up] : [.down, .up]
        #expect(performer.phases == expected)
        #expect(performer.flags.allSatisfy { $0 == .shift })
    }

    // MARK: - Control Recovery
    @Test func failedControlReleaseIsRetriedOnCleanup() throws {
        let performer = FakeSystemControlPerformer()
        let keyboard = KeyboardService(
            targetResolver: FakeKeyboardTargetResolver(),
            eventPoster: FakeKeyboardEventPoster(),
            systemControlPerformer: performer
        )
        let press = try keyboard.beginSystemControl(.playPause)
        performer.shouldFail = true
        #expect(throws: KeyboardServiceError.self) { try keyboard.endPress(press) }
        performer.shouldFail = false
        keyboard.releaseAll()
        #expect(performer.phases == [.down, .up])
    }

    // MARK: - Display Brightness
    @Test(arguments: [SystemControl.brightnessDown, .brightnessUp])
    func brightnessButtonsAdjustTheDisplayDirectly(_ control: SystemControl) throws {
        var adjustments: [Float] = []
        let performer = MacOSSystemControlPerformer(adjustBrightness: { adjustments.append($0) })
        try performer.send(control, phase: .down, modifiers: [])
        try performer.send(control, phase: .up, modifiers: [])
        #expect(control.keyType == nil)
        #expect(adjustments == [control == .brightnessDown ? -0.0625 : 0.0625])
    }

    @Test func brightnessFailureIsPropagated() {
        enum Failure: Error { case unavailable }
        let performer = MacOSSystemControlPerformer(adjustBrightness: { _ in
            throw Failure.unavailable
        })
        #expect(throws: Failure.unavailable) {
            try performer.send(.brightnessUp, phase: .down, modifiers: [])
        }
    }

    // MARK: - Geometry
    @Test(arguments: [CGSize(width: 708, height: 237), CGSize(width: 900, height: 400)])
    func toolbarResizingPreservesNormalKeyScaleAndWidth(_ panelSize: CGSize) {
        let origin = CGPoint(x: 80, y: 100)
        for width in [CGFloat(640), 820, 1_200] {
            let closed = configuration(panelSize, width: width, origin: origin, progress: 0)
            for progress in [CGFloat(0), 0.25, 0.5, 0.75, 1, 0.5, 0] {
                let current = configuration(
                    panelSize,
                    width: width,
                    origin: origin,
                    progress: progress
                )
                let rowHeight =
                    PanelEditorWindowMetrics.functionToolbarBaseHeight
                    * (width - 2 * KeyboardDesign.Metrics.panelInset) / panelSize.width
                    * progress
                #expect(abs(current.size.height - rowHeight - closed.size.height) < 0.001)
                #expect(current.size.width == closed.size.width)
                #expect(current.origin == closed.origin)
                #expect(current.minSize.width == closed.minSize.width)
                #expect(current.maxSize.width == closed.maxSize.width)
                #expect(current.storageKey == closed.storageKey)
                #expect(current.contentHeightForWidth?(width) == current.size.height)
            }
        }
    }

    @Test func growingNearTheTopMovesOnlyEnoughToStayOnScreen() {
        let screen = CGRect(x: -1_440, y: -200, width: 1_440, height: 900)
        let origin = CGPoint(x: -1_000, y: 400)
        let fitted = PanelEditorWindowMetrics.fittedOrigin(
            origin,
            size: CGSize(width: 820, height: 350),
            in: screen
        )
        #expect(fitted == CGPoint(x: -1_000, y: 350))
        #expect(
            PanelEditorWindowMetrics.fittedOrigin(
                origin,
                size: CGSize(width: 820, height: 250),
                in: screen
            ) == origin
        )
    }

    @Test func actualWindowResizingTracksToolbarProgressWithoutReplacingContent() throws {
        let controller = AlwaysOnTopWindowController()
        let initialWindows = Set(NSApp.windows.map(ObjectIdentifier.init))
        var reportedFrame = CGRect.zero
        let panelSize = CGSize(width: 708, height: 237)
        let origin = CGPoint(x: 100, y: 100)
        var initial = configuration(panelSize, width: 820, origin: origin, progress: 0)
        initial.sizeDidChange = { reportedFrame.size = $0 }
        initial.originDidChange = { reportedFrame.origin = $0 }
        controller.show(configuration: initial) { Color.clear }
        let panel = try #require(
            NSApp.windows.first { !initialWindows.contains(ObjectIdentifier($0)) }
                as? AlwaysOnTopPanel
        )
        defer {
            controller.hide()
            for window in NSApp.windows where !initialWindows.contains(ObjectIdentifier(window)) {
                window.close()
            }
        }
        for progress in [CGFloat(0.2), 0.5, 1, 0.5, 0, 1, 0] {
            var current = configuration(panelSize, width: 820, origin: origin, progress: progress)
            current.sizeDidChange = { reportedFrame.size = $0 }
            current.originDidChange = { reportedFrame.origin = $0 }
            controller.updateGeometry(configuration: current)
            #expect(abs(reportedFrame.height - current.size.height) <= 1)
            #expect(reportedFrame.width == 820)
            #expect(reportedFrame.origin == origin)
            #expect(controller.isVisible)
            let proposed = panel.windowWillResize(panel, to: CGSize(width: 900, height: 1_100))
            #expect(
                abs(proposed.height - (current.contentHeightForWidth?(proposed.width) ?? 0)) <= 1
            )
        }
    }

    // MARK: - Animated Window Geometry
    @Test(arguments: [CGSize(width: 708, height: 237), CGSize(width: 900, height: 400)])
    func manualResizeAlwaysFitsChromeToolbarAndKeyboard(_ panelSize: CGSize) {
        for progress in [CGFloat(0), 1] {
            let configuration = configuration(
                panelSize,
                width: 820,
                origin: CGPoint(x: 100, y: 100),
                progress: progress
            )
            let panel = AlwaysOnTopPanel(configuration: configuration)
            panel.contentView = NSView(frame: CGRect(origin: .zero, size: configuration.size))
            defer { panel.close() }
            for width in [CGFloat(640), 1_000, 720] {
                for proposedHeight in [CGFloat(100), 1_100] {
                    let constrained = panel.windowWillResize(
                        panel,
                        to: CGSize(width: width, height: proposedHeight)
                    )
                    panel.setFrame(
                        CGRect(origin: panel.frame.origin, size: constrained),
                        display: false
                    )
                    let actual = panel.contentSize(fallback: .zero)
                    #expect(actual.width == width)
                    #expect(
                        abs(actual.height - (configuration.contentHeightForWidth?(width) ?? 0)) <= 1
                    )
                }
            }
        }
    }

    @Test func repeatedAnimatedCyclesPreserveTheWindowAnchorAndPersistOnlyEndpoints() async throws {
        let controller = AlwaysOnTopWindowController()
        let panelSize = CGSize(width: 708, height: 237)
        let origin = CGPoint(x: 100, y: 100)
        var publications = 0
        var closed = configuration(panelSize, width: 820, origin: origin, progress: 0)
        closed.sizeDidChange = { _ in publications += 1 }
        var opened = configuration(panelSize, width: 820, origin: origin, progress: 1)
        opened.sizeDidChange = { _ in publications += 1 }
        controller.show(configuration: closed) { Color.clear }
        defer { controller.hide() }
        let initialFrame = try #require(controller.frame)
        let rowHeight = opened.size.height - closed.size.height

        for _ in 0..<3 {
            for target in [opened, closed] {
                let before = publications
                var completed = false
                var intermediateFrames: [CGRect] = []
                controller.animateGeometry(configuration: target, duration: 0.1) { fraction in
                    if fraction < 1 {
                        #expect(publications == before)
                        if let frame = controller.frame { intermediateFrames.append(frame) }
                    }
                    completed = fraction == 1
                }
                try await waitForAnimation { completed }
                #expect(completed)
                #expect(publications == before + 1)
                #expect(!intermediateFrames.isEmpty)
                for frame in intermediateFrames {
                    #expect(frame.origin == initialFrame.origin)
                    #expect(frame.width == initialFrame.width)
                    #expect(frame.height >= initialFrame.height)
                    #expect(frame.height <= initialFrame.height + rowHeight + 1)
                }
                let actual = try #require(controller.frame)
                #expect(actual.origin == initialFrame.origin)
                #expect(actual.width == initialFrame.width)
                #expect(abs(actual.height - target.size.height) <= 1)
            }
            #expect(controller.frame == initialFrame)
        }

        var reversed = false
        var completed = false
        let before = publications
        controller.animateGeometry(configuration: opened, duration: 0.2) { fraction in
            guard fraction > 0, !reversed else { return }
            reversed = true
            let frameAtReversal = controller.frame
            controller.animateGeometry(configuration: closed, duration: 0.1) { fraction in
                completed = fraction == 1
            }
            #expect(controller.frame == frameAtReversal)
        }
        try await waitForAnimation { completed }
        #expect(reversed && completed)
        #expect(publications == before + 1)
        #expect(controller.frame == initialFrame)
    }

    @Test func immediateGeometryAndHidingCancelPendingFrames() async throws {
        let controller = AlwaysOnTopWindowController()
        let size = CGSize(width: 708, height: 237)
        let closed = configuration(size, width: 820, origin: CGPoint(x: 100, y: 100), progress: 0)
        let opened = configuration(size, width: 820, origin: CGPoint(x: 100, y: 100), progress: 1)
        controller.show(configuration: closed) { Color.clear }
        defer { controller.hide() }
        var immediateValues: [CGFloat] = []
        controller.animateGeometry(configuration: opened, duration: 0) {
            immediateValues.append($0)
        }
        #expect(immediateValues == [1])
        #expect(abs((controller.frame?.height ?? 0) - opened.size.height) <= 1)
        var callbacks = 0
        controller.animateGeometry(configuration: closed, duration: 0.2) { _ in callbacks += 1 }
        controller.hide()
        let hiddenFrame = controller.frame
        try await Task.sleep(for: .milliseconds(250))
        #expect(callbacks == 0)
        #expect(controller.frame == hiddenFrame)
        #expect(!controller.isVisible)
    }

    // MARK: - Waiting
    /// Parallel main-actor tests can delay display-link frames by seconds, so the
    /// deadline only catches animations that stall, not slow ones.
    private func waitForAnimation(until isFinished: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while !isFinished(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    // MARK: - Configuration
    private func configuration(
        _ panelSize: CGSize,
        width: CGFloat,
        origin: CGPoint,
        progress: CGFloat
    ) -> AlwaysOnTopWindowConfiguration {
        PanelEditorWindowMetrics.expandedConfiguration(
            size: CGSize(width: width, height: 400),
            origin: origin,
            minimumScale: 0.5,
            panelSize: panelSize,
            functionToolbarProgress: progress
        )
    }
}
