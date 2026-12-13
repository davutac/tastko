import XCTest

final class TastkoUITests: XCTestCase {
    // MARK: - Fitted Keyboard Window
    @MainActor
    func testToolbarWindowFitsAfterTogglesAndResize() throws {
        let app = try keyboardApplication(lockScreen: true)
        app.launch()
        defer { app.terminate() }
        let toggle = app.buttons["function-toolbar-toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        let panel = app.descendants(matching: .dialog).firstMatch
        XCTAssertTrue(panel.exists)
        let close = app.buttons["Close"]
        let initialFrame = panel.frame
        let initiallyShown = toggle.value as? String == "Shown"

        // MARK: - Titlebar Alignment
        func assertTitlebarFits() {
            // The Close button is centered in the 32-point titlebar, with padding above it.
            XCTAssertEqual(close.frame.midY - panel.frame.minY, 16, accuracy: 1)
            XCTAssertEqual(app.buttons.matching(identifier: "function-toolbar-toggle").count, 1)
        }

        for _ in 0..<3 {
            toggle.click()
            Thread.sleep(forTimeInterval: 0.35)
            assertTitlebarFits()
            toggle.click()
            Thread.sleep(forTimeInterval: 0.35)
            assertTitlebarFits()
            XCTAssertEqual(panel.frame.minX, initialFrame.minX, accuracy: 1)
            XCTAssertEqual(panel.frame.maxY, initialFrame.maxY, accuracy: 1)
            XCTAssertEqual(panel.frame.width, initialFrame.width, accuracy: 1)
            XCTAssertEqual(panel.frame.height, initialFrame.height, accuracy: 1)
        }

        for _ in 0..<2 {
            let before = panel.frame
            let corner = panel.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1))
                .withOffset(CGVector(dx: -4, dy: -4))
            corner.click(
                forDuration: 0.1,
                thenDragTo: corner.withOffset(CGVector(dx: 100, dy: 180))
            )
            Thread.sleep(forTimeInterval: 0.35)
            assertTitlebarFits()
            XCTAssertGreaterThan(panel.frame.width, before.width)
            XCTAssertEqual(
                panel.frame.height,
                73 + (before.height - 73) * panel.frame.width / before.width,
                accuracy: 2
            )
            let resizedCorner = panel.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1))
                .withOffset(CGVector(dx: -4, dy: -4))
            resizedCorner.click(
                forDuration: 0.1,
                thenDragTo: resizedCorner.withOffset(
                    CGVector(
                        dx: before.width - panel.frame.width,
                        dy: before.height - panel.frame.height
                    )
                )
            )
            Thread.sleep(forTimeInterval: 0.35)
            assertTitlebarFits()
            toggle.click()
            Thread.sleep(forTimeInterval: 0.35)
        }
        XCTAssertEqual(toggle.value as? String == "Shown", initiallyShown)
        let screenshot = XCTAttachment(screenshot: panel.screenshot())
        screenshot.name = "Fitted keyboard after toolbar toggles and manual resize"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testLaunch() throws {
        let app = try keyboardApplication()
        app.launch()
        app.terminate()
    }

    @MainActor
    func testCollapseAndExpand() throws {
        let app = try keyboardApplication()
        app.launch()
        defer { app.terminate() }

        let minimizeButton = app.buttons["Minimize"]
        XCTAssertTrue(minimizeButton.waitForExistence(timeout: 5))
        minimizeButton.click()

        let expandButton = app.buttons["Expand"]
        XCTAssertTrue(expandButton.waitForExistence(timeout: 5))
        expandButton.click()

        XCTAssertTrue(minimizeButton.waitForExistence(timeout: 5))
    }

    // MARK: - Modifier Lock
    @MainActor
    func testDoubleClickLocksShiftAndAnotherClickReleasesIt() throws {
        let app = try keyboardApplication()
        app.launchArguments += ["-keyActivation", "mouseDown"]
        app.launch()
        defer { app.terminate() }

        let shiftKey = app.buttons["Left Shift"]
        XCTAssertTrue(shiftKey.waitForExistence(timeout: 5))
        XCTAssertFalse(shiftKey.isSelected)
        shiftKey.doubleClick()
        XCTAssertTrue(shiftKey.isSelected)
        XCTAssertEqual(shiftKey.value as? String, "Locked")
        let otherSide = app.buttons["Right Shift"]
        XCTAssertTrue(otherSide.isSelected)
        XCTAssertEqual(otherSide.value as? String, "Locked")
        let screenshot = XCTAttachment(screenshot: app.dialogs.firstMatch.screenshot())
        screenshot.name = "Both Shift keys locked"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        otherSide.click()
        XCTAssertFalse(shiftKey.isSelected)
        XCTAssertFalse(otherSide.isSelected)
    }

    // MARK: - Right Click and Fn Layer
    @MainActor
    func testRightClickSelectsFnAndSwapsTheToolbarAndNavigationLegends() throws {
        let app = try keyboardApplication()
        app.launchArguments += [
            "-keyActivation", "mouseUp", "-keyRightClick", "primary",
            "-com.apple.keyboard.fnState", "NO",
        ]
        app.launch()
        defer { app.terminate() }
        let toggle = app.buttons["function-toolbar-toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        if toggle.value as? String != "Shown" { toggle.click() }
        let first = app.buttons["function-toolbar-1"]
        XCTAssertTrue(first.waitForExistence(timeout: 4))
        let initialLabel = first.label
        let fn = app.buttons["Function"]
        XCTAssertTrue(fn.waitForExistence(timeout: 3))
        fn.rightClick()
        XCTAssertEqual(fn.value as? String, "Selected")
        XCTAssertEqual(first.label, "F1")
        XCTAssertTrue(app.buttons["Page Up"].exists)
        XCTAssertTrue(app.buttons["Page Down"].exists)
        let screenshot = XCTAttachment(screenshot: app.dialogs.firstMatch.screenshot())
        screenshot.name = "Numbered function row and navigation layer"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        fn.click()
        XCTAssertFalse(fn.isSelected)
        XCTAssertEqual(first.label, initialLabel)
        XCTAssertTrue(app.buttons["Up Arrow"].exists)
    }
}
