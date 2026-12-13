import AppKit
import ApplicationServices
import Observation

// MARK: - AccessibilityFocusRoute
nonisolated enum AccessibilityFocusRoute: Hashable, Sendable {
    case textElement
    case window
    case application
}

// MARK: - FocusedKeyboardTarget
struct FocusedKeyboardTarget {
    let processIdentifier: pid_t
    let applicationName: String?
    let applicationElement: AXUIElement
    let focusedTextElement: AXUIElement?
    let focusedWindow: AXUIElement?
    let route: AccessibilityFocusRoute
    var focusedElement: AXUIElement? = nil

    var targetElement: AXUIElement {
        switch route {
        case .textElement:
            focusedTextElement ?? applicationElement
        case .window:
            focusedWindow ?? applicationElement
        case .application:
            applicationElement
        }
    }

    // MARK: - Target Identity
    func hasSameElement(as other: FocusedKeyboardTarget) -> Bool {
        processIdentifier == other.processIdentifier && CFEqual(targetElement, other.targetElement)
    }

    // MARK: - Complete Focus Identity
    func hasSameFocus(as other: FocusedKeyboardTarget) -> Bool {
        guard hasSameElement(as: other),
            CFEqual(focusedElement ?? targetElement, other.focusedElement ?? other.targetElement)
        else { return false }
        return isFocusedWindow(other.focusedWindow)
    }

    // MARK: - Reported Focus
    /// Whether the focused element and window an app reports still match this target.
    func matchesFocus(element: AXUIElement?, window: () -> AXUIElement?) -> Bool {
        if let expected = focusedElement ?? focusedTextElement {
            return element.map { CFEqual($0, expected) } == true
        }
        // Apps such as Electron ones report a focused window but no focused element.
        return element == nil && isFocusedWindow(window())
    }

    private func isFocusedWindow(_ window: AXUIElement?) -> Bool {
        switch (focusedWindow, window) {
        case (nil, nil): true
        case (let lhs?, let rhs?): CFEqual(lhs, rhs)
        default: false
        }
    }
}

// MARK: - KeyboardTargetDebugSnapshot
nonisolated struct KeyboardTargetDebugSnapshot: Hashable, Sendable {
    let capturedAt: Date
    let isAuthorized: Bool
    let canSendKeystrokes: Bool
    let hasFocusedTextInput: Bool
    let route: AccessibilityFocusRoute?
    let processIdentifier: pid_t?
    let applicationName: String?
    let focusedWindow: AccessibilityElementDebugInfo?
    let focusedElement: AccessibilityElementDebugInfo?
    let focusedText: FocusedTextValue?
    let errorDescription: String?

    static var unchecked: KeyboardTargetDebugSnapshot {
        KeyboardTargetDebugSnapshot(
            capturedAt: .now,
            isAuthorized: false,
            canSendKeystrokes: false,
            hasFocusedTextInput: false,
            route: nil,
            processIdentifier: nil,
            applicationName: nil,
            focusedWindow: nil,
            focusedElement: nil,
            focusedText: nil,
            errorDescription: "Not checked"
        )
    }
}

// MARK: - AccessibilityElementDebugInfo
nonisolated struct AccessibilityElementDebugInfo: Hashable, Sendable {
    let role: String?
    let subrole: String?
    let roleDescription: String?
    let title: String?
    let isSecureTextInput: Bool
}

