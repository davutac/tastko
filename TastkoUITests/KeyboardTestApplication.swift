import XCTest

// MARK: - Keyboard UI Test Isolation
extension XCTestCase {
    // MARK: - Temporary Profiles and Preferences
    @MainActor
    func keyboardApplication(
        lockScreen: Bool = false,
        dwell: Bool = false,
        installProfile: ((URL) throws -> Void)? = nil
    ) throws -> XCUIApplication {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let suite = "com.davutcaliskan.TastkoUITests.\(UUID().uuidString)"
        addTeardownBlock {
            // Read the domain written by the app process before clearing it from the runner.
            if let defaults = UserDefaults(suiteName: suite),
                let values = defaults.persistentDomain(forName: suite)
            {
                for key in values.keys { defaults.removeObject(forKey: key) }
            }
            try FileManager.default.removeItem(at: home)
        }
        try installProfile?(home)
        let app = XCUIApplication()
        app.launchEnvironment["CFFIXED_USER_HOME"] = home.path
        app.launchEnvironment["TASTKO_UI_TEST_SUITE"] = suite
        app.launchArguments += [
            "-keyDwellEnabled", dwell ? "YES" : "NO", "-swipeTypingEnabled", "NO",
            "-pointerAutoHideEnabled", "NO", "-experimentalLockScreenDisplay",
            lockScreen ? "YES" : "NO",
        ]
        return app
    }
}
