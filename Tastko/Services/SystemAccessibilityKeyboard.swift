import AppKit
import ApplicationServices

// MARK: - SystemAccessibilityKeyboard
@MainActor
enum SystemAccessibilityKeyboard {
    private static let settingsBundleIdentifier = "com.apple.systempreferences"
    private static let settingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.universalaccess?Keyboard"
    )!

    // MARK: - Toggle
    static func toggle() async throws {
        guard AXIsProcessTrusted() else {
            throw AccessibilityFocusError.accessibilityNotAuthorized
        }

        let workspace = NSWorkspace.shared
        let previousApplication = workspace.frontmostApplication
        let existingSettings = NSRunningApplication.runningApplications(
            withBundleIdentifier: settingsBundleIdentifier
        ).first
        let hideSettingsAfterward = existingSettings?.isHidden ?? true
        guard
            let applicationURL = workspace.urlForApplication(
                withBundleIdentifier: settingsBundleIdentifier
            )
        else { throw ToggleError.couldNotToggle }

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.hides = hideSettingsAfterward
        let settings = try await workspace.open(
            [settingsURL],
            withApplicationAt: applicationURL,
            configuration: configuration
        )
        defer {
            if hideSettingsAfterward { settings.hide() }
            if workspace.frontmostApplication?.bundleIdentifier == settingsBundleIdentifier,
                previousApplication?.bundleIdentifier != settingsBundleIdentifier
            {
                previousApplication?.activate()
            }
        }

        let pid = settings.processIdentifier
        try await Task.detached(priority: .userInitiated) {
            try await Self.toggleInSettingsProcess(pid: pid)
        }.value
    }

    // MARK: - Settings
    static func openSettings() {
        NSWorkspace.shared.open(settingsURL)
    }

    // MARK: - Background AX Polling
    private nonisolated static func toggleInSettingsProcess(pid: pid_t) async throws {
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, 0.2)
        var requestedState: Bool?
        var confirmedDisable = false
        var cachedToggle: AXUIElement?
        let deadline = ContinuousClock.now + .seconds(8)
        while ContinuousClock.now < deadline {
            try Task.checkCancellation()
            if requestedState != nil {
                try await Task.sleep(for: .milliseconds(200))
            }
            if let sheet = openSheet(in: application) {
                // Only accept the confirmation produced by our own off action.
                guard requestedState == false else { throw ToggleError.couldNotToggle }
                if !confirmedDisable,
                    let confirm = element(
                        in: [sheet],
                        attribute: kAXIdentifierAttribute,
                        matching: "action-button-1"
                    )
                {
                    try press(confirm)
                    confirmedDisable = true
                }
                continue
            }

            let toggle: AXUIElement?
            let value: NSNumber?
            if let existing = cachedToggle,
                let existingValue = attribute(kAXValueAttribute, of: existing) as? NSNumber
            {
                toggle = existing
                value = existingValue
            }
            else if let found = findToggle(in: application),
                let foundValue = attribute(kAXValueAttribute, of: found) as? NSNumber
            {
                cachedToggle = found
                toggle = found
                value = foundValue
            }
            else {
                cachedToggle = nil
                toggle = nil
                value = nil
            }

            guard let toggle, let value else {
                try await Task.sleep(for: .milliseconds(200))
                continue
            }

            if let requestedState {
                if value.boolValue == requestedState { return }
            }
            else {
                requestedState = !value.boolValue
                try press(toggle)
            }
        }
        throw ToggleError.couldNotToggle
    }

    private nonisolated static func openSheet(in application: AXUIElement) -> AXUIElement? {
        guard let windows = attribute(kAXWindowsAttribute, of: application) as? [AXUIElement] else {
            return nil
        }
        for window in windows {
            if let sheets = attribute("AXSheets", of: window) as? [AXUIElement],
                let first = sheets.first
            {
                return first
            }
        }
        return element(in: windows, attribute: kAXRoleAttribute, matching: kAXSheetRole)
    }

    private nonisolated static func findToggle(in application: AXUIElement) -> AXUIElement? {
        let roots =
            (attribute(kAXWindowsAttribute, of: application) as? [AXUIElement])
            ?? [application]
        return element(
            in: roots,
            attribute: kAXIdentifierAttribute,
            matching: "AX_VIRTUAL_KEYBOARD"
        )
    }

    // MARK: - Find Settings Control
    private nonisolated static func element(
        in roots: [AXUIElement],
        attribute name: String,
        matching expectedValue: String
    ) -> AXUIElement? {
        var pending = roots
        var remaining = 500
        let batchAttributes = [name as CFString, kAXChildrenAttribute as CFString] as CFArray
        while let element = pending.popLast(), remaining > 0 {
            remaining -= 1
            var rawValues: CFArray?
            if AXUIElementCopyMultipleAttributeValues(element, batchAttributes, [], &rawValues)
                == .success,
                let values = rawValues as? [AnyObject], values.count == 2
            {
                if values[0] as? String == expectedValue { return element }
                if let children = values[1] as? [AXUIElement] {
                    pending.append(contentsOf: children)
                }
            }
            else {
                if attribute(name, of: element) as? String == expectedValue {
                    return element
                }
                if let children = attribute(kAXChildrenAttribute, of: element) as? [AXUIElement] {
                    pending.append(contentsOf: children)
                }
            }
        }
        return nil
    }

    // MARK: - Press Settings Control
    private nonisolated static func press(_ element: AXUIElement) throws {
        guard AXUIElementPerformAction(element, kAXPressAction as CFString) == .success
        else { throw ToggleError.couldNotToggle }
    }

    // MARK: - Read Accessibility Attribute
    private nonisolated static func attribute(_ name: String, of element: AXUIElement) -> CFTypeRef?
    {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success
        else { return nil }
        return value
    }

    // MARK: - Toggle Error
    private nonisolated enum ToggleError: LocalizedError, Sendable {
        case couldNotToggle

        var errorDescription: String? {
            "Toggle Accessibility Keyboard in System Settings → Accessibility → Keyboard."
        }
    }
}