// MARK: - FocusedTextValue
nonisolated struct FocusedTextValue: Hashable, Sendable {
    let text: String?
    let selectedText: String?
    let selectedRange: AccessibilityTextRange?
    let numberOfCharacters: Int?

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.selectedRange == rhs.selectedRange
            && lhs.numberOfCharacters == rhs.numberOfCharacters
            && lhs.selectedText == rhs.selectedText
            && lhs.text == rhs.text
    }

    var cursorLocation: Int? {
        selectedRange?.location
    }

    // MARK: - Cursor Context
    func textBeforeCursor(limit: Int? = nil) -> String? {
        guard let text, let cursorLocation else {
            return nil
        }

        let nsText = text as NSString
        let clampedCursor = min(max(cursorLocation, 0), nsText.length)
        let start = limit.map { max(clampedCursor - $0, 0) } ?? 0
        var value = nsText.substring(with: NSRange(location: start, length: clampedCursor - start))

        if start > 0 {
            value = "..." + value
        }

        return value
    }

    func textAfterCursor(limit: Int? = nil) -> String? {
        guard let text, let cursorLocation else {
            return nil
        }

        let nsText = text as NSString
        let clampedCursor = min(max(cursorLocation, 0), nsText.length)
        let end = limit.map { min(clampedCursor + $0, nsText.length) } ?? nsText.length
        var value = nsText.substring(
            with: NSRange(location: clampedCursor, length: end - clampedCursor)
        )

        if end < nsText.length {
            value += "..."
        }

        return value
    }

    func textAroundCursor(limit: Int = 80) -> String? {
        guard let text, !text.isEmpty else {
            return text
        }

        let nsText = text as NSString
        let length = nsText.length
        let cursorLocation = min(max(cursorLocation ?? length, 0), length)
        let start = max(cursorLocation - limit, 0)
        let end = min(cursorLocation + limit, length)
        var preview = nsText.substring(with: NSRange(location: start, length: end - start))

        if start > 0 {
            preview = "..." + preview
        }

        if end < length {
            preview += "..."
        }

        return preview
    }
}

// MARK: - FocusedKeyboardContext
private struct FocusedKeyboardContext {
    let processIdentifier: pid_t
    let applicationName: String?
    let applicationElement: AXUIElement
    let focusedElement: AXUIElement?
    let focusedWindow: AXUIElement?
}

// MARK: - AccessibilityFocusError
nonisolated enum AccessibilityFocusError: Equatable, LocalizedError, Sendable {
    case accessibilityNotAuthorized
    case focusedApplicationUnavailable
    case focusedApplicationPIDUnavailable(AXError)
    case secureTextInput
    case attributeUnavailable(String, AXError)
    case invalidAttributeValue(String)

    var errorDescription: String? {
        switch self {
        case .accessibilityNotAuthorized:
            "Accessibility access is not authorized."
        case .focusedApplicationUnavailable:
            "A focused application could not be resolved."
        case .focusedApplicationPIDUnavailable:
            "The focused application's process identifier could not be resolved."
        case .secureTextInput:
            "The focused input is secure text input."
        case .attributeUnavailable(let attribute, let error):
            "Accessibility attribute \(attribute) is unavailable: \(error)."
        case .invalidAttributeValue(let attribute):
            "Accessibility attribute \(attribute) has an unexpected value."
        }
    }
}

// MARK: - AccessibilityService
@Observable
@MainActor
final class AccessibilityService {
    static let shared = AccessibilityService()

    private(set) var isAuthorized = false

    /// Bounds every Accessibility request so a busy app cannot stall the keyboard.
    private static let messagingTimeout: Float = 0.25
    /// How long to skip requests to an app after one of them timed out.
    private static let unresponsiveBackoff: Duration = .seconds(1)

    @ObservationIgnored private let systemWideElement = AXUIElementCreateSystemWide()
    @ObservationIgnored private var unresponsiveApplications: [pid_t: ContinuousClock.Instant] = [:]
    @ObservationIgnored private var applicationNames: [pid_t: String] = [:]
    @ObservationIgnored private var terminatedObserver: NSObjectProtocol?
    @ObservationIgnored private let editableTextRoles: Set<String> = [
        kAXComboBoxRole as String,
        kAXTextAreaRole as String,
        kAXTextFieldRole as String,
    ]

