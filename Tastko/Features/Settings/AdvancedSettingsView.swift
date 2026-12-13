import AppKit
import Defaults
import SwiftUI

// MARK: - Advanced Settings
struct AdvancedSettingsView: View {
    @Default(.experimentalLockScreenDisplay) private var experimentalLockScreenDisplay
    @Environment(\.accessibilityService) private var accessibilityService
    @Environment(\.floatingWindowController) private var floatingWindowController

    // MARK: - Body
    var body: some View {
        Form {
            accessibilitySettings
                .id(SettingsSection.accessibility)
            lockScreenSettings
                .id(SettingsSection.lockScreen)
        }
        .formStyle(.grouped)
        .toggleStyle(.switch)
        .onAppear { accessibilityService.refreshAuthorizationStatus() }
        .onReceive(
            NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
        ) { _ in
            accessibilityService.refreshAuthorizationStatus()
        }
        .onChange(of: experimentalLockScreenDisplay) {
            floatingWindowController.updateLockScreenDisplay()
        }
    }

    // MARK: - Accessibility
    private var accessibilitySettings: some View {
        Section(SettingsSection.accessibility.rawValue) {
            LabeledContent {
                if accessibilityService.isAuthorized {
                    Label {
                        Text("Allowed")
                    } icon: {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    }
                }
                else {
                    Button("Allow Access…") {
                        accessibilityService.requestAuthorization()
                    }
                }
            } label: {
                Text("Type in other apps")
                Text("Tastko needs Accessibility permission to send keystrokes.")
            }

            LabeledContent {
                Button("Open System Settings…") {
                    SystemAccessibilityKeyboard.openSettings()
                }
            } label: {
                Text("macOS Accessibility Keyboard")
                Text("Choose the defaults used by “Follow macOS” in Typing.")
            }
        }
    }

    // MARK: - Lock Screen
    private var lockScreenSettings: some View {
        Section {
            SettingsToggleRow(
                title: "Show keyboard on lock screen",
                isOn: $experimentalLockScreenDisplay
            ) {
                Text("Predictions stay off while your Mac is locked.")
            }
            .disabled(floatingWindowController.isScreenLocked)
            LabeledContent("Status") {
                Text(floatingWindowController.lockScreenDisplayStatus)
                    .multilineTextAlignment(.trailing)
            }
        } header: {
            Text(SettingsSection.lockScreen.rawValue)
        } footer: {
            Label(
                "This experimental feature uses private macOS APIs and may stop working after a system update.",
                systemImage: "exclamationmark.triangle"
            )
        }
    }
}
