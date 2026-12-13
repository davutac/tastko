import AppKit
import Carbon
import XCTest

// MARK: - Keyboard Delivery
final class KeyboardDeliveryTests: XCTestCase {
    private enum Layout {
        case input, accents, dwell
    }

    // MARK: - Default Right-Click
    @MainActor
    func testRightClickAddsShiftOnlyToTheClickedKeyByDefault() throws {
        let keyboard = try launchKeyboard()
        defer { keyboard.terminate() }
        let shift = keyboard.buttons["Left Shift"]
        XCTAssertTrue(shift.waitForExistence(timeout: 5))
        let letter = keyboard.buttons.matching(NSPredicate(format: "label ==[c] 'a'")).firstMatch
        try XCTSkipUnless(
            keyboard.buttons["Accessibility access authorized"].exists && letter.exists,
            "The field test requires Accessibility access and a layout with A."
        )
        let receiver = try launchReceiver()
        defer { receiver.terminate() }
        let field = receiver.textFields.firstMatch

        try click(letter, whileUsing: receiver, gesture: .right)
        try expectEvents("down 0 20000, up 0 20000", in: receiver)
        XCTAssertEqual(field.value as? String, "A")
        XCTAssertFalse(shift.isSelected)
        try click(letter, whileUsing: receiver)
        try expectEvents("down 0, up 0", in: receiver)
        XCTAssertEqual(field.value as? String, "Aa")

        try click(keyboard.buttons["Left Arrow"], whileUsing: receiver, gesture: .right)
        try expectEvents("down 123 20000, up 123 20000", in: receiver)
        XCTAssertFalse(shift.isSelected)
    }

    // MARK: - Modifier State Across Launches
    @MainActor
    func testCapitalizationAndArrowsDoNotLeaveShiftOrFnHeldAfterRelaunch() throws {
        let keyboard = try launchKeyboard(onMouseUp: true, writing: true)
        defer { keyboard.terminate() }
        let shift = keyboard.buttons["Left Shift"]
        XCTAssertTrue(shift.waitForExistence(timeout: 5))
        let letter = keyboard.buttons.matching(NSPredicate(format: "label ==[c] 'a'")).firstMatch
        try XCTSkipUnless(
            keyboard.buttons["Accessibility access authorized"].exists && letter.exists,
            "The field test requires Accessibility access and a layout with A."
        )
        let receiver = try launchReceiver()
        defer { receiver.terminate() }
        try click(letter, whileUsing: receiver)
        XCTAssertEqual(receiver.textFields.firstMatch.value as? String, "A")

        keyboard.terminate()
        keyboard.launch()
        XCTAssertTrue(shift.waitForExistence(timeout: 5))
        XCTAssertFalse(shift.isSelected)
        receiver.activate()
        try click(keyboard.buttons["Left Arrow"], whileUsing: receiver)
        try expectEvents("down 123, up 123", in: receiver)
        keyboard.terminate()
        keyboard.launch()
        XCTAssertTrue(shift.waitForExistence(timeout: 5))
        XCTAssertFalse(keyboard.buttons["Function"].isSelected)
    }