    // MARK: - Initialization
    private init() {
        // The default timeout is several seconds. Setting it on the system-wide
        // element applies it to every element this process messages.
        AXUIElementSetMessagingTimeout(systemWideElement, Self.messagingTimeout)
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
                self?.applicationNames.removeValue(forKey: pid)
                self?.unresponsiveApplications.removeValue(forKey: pid)
            }
        }
        refreshAuthorizationStatus()
    }

    // MARK: - Authorization
    @discardableResult
    func refreshAuthorizationStatus() -> Bool {
        let trusted = AXIsProcessTrusted()
        if isAuthorized != trusted { isAuthorized = trusted }
        return trusted
    }

    @discardableResult
    func requestAuthorization() -> Bool {
        // The value of `kAXTrustedCheckOptionPrompt`, a mutable C global Swift 6 rejects.
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary

        let trusted = AXIsProcessTrustedWithOptions(options)
        if isAuthorized != trusted { isAuthorized = trusted }
        return trusted
    }

    // MARK: - Focused Target
    func focusedKeyboardTarget() throws -> FocusedKeyboardTarget {
        guard refreshAuthorizationStatus() else {
            throw AccessibilityFocusError.accessibilityNotAuthorized
        }

        let context = try focusedKeyboardContext()

        if let focusedElement = context.focusedElement {
            let attrs = copyAttributes(
                [
                    kAXSubroleAttribute as CFString,
                    kAXRoleAttribute as CFString,
                    "AXEditableAncestor" as CFString,
                ],
                from: focusedElement
            )
            if (attrs[0] as? String) == kAXSecureTextFieldSubrole as String {
                throw AccessibilityFocusError.secureTextInput
            }
            let textElement: AXUIElement?
            if let role = attrs[1] as? String, editableTextRoles.contains(role) {
                textElement = focusedElement
            }
            else if let candidate = Self.axElement(from: attrs[2]) {
                textElement = isEditableTextElement(candidate) ? candidate : nil
            }
            else {
                textElement = nil
            }

            if let textElement {
                return FocusedKeyboardTarget(
                    processIdentifier: context.processIdentifier,
                    applicationName: context.applicationName,
                    applicationElement: context.applicationElement,
                    focusedTextElement: textElement,
                    focusedWindow: context.focusedWindow,
                    route: .textElement,
                    focusedElement: CFEqual(textElement, focusedElement) ? nil : focusedElement
                )
            }
        }

        if let focusedWindow = context.focusedWindow {
            return FocusedKeyboardTarget(
                processIdentifier: context.processIdentifier,
                applicationName: context.applicationName,
                applicationElement: context.applicationElement,
                focusedTextElement: nil,
                focusedWindow: focusedWindow,
                route: .window,
                focusedElement: context.focusedElement
            )
        }

        return FocusedKeyboardTarget(
            processIdentifier: context.processIdentifier,
            applicationName: context.applicationName,
            applicationElement: context.applicationElement,
            focusedTextElement: nil,
            focusedWindow: nil,
            route: .application,
            focusedElement: context.focusedElement
        )
    }

    func keyboardTargetDebugSnapshot() -> KeyboardTargetDebugSnapshot {
        let capturedAt = Date.now

        guard refreshAuthorizationStatus() else {
            return KeyboardTargetDebugSnapshot(
                capturedAt: capturedAt,
                isAuthorized: false,
                canSendKeystrokes: false,
                hasFocusedTextInput: false,
                route: nil,
                processIdentifier: nil,
                applicationName: nil,
                focusedWindow: nil,
                focusedElement: nil,
                focusedText: nil,
                errorDescription: AccessibilityFocusError.accessibilityNotAuthorized
                    .localizedDescription
            )
        }

        do {
            let context = try focusedKeyboardContext()
            let focusedDebug = context.focusedElement.map(debugElementDetails(for:))
            let focusedElement = focusedDebug?.info
            let focusedWindow = context.focusedWindow.map { debugElementDetails(for: $0).info }
            let textElement: AXUIElement?
            if let element = context.focusedElement, let focusedDebug {
                if let role = focusedDebug.info.role, editableTextRoles.contains(role) {
                    textElement = element
                }
                else if let ancestor = focusedDebug.editableAncestor,
                    isEditableTextElement(ancestor)
                {
                    textElement = ancestor
                }
                else {
                    textElement = nil
                }
            }
            else {
                textElement = nil
            }
            let route: AccessibilityFocusRoute =
                if textElement != nil {
                    .textElement
                }
                else if context.focusedWindow != nil {
                    .window
                }
                else {
                    .application
                }
            let isSecureTextInput = focusedElement?.isSecureTextInput == true
            let hasFocusedTextInput = route == .textElement && !isSecureTextInput

            return KeyboardTargetDebugSnapshot(
                capturedAt: capturedAt,
                isAuthorized: true,
                canSendKeystrokes: !isSecureTextInput,
                hasFocusedTextInput: hasFocusedTextInput,
                route: isSecureTextInput ? nil : route,
                processIdentifier: context.processIdentifier,
                applicationName: context.applicationName,
                focusedWindow: focusedWindow,
                focusedElement: focusedElement,
                focusedText: (!isSecureTextInput ? textElement : nil).map {
                    textValue(for: $0, includesText: true, includesCharacterCount: true)
                },
                errorDescription: isSecureTextInput
                    ? AccessibilityFocusError.secureTextInput.localizedDescription
                    : nil
            )
        }
        catch {
            return KeyboardTargetDebugSnapshot(
                capturedAt: capturedAt,
                isAuthorized: true,
                canSendKeystrokes: false,
                hasFocusedTextInput: false,
                route: nil,
                processIdentifier: nil,
                applicationName: nil,
                focusedWindow: nil,
                focusedElement: nil,
                focusedText: nil,
                errorDescription: error.localizedDescription
            )
        }
    }

    // MARK: - Prediction Eligibility
    func predictionSnapshot(
        for target: FocusedKeyboardTarget,
        language: String
    ) -> PredictionContextSnapshot {
        guard target.processIdentifier != ProcessInfo.processInfo.processIdentifier
        else { return .ineligible }
        guard let element = target.focusedTextElement else {
            return .unreadable(target, selection: nil)
        }
        var settable = DarwinBoolean(false)
        let result = request(element) {
            AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &settable)
        }
        let isValueSettable = result == .success && settable.boolValue
        let snapshot = PredictionContextSnapshot(
            target: target,
            value: textValue(
                for: element,
                includesText: isValueSettable,
                includesCharacterCount: false
            ),
            language: language,
            isValueSettable: isValueSettable,
            textForRange: { self.string(for: $0, in: element) }
        )
        if case .ineligible = snapshot { return .ineligible }
        // Text reads are not atomic. Reject them if focus moved in the meantime.
        return isFocused(on: target) ? snapshot : .ineligible
    }

    // MARK: - Focus Revalidation
    /// Confirms focus stayed on the target with two requests instead of resolving it again.
    /// Apps that report no focused element batch the focused window into the same request.
    func isFocused(on target: FocusedKeyboardTarget) -> Bool {
        guard let application = try? focusedApplicationElement(),
            (try? processIdentifier(for: application)) == target.processIdentifier
        else { return false }
        if target.focusedElement != nil || target.focusedTextElement != nil {
            let focusedElement: AXUIElement? = try? copyAttribute(
                kAXFocusedUIElementAttribute as CFString,
                from: application
            )
            return target.matchesFocus(element: focusedElement) { nil }
        }
        let attrs = copyAttributes(
            [kAXFocusedUIElementAttribute as CFString, kAXFocusedWindowAttribute as CFString],
            from: application
        )
        let focusedElement = Self.axElement(from: attrs[0])
        let focusedWindow = Self.axElement(from: attrs[1])
        return target.matchesFocus(element: focusedElement) { focusedWindow }
    }

    // MARK: - Accessibility Helpers
    private func focusedKeyboardContext() throws -> FocusedKeyboardContext {
        let applicationElement = try focusedApplicationElement()
        let processIdentifier = try processIdentifier(for: applicationElement)
        let applicationName = cachedApplicationName(for: processIdentifier)
        let attrs = copyAttributes(
            [kAXFocusedUIElementAttribute as CFString, kAXFocusedWindowAttribute as CFString],
            from: applicationElement
        )
        let focusedElement = Self.axElement(from: attrs[0])
        let focusedWindow = Self.axElement(from: attrs[1])

        return FocusedKeyboardContext(
            processIdentifier: processIdentifier,
            applicationName: applicationName,
            applicationElement: applicationElement,
            focusedElement: focusedElement,
            focusedWindow: focusedWindow
        )
    }

    private func cachedApplicationName(for processIdentifier: pid_t) -> String? {
        if let cached = applicationNames[processIdentifier] { return cached }
        guard let name = NSRunningApplication(processIdentifier: processIdentifier)?.localizedName
        else { return nil }
        applicationNames[processIdentifier] = name
        return name
    }

    private nonisolated static func axElement(from raw: AnyObject?) -> AXUIElement? {
        guard let raw, CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        return unsafeDowncast(raw, to: AXUIElement.self)
    }

    private nonisolated static func cfRange(from raw: AnyObject?) -> CFRange? {
        guard let raw, CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        let axValue = unsafeDowncast(raw, to: AXValue.self)
        var range = CFRange()
        guard AXValueGetValue(axValue, .cfRange, &range) else { return nil }
        return range
    }

    private func copyAttributes(
        _ attributes: [CFString],
        from element: AXUIElement
    ) -> [AnyObject?] {
        var rawValues: CFArray?
        let cfAttributes = attributes as CFArray
        let result = request(element) {
            AXUIElementCopyMultipleAttributeValues(element, cfAttributes, [], &rawValues)
        }
        guard result == .success, let array = rawValues as? [AnyObject],
            array.count == attributes.count
        else {
            return [AnyObject?](repeating: nil, count: attributes.count)
        }
        return array.map { value in
            if CFGetTypeID(value) == AXValueGetTypeID() {
                let axVal = unsafeDowncast(value, to: AXValue.self)
                if AXValueGetType(axVal) == .axError { return nil }
            }
            return value
        }
    }

    private func focusedApplicationElement() throws -> AXUIElement {
        if let focusedApplication: AXUIElement = try? copyAttribute(
            kAXFocusedApplicationAttribute as CFString,
            from: systemWideElement
        ) {
            return focusedApplication
        }

        guard let frontmostApplication = NSWorkspace.shared.frontmostApplication else {
            throw AccessibilityFocusError.focusedApplicationUnavailable
        }

        return AXUIElementCreateApplication(frontmostApplication.processIdentifier)
    }

    private func processIdentifier(for element: AXUIElement) throws -> pid_t {
        var processIdentifier = pid_t()
        let result = AXUIElementGetPid(element, &processIdentifier)

        guard result == .success else {
            throw AccessibilityFocusError.focusedApplicationPIDUnavailable(result)
        }

        return processIdentifier
    }

    private func copyAttribute<Value>(
        _ attribute: CFString,
        from element: AXUIElement
    ) throws -> Value {
        var rawValue: AnyObject?
        let result = request(element) {
            AXUIElementCopyAttributeValue(element, attribute, &rawValue)
        }
        let attributeName = attribute as String

        guard result == .success else {
            throw AccessibilityFocusError.attributeUnavailable(attributeName, result)
        }

        guard let value = rawValue as? Value else {
            throw AccessibilityFocusError.invalidAttributeValue(attributeName)
        }

        return value
    }

    private func stringAttribute(_ attribute: CFString, from element: AXUIElement) -> String? {
        let value: String? = try? copyAttribute(attribute, from: element)

        return value
    }

    private func integerAttribute(_ attribute: CFString, from element: AXUIElement) -> Int? {
        let number: NSNumber? = try? copyAttribute(attribute, from: element)

        return number?.intValue
    }

    // MARK: - Range-Based Accessibility Text
    private func string(for range: AccessibilityTextRange, in element: AXUIElement) -> String? {
        var range = CFRange(location: range.location, length: range.length)
        guard let parameter = AXValueCreate(.cfRange, &range) else { return nil }
        var value: CFTypeRef?
        let result = request(element) {
            AXUIElementCopyParameterizedAttributeValue(
                element,
                kAXStringForRangeParameterizedAttribute as CFString,
                parameter,
                &value
            )
        }
        guard result == .success else { return nil }
        return value as? String
    }

    private func rangeAttribute(_ attribute: CFString, from element: AXUIElement) -> CFRange? {
        let value: AXValue? = try? copyAttribute(attribute, from: element)
        var range = CFRange()

        guard let value, AXValueGetValue(value, .cfRange, &range) else {
            return nil
        }

        return range
    }

    // MARK: - Unresponsive Applications
    /// Sends one request, skipping apps that recently timed out. A hung app would
    /// otherwise cost the full timeout for every request in a capture.
    private func request(_ element: AXUIElement, _ body: () -> AXError) -> AXError {
        var processIdentifier = pid_t()
        guard AXUIElementGetPid(element, &processIdentifier) == .success else { return body() }
        if let retry = unresponsiveApplications[processIdentifier] {
            guard ContinuousClock.now >= retry else { return .cannotComplete }
            unresponsiveApplications[processIdentifier] = nil
        }
        let result = body()
        if result == .cannotComplete {
            unresponsiveApplications[processIdentifier] = .now + Self.unresponsiveBackoff
        }
        return result
    }

    // MARK: - Editable Text
    /// Returns the element holding the focused editable text. Web editors can focus a
    /// node nested inside the editable root, which they expose as its ancestor.
    private func editableTextElement(for element: AXUIElement) -> AXUIElement? {
        if isEditableTextElement(element) { return element }
        guard
            let ancestor: AXUIElement = try? copyAttribute(
                "AXEditableAncestor" as CFString,
                from: element
            ),
            isEditableTextElement(ancestor)
        else { return nil }
        return ancestor
    }

    private func isEditableTextElement(_ element: AXUIElement) -> Bool {
        guard let role = stringAttribute(kAXRoleAttribute as CFString, from: element) else {
            return false
        }

        return editableTextRoles.contains(role)
    }

    private func isSecureTextInput(_ element: AXUIElement) -> Bool {
        stringAttribute(kAXSubroleAttribute as CFString, from: element) == kAXSecureTextFieldSubrole
            as String
    }

    private func debugElementDetails(for element: AXUIElement) -> (
        info: AccessibilityElementDebugInfo,
        editableAncestor: AXUIElement?
    ) {
        let attrs = copyAttributes(
            [
                kAXRoleAttribute as CFString,
                kAXSubroleAttribute as CFString,
                kAXRoleDescriptionAttribute as CFString,
                kAXTitleAttribute as CFString,
                "AXEditableAncestor" as CFString,
            ],
            from: element
        )
        let subrole = attrs[1] as? String
        return (
            info: AccessibilityElementDebugInfo(
                role: attrs[0] as? String,
                subrole: subrole,
                roleDescription: attrs[2] as? String,
                title: attrs[3] as? String,
                isSecureTextInput: subrole == kAXSecureTextFieldSubrole as String
            ),
            editableAncestor: Self.axElement(from: attrs[4])
        )
    }

    private func textValue(
        for element: AXUIElement,
        includesText: Bool = true,
        includesCharacterCount: Bool = true
    ) -> FocusedTextValue {
        let attributes: [CFString]
        if includesText && includesCharacterCount {
            attributes = [
                kAXSelectedTextRangeAttribute as CFString,
                kAXSelectedTextAttribute as CFString,
                kAXValueAttribute as CFString,
                kAXNumberOfCharactersAttribute as CFString,
            ]
        }
        else if includesText {
            attributes = [
                kAXSelectedTextRangeAttribute as CFString,
                kAXSelectedTextAttribute as CFString,
                kAXValueAttribute as CFString,
            ]
        }
        else {
            attributes = [
                kAXSelectedTextRangeAttribute as CFString,
                kAXSelectedTextAttribute as CFString,
            ]
        }
        let attrs = copyAttributes(attributes, from: element)
        let selectedRange = Self.cfRange(from: attrs[0])
        let selectedText = attrs[1] as? String
        let text = includesText ? (attrs[2] as? String) : nil
        let numberOfCharacters =
            (includesText && includesCharacterCount) ? (attrs[3] as? NSNumber)?.intValue : nil

        return FocusedTextValue(
            text: text,
            selectedText: selectedText?.isEmpty == false ? selectedText : nil,
            selectedRange: selectedRange.map {
                AccessibilityTextRange(location: max(0, $0.location), length: max(0, $0.length))
            },
            numberOfCharacters: numberOfCharacters
        )
    }

}
