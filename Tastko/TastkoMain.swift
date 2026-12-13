import AppKit
import SwiftUI

// MARK: - TastkoMain
@main
enum TastkoMain {
    // MARK: - Entry Point
    @MainActor
    static func main() async {
        let arguments = CommandLine.arguments
        if arguments.contains("--login-window")
            || Bundle.main.bundleIdentifier == "com.davutcaliskan.Tastko.LoginWindow"
        {
            LoginWindowApplication.run()
            return
        }

        // Root must never enter the normal user app or read user profile files.
        guard getuid() != 0 else { exit(EXIT_FAILURE) }
        #if DEBUG
            configureUITestPreferences()
            if arguments.contains("--ai-diagnostics") {
                exit(await AIProviderDiagnostics.run(arguments: arguments))
            }
        #endif
        if arguments.count == 3, arguments[1] == "--export-login-keyboard" {
            do {
                try LoginWindowKeyboard.export(to: URL(filePath: arguments[2]))
            }
            catch {
                fputs("Cannot export login keyboard: \(error.localizedDescription)\n", stderr)
                exit(EXIT_FAILURE)
            }
            return
        }
        if arguments.count == 3, arguments[1] == "--validate-login-keyboard" {
            do {
                _ = try LoginWindowKeyboard.load(from: URL(filePath: arguments[2]))
            }
            catch {
                fputs("Invalid login keyboard: \(error.localizedDescription)\n", stderr)
                exit(EXIT_FAILURE)
            }
            return
        }
        TastkoApp.main()
    }

    #if DEBUG
        // MARK: - Typed UI Test Preferences
        /// Foundation stores launch arguments as strings. Defaults expects the
        /// actual Bool and Double types. Keep these overrides process-local.
        private static func configureUITestPreferences() {
            guard
                ProcessInfo.processInfo.environment["TASTKO_UI_TEST_SUITE"]?
                    .hasPrefix("com.davutcaliskan.TastkoUITests.") == true
            else { return }
            let defaults = UserDefaults.standard
            var arguments = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
            for key in [
                "keyDwellEnabled", "swipeTypingEnabled", "pointerAutoHideEnabled",
                "textPredictionEnabled",
            ]
            where arguments[key] != nil {
                arguments[key] = defaults.bool(forKey: key)
            }
            if arguments["keyDwellDuration"] != nil {
                arguments["keyDwellDuration"] = defaults.double(forKey: "keyDwellDuration")
            }
            defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
        }
    #endif
}