    // MARK: - Nonactivating Input
    @MainActor
    func testModifiersAndMacrosReachTheSameFocusedField() throws {
        let keyboard = try launchKeyboard()
        defer { keyboard.terminate() }
        let shift = keyboard.buttons["Left Shift"]
        XCTAssertTrue(shift.waitForExistence(timeout: 5))
        XCTAssertTrue(keyboard.buttons["Macro"].exists)
        try XCTSkipUnless(
            keyboard.buttons["Accessibility access authorized"].exists,
            "The Debug build needs Accessibility access to test real keyboard delivery."
        )
        let letter = keyboard.buttons.matching(NSPredicate(format: "label ==[c] 'a'")).firstMatch
        try XCTSkipUnless(letter.exists, "This test needs a layout with A at virtual key code 0.")
        let receiver = try launchReceiver()
        defer { receiver.terminate() }
        let field = receiver.textFields.firstMatch
        try click(shift, whileUsing: receiver)
        XCTAssertTrue(shift.isSelected)
        try click(letter, whileUsing: receiver)
        try expectEvents("down 0 20000, up 0 20000, flags 56", in: receiver)
        XCTAssertEqual(field.value as? String, "A")
        XCTAssertFalse(shift.isSelected)
        try click(letter, whileUsing: receiver)
        try expectEvents("flags 56, down 0, up 0", in: receiver)
        XCTAssertEqual(field.value as? String, "Aa")
        try click(keyboard.buttons["Macro"], whileUsing: receiver)
        try expectEvents("up 49, up 0 20000", in: receiver)
        XCTAssertEqual(field.value as? String, "Aaß A!")
        try click(keyboard.buttons["Function"], whileUsing: receiver)
        try click(keyboard.buttons["Home"], whileUsing: receiver)
        try expectEvents("down 115, up 115", in: receiver)
        XCTAssertFalse(keyboard.buttons["Function"].isSelected)

        try click(keyboard.buttons["Left Command"], whileUsing: receiver)
        try click(letter, whileUsing: receiver)
        try expectEvents("down 0 100000, up 0 100000", in: receiver)
        XCTAssertFalse(keyboard.buttons["Left Command"].isSelected)

        try click(shift, whileUsing: receiver)
        try requireFocus(receiver)
        field.typeKey("a", modifierFlags: [])
        try requireFocus(receiver)
        try expectEvents("down 0 20000, up 0 20000, flags 56", in: receiver)
        XCTAssertFalse(shift.isSelected)
        let content = try XCTUnwrap(field.value as? String)
        XCTAssertEqual(content.filter { $0 == "A" }.count, 3, content)

        let delay = NSEvent.keyRepeatDelay
        let interval = NSEvent.keyRepeatInterval
        if (0.01...2).contains(delay), (0.001...0.5).contains(interval) {
            try click(
                keyboard.buttons["Left Arrow"],
                whileUsing: receiver,
                gesture: .hold(delay + 2 * interval + 0.1)
            )
            try expectEvents("repeat 123, up 123", in: receiver)
            // End the drag with an ordinary chord in the same field. This also
            // catches any repeat that leaks into the next selection.
            try click(shift, whileUsing: receiver)
            XCTAssertTrue(shift.isSelected)
            try click(letter, whileUsing: receiver)
            try expectEvents(
                "up 123, flags 56 20000, down 0 20000, up 0 20000, flags 56",
                in: receiver
            )
            let edited = try XCTUnwrap(field.value as? String)
            XCTAssertEqual(edited.filter { $0 == "A" }.count, 4, edited)
            XCTAssertFalse(shift.isSelected)
        }
    }

    // MARK: - Outside Clicks and Modifier Locks
    @MainActor
    func testOneShotClickAndLockedShiftReachTheReceiver() throws {
        let keyboard = try launchKeyboard()
        defer { keyboard.terminate() }
        let shift = keyboard.buttons["Left Shift"]
        XCTAssertTrue(shift.waitForExistence(timeout: 5))
        let letter = keyboard.buttons.matching(NSPredicate(format: "label ==[c] 'a'")).firstMatch
        try XCTSkipUnless(
            keyboard.buttons["Accessibility access authorized"].exists && letter.exists,
            "The field test requires Accessibility access and a layout with A."
        )
        let receiver = try launchReceiver()
        defer { receiver.terminate() }
        let field = receiver.textFields.firstMatch

        try click(shift, whileUsing: receiver)
        XCTAssertTrue(shift.isSelected)
        try requireFocus(receiver)
        field.click()
        try expectEvents("click 20000, release 20000, flags 56", in: receiver)
        XCTAssertFalse(shift.isSelected)

        try click(shift, whileUsing: receiver, gesture: .double)
        XCTAssertEqual(shift.value as? String, "Locked")
        for expected in ["A", "AA"] {
            try click(letter, whileUsing: receiver)
            XCTAssertEqual(field.value as? String, expected)
            XCTAssertEqual(shift.value as? String, "Locked")
        }
        try click(shift, whileUsing: receiver)
        XCTAssertFalse(shift.isSelected)
        try click(letter, whileUsing: receiver)
        XCTAssertEqual(field.value as? String, "AAa")
    }

