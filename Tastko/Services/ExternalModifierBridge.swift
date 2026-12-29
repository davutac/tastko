import AppKit
import Carbon

// MARK: - ExternalModifierSelection
/// A one-shot modifier belongs to the first outside press until its matching release.
/// A mouse-up from selecting a modifier on Tastko must never consume the selection.
nonisolated struct ExternalModifierSelection {
    private enum Input: Equatable {
        case key(Int64)
        case button(Int64)
        case consumed
    }

    private var owner: Input?
    // Keep the key-down identity through repeats and key up if Fn changes mid-press.
    // Only the six navigation/editing keys with an Fn variant can appear here.
    private var functionKeys: [Int64: Key] = [:]
    private(set) var latched: KeyModifiers = []
    private(set) var held: KeyModifiers = []

    var isEmpty: Bool { latched.isEmpty && held.isEmpty && functionKeys.isEmpty }
    var hasConsumedLatch: Bool { owner == .consumed }

    // MARK: - Selection Changes
    mutating func update(latched: KeyModifiers, held: KeyModifiers) {
        if self.latched != latched { owner = nil }
        self.latched = latched
        self.held = held
    }

    // MARK: - Modifier Delivery
    /// No text is extracted. Only the matching key code or mouse button is needed.
    mutating func apply(to event: CGEvent, overKeyboard: Bool) -> Bool {
        guard !isEmpty,
            event.getIntegerValueField(.eventSourceUserData)
                != CGKeyboardEventPoster.predictionEventTag
        else { return false }

        let input: Input
        let endsPress: Bool
        switch event.type {
        case .keyDown, .keyUp:
            input = .key(event.getIntegerValueField(.keyboardEventKeycode))
            if event.type == .keyDown, event.getIntegerValueField(.keyboardEventAutorepeat) == 0,
                owner == nil, !latched.isEmpty
            {
                owner = input
            }
            endsPress = event.type == .keyUp
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            guard !overKeyboard else { return false }
            input = .button(event.getIntegerValueField(.mouseEventButtonNumber))
            if owner == nil, !latched.isEmpty { owner = input }
            endsPress = false
        case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
            .leftMouseUp, .rightMouseUp, .otherMouseUp:
            input = .button(event.getIntegerValueField(.mouseEventButtonNumber))
            guard owner == input || !overKeyboard else { return false }
            endsPress = [.leftMouseUp, .rightMouseUp, .otherMouseUp].contains(event.type)
        case .scrollWheel:
            guard !overKeyboard else { return false }
            let consume = owner == nil && !latched.isEmpty
            event.flags.formUnion((consume ? held.union(latched) : held).cgEventFlags)
            if consume { owner = .consumed }
            return consume
        default:
            return false
        }

        let flags = owner == input ? held.union(latched) : held
        event.flags.formUnion(flags.cgEventFlags)
        if case .key(let code) = input {
            if !endsPress, event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
                if flags.contains(.function), let raw = UInt16(exactly: code),
                    let key = Key(rawValue: raw), key.functionVariant != key
                {
                    functionKeys[code] = key.functionVariant
                }
                else {
                    functionKeys[code] = nil
                }
            }
            if let variant = functionKeys[code] {
                event.setIntegerValueField(.keyboardEventKeycode, value: Int64(variant.rawValue))
                event.flags.formUnion(variant.intrinsicModifiers.cgEventFlags)
                if endsPress { functionKeys[code] = nil }
            }
        }
        if endsPress, owner == input {
            owner = .consumed
            return true
        }
        return false
    }
}

// MARK: - ExternalModifierBridge
/// Enables a session tap for selected modifiers and outstanding Fn key releases.
/// It never prompts for additional access or inspects characters, and hides only clicks on
/// Tastko's own selected modifiers from other apps.
@MainActor
final class ExternalModifierBridge {
    private var selection = ExternalModifierSelection()
    private var click = SelectedModifierClick()
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private let consume: @MainActor () -> Void

    // MARK: - Initialization
    init(consume: @escaping @MainActor () -> Void) {
        self.consume = consume
    }

    // MARK: - Cleanup
    isolated deinit { stop() }

    // MARK: - Lifecycle
    func update(latched: KeyModifiers, held: KeyModifiers) {
        selection.update(latched: latched, held: held)
        reconcileTap()
    }

    // MARK: - Session Boundary
    func reset() {
        selection = ExternalModifierSelection()
        click.cancel()
        reconcileTap()
    }

    // MARK: - Listening State
    /// A hidden click keeps the tap on until its mouse up, after the selection has ended.
    private var shouldListen: Bool { !selection.isEmpty || click.isActive }

