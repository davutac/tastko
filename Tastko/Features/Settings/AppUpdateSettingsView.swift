import SwiftUI

// MARK: - App Updates
struct AppUpdateSettingsView: View {
    @Bindable var updateService: AppUpdateService

    // MARK: - Body
    var body: some View {
        SettingsToggleRow(
            title: "Automatically check for updates",
            isOn: $updateService.automaticallyChecksForUpdates
        ) {
            if let reason = updateService.unavailabilityReason {
                Text(reason)
            }
        }
        .disabled(!updateService.isStarted)

        HStack(spacing: 8) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 40, height: 40)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(
                    Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
                        ?? "Tastko"
                )
                .fontWeight(.medium)
                if let version = Bundle.main.object(
                    forInfoDictionaryKey: "CFBundleShortVersionString"
                ) as? String {
                    Text("Version \(version)")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button("Check for Updates…", action: updateService.checkForUpdates)
                .disabled(!updateService.canCheckForUpdates)
        }
    }
}
