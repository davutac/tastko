import AppKit
import ApplicationServices
import Carbon

// MARK: - PredictionContextObservation
@MainActor
final class PredictionContextObservation {
    private var observer: AXObserver?
    private var application: AXUIElement?
    private var element: AXUIElement?
    /// Whether the focused element accepted value and selection notifications.
    private(set) var observesElementChanges = false
    private var processIdentifier: pid_t?
    private var exposedAccessibilityPIDs: Set<pid_t> = []
    private var workspaceObserver: NSObjectProtocol?
    private var terminatedObserver: NSObjectProtocol?
    private var globalInputMonitor: Any?
    private var localInputMonitor: Any?
    private var inputSourceObserver: NSObjectProtocol?
    private let changed: () -> Void
    private let reset: () -> Void

    // MARK: - Initialization
    init(changed: @escaping () -> Void, reset: @escaping () -> Void) {
        self.changed = changed
        self.reset = reset
    }

    // MARK: - Lifecycle
    func start() {
        stop()
        observeExternalInput()
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.reset()
                self?.observeApplication()
            }
        }
        terminatedObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard
                let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey]
                    as? NSRunningApplication
            else { return }
            let pid = app.processIdentifier
            MainActor.assumeIsolated {
                _ = self?.exposedAccessibilityPIDs.remove(pid)
            }
        }
        observeApplication()
    }

    func stop() {
        if let workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver)
        }
        workspaceObserver = nil
        if let terminatedObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(terminatedObserver)
        }
        terminatedObserver = nil
        if let globalInputMonitor { NSEvent.removeMonitor(globalInputMonitor) }
        if let localInputMonitor { NSEvent.removeMonitor(localInputMonitor) }
        globalInputMonitor = nil
        localInputMonitor = nil
        if let inputSourceObserver {
            DistributedNotificationCenter.default().removeObserver(inputSourceObserver)
        }
        inputSourceObserver = nil
        removeAXObserver()
    }

    // MARK: - Untracked Input
    private func observeExternalInput() {
        let events: NSEvent.EventTypeMask = [
            .leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown,
        ]
        globalInputMonitor = NSEvent.addGlobalMonitorForEvents(matching: events) {
            [weak self] event in
            MainActor.assumeIsolated { self?.externalInput(event) }
        }
        localInputMonitor = NSEvent.addLocalMonitorForEvents(matching: events) {
            [weak self] event in
            MainActor.assumeIsolated {
                // The floating keyboard must preserve the receiving app's session.
                if event.type == .keyDown || !(event.window is AlwaysOnTopPanel) {
                    self?.externalInput(event)
                }
            }
            return event
        }
        inputSourceObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reset() }
        }
    }

    func externalInput(_ event: NSEvent) {
        guard
            event.cgEvent?.getIntegerValueField(.eventSourceUserData)
                != CGKeyboardEventPoster.predictionEventTag
        else { return }
        reset()
    }

    // MARK: - Application Focus
    /// Observes the app that owns keyboard focus. That can differ from the frontmost
    /// app, for example in non-activating panels such as Spotlight.
    func observeApplication(
        _ pid: pid_t? = NSWorkspace.shared.frontmostApplication?.processIdentifier
    ) {
        guard pid != processIdentifier else { return }
        removeAXObserver()
        guard let pid, pid != ProcessInfo.processInfo.processIdentifier,
            AXIsProcessTrusted()
        else { return }

        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, 0.05)
        if exposedAccessibilityPIDs.insert(pid).inserted {
            exposeAccessibilityTree(of: application)
        }
        var observer: AXObserver?
        let result = AXObserverCreate(
            pid,
            { _, _, notification, context in
                guard let context else { return }
                // This observer is installed exclusively on the main run loop.
                MainActor.assumeIsolated {
                    let observation = Unmanaged<PredictionContextObservation>
                        .fromOpaque(context).takeUnretainedValue()
                    if notification as String == kAXFocusedUIElementChangedNotification
                        || notification as String == kAXFocusedWindowChangedNotification
                    {
                        observation.reset()
                    }
                    else {
                        observation.changed()
                    }
                }
            },
            &observer
        )
        guard result == .success, let observer else { return }

        self.observer = observer
        self.application = application
        self.processIdentifier = pid
        for notification in [
            kAXFocusedUIElementChangedNotification, kAXFocusedWindowChangedNotification,
        ] {
            AXObserverAddNotification(
                observer,
                application,
                notification as CFString,
                Unmanaged.passUnretained(self).toOpaque()
            )
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }

    // MARK: - Electron Accessibility
    /// Electron apps build their accessibility tree only when an assistive app asks
    /// for it. Until then they report no focused element, so predictions see only the
    /// keys Tastko typed, not text that was already there or typed another way. The
    /// tree appears about two seconds later. Apps without the attribute ignore it.
    private func exposeAccessibilityTree(of application: AXUIElement) {
        AXUIElementSetAttributeValue(
            application,
            "AXManualAccessibility" as CFString,
            kCFBooleanTrue
        )
    }

    // MARK: - Text and Selection
    func observeElement(_ newElement: AXUIElement?) {
        if let element, let newElement, CFEqual(element, newElement) { return }
        guard let observer else { return }
        let notifications = [kAXValueChangedNotification, kAXSelectedTextChangedNotification]
        if let element {
            for notification in notifications {
                AXObserverRemoveNotification(observer, element, notification as CFString)
            }
        }
        element = newElement
        observesElementChanges = false
        if let newElement {
            var registered = 0
            for notification in notifications {
                // Unsupported notifications are covered by the service's fallback refresh.
                let result = AXObserverAddNotification(
                    observer,
                    newElement,
                    notification as CFString,
                    Unmanaged.passUnretained(self).toOpaque()
                )
                if result == .success || result == .notificationAlreadyRegistered {
                    registered += 1
                }
            }
            observesElementChanges = registered == notifications.count
        }
    }

    private func removeAXObserver() {
        if let observer {
            CFRunLoopRemoveSource(
                CFRunLoopGetMain(),
                AXObserverGetRunLoopSource(observer),
                .commonModes
            )
        }
        observer = nil
        application = nil
        element = nil
        observesElementChanges = false
        processIdentifier = nil
    }
}