    private func reconcileTap() {
        let shouldListen = shouldListen
        if let tap {
            // Tearing down a Mach port can discard queued events, including the
            // key that consumed the latch. A disabled tap receives no new events
            // and lets already queued deliveries finish on the same run loop.
            if CGEvent.tapIsEnabled(tap: tap) != shouldListen {
                CGEvent.tapEnable(tap: tap, enable: shouldListen)
            }
        }
        else if shouldListen {
            start()
        }
    }

    // MARK: - Event Tap
    private func start() {
        guard AXIsProcessTrusted(), !LoginWindowSession.isActive, !IsSecureEventInputEnabled()
        else { return }
        let types: [CGEventType] = [
            .keyDown, .keyUp, .leftMouseDown, .leftMouseUp, .leftMouseDragged,
            .rightMouseDown, .rightMouseUp, .rightMouseDragged,
            .otherMouseDown, .otherMouseUp, .otherMouseDragged, .scrollWheel,
        ]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard
            let tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: .defaultTap,
                eventsOfInterest: mask,
                callback: Self.handleEvent,
                userInfo: Unmanaged.passUnretained(self).toOpaque()
            ), let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        else { return }
        self.tap = tap
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    // MARK: - Invalidation
    private func stop() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        source = nil
        tap = nil
    }

    // MARK: - Main Run Loop Callback
    private nonisolated static let handleEvent: CGEventTapCallBack = {
        @Sendable _, type, event, context in
        let result = Unmanaged.passUnretained(event)
        guard let context else { return result }
        let bridge = Unmanaged<ExternalModifierBridge>.fromOpaque(context).takeUnretainedValue()
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            MainActor.assumeIsolated {
                // The mouse up may have passed while the tap was off.
                bridge.click.cancel()
                if let tap = bridge.tap, bridge.shouldListen {
                    CGEvent.tapEnable(tap: tap, enable: true)
                }
            }
            return result
        }
        if [.leftMouseDown, .leftMouseDragged, .leftMouseUp].contains(type) {
            let location = event.unflippedLocation
            let clickCount = Int(event.getIntegerValueField(.mouseEventClickState))
            switch MainActor.assumeIsolated({
                bridge.routeClick(type, at: location, clickCount: clickCount)
            }) {
            case .pass:
                break
            case .hide:
                return nil
            case .hideButton:
                event.type = .mouseMoved
                return result
            }
        }
        guard MainActor.assumeIsolated({ !bridge.selection.isEmpty }),
            !IsSecureEventInputEnabled()
        else { return result }

        // CGEvent belongs to the callback. Pass only value types into actor-isolated code.
        let point = type == .keyDown || type == .keyUp ? nil : event.unflippedLocation
        var (selection, overKeyboard) = MainActor.assumeIsolated {
            (bridge.selection, point.map(bridge.isOverKeyboard) ?? false)
        }
        let consumed = selection.apply(to: event, overKeyboard: overKeyboard)
        MainActor.assumeIsolated {
            bridge.selection = selection
            if consumed || selection.isEmpty { bridge.finishAfterDelivery() }
        }
        return result
    }

    // MARK: - Selected Modifier Clicks
    private func routeClick(
        _ type: CGEventType,
        at point: CGPoint,
        clickCount: Int
    ) -> SelectedModifierClick.Delivery {
        click.route(type, at: point, clickCount: clickCount, findKey: selectedKey) { action in
            // The main queue keeps the events in order.
            DispatchQueue.main.async { [weak self] in
                action()
                self?.reconcileTap()
            }
        }
    }

    // MARK: - Selected Modifier Lookup
    private func selectedKey(at point: CGPoint) -> KeyMouseEventNSView? {
        // A window above the keyboard keeps its clicks.
        let number = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0)
        guard !selection.isEmpty,
            let panel = NSApp.window(withWindowNumber: number) as? AlwaysOnTopPanel,
            let content = panel.contentView
        else { return nil }
        return KeyMouseEventNSView.key(at: panel.convertPoint(fromScreen: point), in: content)
    }

    // MARK: - Outside Press Completion
    private func finishAfterDelivery() {
        // A tap forwards the current event when the callback returns. Posting the
        // modifier release inside it can put flagsChanged ahead of the actual key up.
        Task { [weak self] in
            guard let self else { return }
            if selection.hasConsumedLatch {
                consume()
            }
            else if selection.isEmpty {
                reconcileTap()
            }
        }
    }

    // MARK: - Pointer Target
    private func isOverKeyboard(_ point: CGPoint) -> Bool {
        NSApp.windows.contains {
            $0 is AlwaysOnTopPanel && $0.isVisible && !$0.ignoresMouseEvents
                && $0.frame.contains(point)
        }
    }
}
