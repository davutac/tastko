import XCTest

// MARK: - Built-in Keyboard
final class BuiltInKeyboardTests: XCTestCase {
    // MARK: - Fresh Install
    @MainActor
    func testSwitchLayoutsWithoutPanelEditor() throws {
        let app = try keyboardApplication()
        app.launch()
        defer { app.terminate() }

        let standard = app.menuButtons["Standard"]
        XCTAssertTrue(standard.waitForExistence(timeout: 5))
        let space = app.buttons["Space"]
        XCTAssertTrue(space.waitForExistence(timeout: 3))
        let standardHeight = space.frame.height
        attachKeyboard(app, name: "Standard")

        standard.click()
        let largeKeys = app.menuItems["Large Keys"]
        XCTAssertTrue(largeKeys.waitForExistence(timeout: 3))
        largeKeys.click()
        XCTAssertTrue(app.menuButtons["Large Keys"].waitForExistence(timeout: 3))
        XCTAssertGreaterThan(space.frame.height, standardHeight)
        attachKeyboard(app, name: "Large Keys")

        app.terminate()
        app.launch()
        XCTAssertTrue(app.menuButtons["Large Keys"].waitForExistence(timeout: 5))
    }

    // MARK: - Compact Keyboard
    @MainActor
    func testMinimumWidthKeepsKeyboardControlsInBounds() throws {
        let app = try keyboardApplication()
        app.launchArguments += ["-floatingWindowMinimumScale", "0.25"]
        app.launch()
        defer { app.terminate() }

        let layout = app.menuButtons["Standard"]
        XCTAssertTrue(layout.waitForExistence(timeout: 5))
        let panel = app.dialogs.firstMatch
        let corner = panel.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1))
            .withOffset(CGVector(dx: -4, dy: -4))
        // Drag past the minimum so AppKit clamps the panel to the configured scale.
        let target = panel.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0))
            .withOffset(CGVector(dx: 96, dy: 106))
        corner.click(forDuration: 0.1, thenDragTo: target)

        let bounds = panel.frame.insetBy(dx: -1, dy: -1)
        XCTAssertLessThan(bounds.width, 200)
        for control in [
            app.buttons["Close"], app.buttons["Minimize"], layout,
            app.descendants(matching: .any)["toggle-swipe-typing"],
            app.buttons["toggle-system-accessibility-keyboard"],
            app.buttons["accessibility-status"], app.buttons["keyboard-language"],
            app.buttons["function-toolbar-toggle"], app.buttons["Escape"],
            app.buttons["Right Arrow"],
        ] {
            XCTAssertTrue(
                bounds.contains(control.frame),
                "\(control.label) falls outside the panel"
            )
        }
    }

    // MARK: - Layout Screenshot
    @MainActor
    private func attachKeyboard(_ app: XCUIApplication, name: String) {
        let panel = app.dialogs.firstMatch
        let attachment = XCTAttachment(screenshot: panel.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
