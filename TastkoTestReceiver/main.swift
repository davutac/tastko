import AppKit

// MARK: - KeyboardTestReceiver
/// Standalone AppKit target for nonactivating keyboard UI tests. This window
/// sees only its own events and exposes the last key codes to XCTest.
@MainActor
final class ReceiverWindow: NSWindow {
    let field = NSTextField(string: "")
    let events = NSTextField(wrappingLabelWithString: "")
    private var recent = [String]()

    // MARK: - Event Sequence
    func record(_ event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .shift, .control, .option])
        let flags = modifiers.isEmpty ? "" : " \(String(modifiers.rawValue, radix: 16))"
        let action: String
        switch event.type {
        case .leftMouseDown: action = "click"
        case .leftMouseUp: action = "release"
        case .flagsChanged: action = "flags \(event.keyCode)"
        case .keyDown: action = "\(event.isARepeat ? "repeat" : "down") \(event.keyCode)"
        case .keyUp: action = "up \(event.keyCode)"
        default: return
        }
        recent.append(action + flags)
        recent = Array(recent.suffix(16))
        events.stringValue = recent.joined(separator: ", ")
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let window = ReceiverWindow(
    contentRect: CGRect(x: 60, y: 120, width: 360, height: 134),
    styleMask: [.titled, .closable],
    backing: .buffered,
    defer: false
)
window.title = "Keyboard input test"
window.events.frame = CGRect(x: 12, y: 8, width: 336, height: 72)
window.field.frame = CGRect(x: 12, y: 90, width: 336, height: 26)
window.contentView?.addSubview(window.events)
window.contentView?.addSubview(window.field)
// Inspect delivery inside the receiver, before AppKit handles key equivalents.
let monitor = NSEvent.addLocalMonitorForEvents(
    matching: [.keyDown, .keyUp, .flagsChanged, .leftMouseDown, .leftMouseUp]
) {
    event in
    MainActor.assumeIsolated { window.record(event) }
    // Observe the shortcut without routing it to an application menu.
    return event.modifierFlags.contains(.command) && event.type != .flagsChanged ? nil : event
}
window.makeKeyAndOrderFront(nil)
window.makeFirstResponder(window.field)
app.activate()
app.run()