    // MARK: - Dead Key Composition
    @MainActor
    func testDeadKeyPreviewMatchesComposedText() throws {
        let keyboard = try launchKeyboard(layout: .accents)
        defer { keyboard.terminate() }
        let option = keyboard.buttons["Left Option"]
        XCTAssertTrue(option.waitForExistence(timeout: 5))
        try XCTSkipUnless(
            keyboard.buttons["Accessibility access authorized"].exists,
            "The Debug build needs Accessibility access to test real keyboard delivery."
        )
        let receiver = try launchReceiver()
        defer { receiver.terminate() }
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
            let rawID = TISGetInputSourceProperty(source, kTISPropertyInputSourceID)
        else { throw XCTSkip("No keyboard input source.") }
        let sourceID = Unmanaged<CFString>.fromOpaque(rawID).takeUnretainedValue() as String
        let letter = keyboard.buttons["input-test::INPUT::1"]
        let accent: XCUIElement
        switch sourceID {
        case "com.apple.keylayout.US", "com.apple.keylayout.ABC":
            try click(option, whileUsing: receiver)
            XCTAssertTrue(option.isSelected)
            accent = letter
        case "com.apple.keylayout.German":
            accent = keyboard.buttons["input-test::INPUT::2"]
        default:
            throw XCTSkip("This test needs a U.S., ABC or German acute-accent layout.")
        }
        XCTAssertTrue(accent.label.contains("accent dead key"), accent.label)
        try click(accent, whileUsing: receiver)
        XCTAssertFalse(option.isSelected)
        XCTAssertEqual(letter.label, "é")
        try click(letter, whileUsing: receiver)
        XCTAssertEqual(receiver.textFields.firstMatch.value as? String, "é")
        XCTAssertEqual(letter.label, "e")
    }

    // MARK: - Writing Assistance
    @MainActor
    func testMouseUpWritingOptionsApplyAtTheFocusedInsertionPoint() throws {
        let keyboard = try launchKeyboard(onMouseUp: true, writing: true)
        defer { keyboard.terminate() }
        XCTAssertTrue(keyboard.buttons["Macro"].waitForExistence(timeout: 5))
        let letter = keyboard.buttons.matching(NSPredicate(format: "label ==[c] 'a'")).firstMatch
        let period = keyboard.buttons["."]
        try XCTSkipUnless(
            keyboard.buttons["Accessibility access authorized"].exists && letter.exists
                && period.exists,
            "The field test requires Accessibility access and a layout with A and period."
        )
        let receiver = try launchReceiver()
        defer { receiver.terminate() }
        for key in [letter, letter, period, letter] {
            try click(key, whileUsing: receiver)
        }
        let value = try XCTUnwrap(receiver.textFields.firstMatch.value as? String)
        XCTAssertEqual(value, "Aa. A")
    }

    // MARK: - Dwell
    @MainActor
    func testDwellingSelectsOnceAndRequiresLeavingTheKeyToSelectAgain() async throws {
        // This profile contains only Shift, so dwell can’t type into another app.
        let keyboard = try launchKeyboard(layout: .dwell)
        defer { keyboard.terminate() }
        let shift = keyboard.buttons["Left Shift"]
        XCTAssertTrue(shift.waitForExistence(timeout: 5))
        let away = keyboard.menuButtons["Input Test"]
        away.hover()
        if shift.isSelected {
            shift.click()
            away.hover()
        }
        shift.hover()
        XCTAssertTrue(shift.wait(for: \.isSelected, toEqual: true, timeout: 3))
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertEqual(shift.value as? String, "Selected")
        away.hover()
        shift.hover()
        XCTAssertTrue(shift.wait(for: \.isSelected, toEqual: false, timeout: 3))
    }

    // MARK: - Test Keyboard
    @MainActor private func launchKeyboard(
        layout: Layout = .input,
        onMouseUp: Bool = false,
        writing: Bool = false
    ) throws -> XCUIApplication {
        continueAfterFailure = false
        let keyboard = try keyboardApplication(dwell: layout == .dwell) {
            try self.installProfile(in: $0, layout: layout)
        }
        let writingOption = writing ? "on" : "off"
        keyboard.launchArguments += [
            "-keyActivation", onMouseUp ? "mouseUp" : "mouseDown",
            "-sentenceCapitalization", writingOption, "-punctuationSpacing", writingOption,
            "-textPredictionEnabled", "NO", "-keyDwellDuration", "0.5",
        ]
        keyboard.launch()
        return keyboard
    }

    // MARK: - Focused Receiver
    @MainActor private func launchReceiver() throws -> XCUIApplication {
        let receiverURL = Bundle.main.bundleURL.deletingLastPathComponent()
            .appending(path: "TastkoTestReceiver.app")
        let receiver = XCUIApplication(url: receiverURL)
        receiver.launch()
        let field = receiver.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.click()
        try requireFocus(receiver)
        return receiver
    }

