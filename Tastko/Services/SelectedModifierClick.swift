import AppKit

// MARK: - SelectedModifierClick
/// Hides a left click on a selected modifier from other apps and gives it to the key itself.
///
/// Hold-to-talk keys in other apps can cancel when they see a mouse button go down, which
/// would make a modifier selected with one click impossible to release with a second one.
@MainActor
struct SelectedModifierClick {
    // MARK: - Delivery
    enum Delivery: Equatable {
        /// The click belongs to someone else.
        case pass
        /// Other apps must not see the event.
        case hide
        /// The pointer moves, but other apps must not see the button that is down.
        case hideButton
    }

    private var key: KeyMouseEventNSView?

    /// Whether a hidden click still waits for its mouse up.
    var isActive: Bool { key != nil }

    // MARK: - Routing
    /// Answers what other apps may see. `perform` receives the key's own event, which must
    /// run after the event tap returns.
    mutating func route(
        _ type: CGEventType,
        at screenPoint: CGPoint,
        clickCount: Int,
        findKey: (CGPoint) -> KeyMouseEventNSView?,
        perform: (@escaping @MainActor () -> Void) -> Void
    ) -> Delivery {
        switch type {
        case .leftMouseDown:
            // A new press means the previous mouse up never arrived.
            if let key {
                perform { key.cancelTracking() }
                self.key = nil
            }
            guard let found = findKey(screenPoint), found.endsSelection() else { return .pass }
            key = found
            send(.leftMouseDown, to: found, at: screenPoint, clickCount, perform)
            return .hide
        case .leftMouseDragged:
            guard let key else { return .pass }
            send(.leftMouseDragged, to: key, at: screenPoint, clickCount, perform)
            return .hideButton
        case .leftMouseUp:
            guard let key else { return .pass }
            self.key = nil
            send(.leftMouseUp, to: key, at: screenPoint, clickCount, perform)
            return .hide
        default:
            return .pass
        }
    }

    // MARK: - Cancellation
    mutating func cancel() {
        key?.cancelTracking()
        key = nil
    }

    // MARK: - Key Delivery
    private func send(
        _ type: NSEvent.EventType,
        to key: KeyMouseEventNSView,
        at screenPoint: CGPoint,
        _ clickCount: Int,
        _ perform: (@escaping @MainActor () -> Void) -> Void
    ) {
        guard let window = key.window,
            let event = NSEvent.mouseEvent(
                with: type,
                location: window.convertPoint(fromScreen: screenPoint),
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: 0,
                clickCount: max(1, clickCount),
                pressure: type == .leftMouseUp ? 0 : 1
            )
        else { return }
        perform {
            switch type {
            case .leftMouseDown: key.mouseDown(with: event)
            case .leftMouseDragged: key.mouseDragged(with: event)
            default: key.mouseUp(with: event)
            }
        }
    }
}
