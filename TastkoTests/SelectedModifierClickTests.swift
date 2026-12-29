import AppKit
import Testing

@testable import Tastko

// MARK: - SelectedModifierClickTests
@MainActor
struct SelectedModifierClickTests {
    private let window = NSWindow(
        contentRect: NSRect(x: 100, y: 100, width: 200, height: 100),
        styleMask: .borderless,
        backing: .buffered,
        defer: true
    )
    private let key = KeyMouseEventNSView(frame: NSRect(x: 20, y: 20, width: 40, height: 40))
    private let recorder = ClickRecorder()
    private let inside = CGPoint(x: 140, y: 140)

    init() {
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(key)
        key.delegate = recorder
    }

    // MARK: - Selected Key
    @Test func aClickOnASelectedModifierReachesOnlyTheKey() {
        var click = SelectedModifierClick()
        key.endsSelection = { true }
        #expect(route(.leftMouseDown, &click, clickCount: 2) == .hide)
        // Ending the selection must not expose the rest of the click.
        key.endsSelection = { false }
        #expect(click.isActive)
        #expect(route(.leftMouseDragged, &click) == .hideButton)
        #expect(route(.leftMouseUp, &click) == .hide)
        #expect(!click.isActive)
        #expect(recorder.events == ["begin:2", "press", "release"])
        #expect(route(.leftMouseUp, &click) == .pass)
    }

    // MARK: - Other Clicks
    @Test func otherClicksPass() {
        var click = SelectedModifierClick()
        for type in [CGEventType.leftMouseDown, .leftMouseDragged, .leftMouseUp] {
            #expect(route(type, &click) == .pass)
        }
        key.endsSelection = { true }
        let gap = CGPoint(x: 290, y: 190)
        #expect(route(.leftMouseDown, &click, at: gap) == .pass)
        #expect(route(.rightMouseDown, &click) == .pass)
        #expect(!click.isActive)
        #expect(recorder.events.isEmpty)
    }

    // MARK: - Lost Mouse Up
    @Test func aNewPressCancelsAClickWhoseMouseUpWasLost() {
        var click = SelectedModifierClick()
        key.endsSelection = { true }
        #expect(route(.leftMouseDown, &click) == .hide)
        #expect(route(.leftMouseDown, &click, at: CGPoint(x: 290, y: 190)) == .pass)
        #expect(!click.isActive)
        #expect(recorder.events == ["begin:1", "press", "cancel"])
    }

    // MARK: - Routing
    private func route(
        _ type: CGEventType,
        _ click: inout SelectedModifierClick,
        at point: CGPoint? = nil,
        clickCount: Int = 1
    ) -> SelectedModifierClick.Delivery {
        click.route(
            type,
            at: point ?? inside,
            clickCount: clickCount,
            findKey: { point in
                window.contentView.flatMap {
                    KeyMouseEventNSView.key(at: window.convertPoint(fromScreen: point), in: $0)
                }
            },
            perform: { $0() }
        )
    }
}

// MARK: - ClickRecorder
@MainActor
private final class ClickRecorder: KeyMouseEventNSViewDelegate {
    var events: [String] = []

    // MARK: - Events
    func keyMouseEventView(_ view: KeyMouseEventNSView, didPress button: KeyMouseButton) {
        events.append("press")
    }
    func keyMouseEventView(_ view: KeyMouseEventNSView, didReleaseInside button: KeyMouseButton) {
        events.append("release")
    }
    func keyMouseEventViewDidCancel(_ view: KeyMouseEventNSView) { events.append("cancel") }
    func keyMouseEventView(
        _ view: KeyMouseEventNSView,
        didBegin button: KeyMouseButton,
        at point: CGPoint,
        time: TimeInterval,
        clickCount: Int
    ) {
        events.append("begin:\(clickCount)")
    }
}