    // MARK: - Asynchronous Event Delivery
    @MainActor private func expectEvents(_ sequence: String, in receiver: XCUIApplication) throws {
        let matches = receiver.staticTexts.matching(
            NSPredicate(format: "value CONTAINS %@", sequence)
        )
        if !matches.firstMatch.waitForExistence(timeout: 3) {
            let actual =
                try XCTUnwrap(receiver.staticTexts.firstMatch.value as? String)
                + " field=\(receiver.textFields.firstMatch.value ?? "<nil>")"
            XCTFail("Missing \(sequence) in \(actual)")
        }
    }

    // MARK: - Pointer Gesture
    private enum Gesture {
        case single, double, right
        case hold(TimeInterval)
    }

    // MARK: - Nonactivating Pointer Click
    /// XCTest activates the owner of the click's coordinate. Use the receiver
    /// as the origin so clicking Tastko behaves like a real floating panel click.
    @MainActor private func click(
        _ key: XCUIElement,
        whileUsing receiver: XCUIApplication,
        gesture: Gesture = .single
    ) throws {
        XCTAssertTrue(key.exists)
        let frame = key.frame
        let origin = receiver.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
        let point = origin.screenPoint
        let location = origin.withOffset(
            CGVector(dx: frame.midX - point.x, dy: frame.midY - point.y)
        )
        try requireFocus(receiver)
        switch gesture {
        case .single: location.click()
        case .double: location.doubleClick()
        case .right: location.rightClick()
        case .hold(let duration):
            location.click(
                forDuration: duration,
                thenDragTo: location.withOffset(CGVector(dx: 1, dy: 0))
            )
        }
        try requireFocus(receiver)
    }

    // MARK: - Receiver Focus
    @MainActor private func requireFocus(_ receiver: XCUIApplication) throws {
        guard receiver.state == .runningForeground,
            NSWorkspace.shared.frontmostApplication?.bundleIdentifier
                == "com.davutcaliskan.TastkoTestReceiver"
        else { throw XCTSkip("The disposable app lost focus.") }
    }

    // MARK: - Panel Editor Fixture
    private func installProfile(in home: URL, layout: Layout) throws {
        let contents = home.appending(
            path: "Library/Application Support/com.apple.AssistiveControl/Test.ascconfig/Contents"
        )
        let resources = contents.appending(path: "Resources")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        let info = [
            "ASCConfigurationIdentifier": "input-test", "ASCConfigurationDisplayName": "Input Test",
        ]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appending(path: "Info.plist"))

        // MARK: - Recorded Keys
        func key(_ code: Int, shift: Bool = false) -> [String: Any] {
            [
                "ActionType": "ActionPressKeyCode",
                "ActionParam": ["MacKeyCode": code, "Modifiers": shift ? 0x20000 : 0],
            ]
        }

        // MARK: - Literal Text
        func text(_ literal: String) -> [String: Any] {
            ["ActionType": "ActionPressKeyCharSequence", "ActionParam": ["CharString": literal]]
        }

        let recordings =
            switch layout {
            case .dwell: [[key(56)]]
            case .accents: [[key(58)], [key(14)], [key(24)]]
            case .input:
                [
                    [key(56)], [key(0)], [text("ß"), key(49), key(0, shift: true), text("!")],
                    [key(63)], [key(123)], [key(55)], [key(47)],
                ]
            }
        let buttons: [[String: Any]] = recordings.enumerated().map { index, events in
            [
                "ID": String(index), "PanelObjectType": "Button",
                "Rect": "{{\(index * 100), 0}, {96, 72}}",
                "DisplayText": layout == .input && index == 2 ? "Macro" : "",
                "Actions": [
                    ["ActionType": "ActionPerformKeyMacro", "ActionParam": ["Events": events]]
                ],
            ]
        }
        let definitions: [String: Any] = [
            "Panels": [
                "INPUT": [
                    "Name": "Input Test", "Rect": "{{0, 0}, {\(recordings.count * 100 - 4), 72}}",
                    "ShowPanelLocationString": "DefaultHomePanel", "PanelObjects": buttons,
                ]
            ]
        ]
        try PropertyListSerialization.data(fromPropertyList: definitions, format: .xml, options: 0)
            .write(to: resources.appending(path: "PanelDefinitions.plist"))
    }
}
