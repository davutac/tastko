import AppKit
import OSLog
import ServiceManagement
import SwiftUI

// MARK: - LaunchAtLoginSettingsView
struct LaunchAtLoginSettingsView: View {
    @State private var status = SMAppService.mainApp.status
    @State private var isUpdating = false
    @State private var errorMessage: String?
    @State private var preloginInstalled = false

    // MARK: - Body
    var body: some View {
        Group {
            SettingsToggleRow(
                title: "Open Tastko at login",
                isOn: Binding(
                    get: { status == .enabled || status == .requiresApproval },
                    set: setEnabled
                )
            ) {
                if let statusMessage {
                    Text(statusMessage)
                        .accessibilityIdentifier("launch-at-login-status")
                }
            }
            .disabled(isUpdating)
            .accessibilityIdentifier("launch-at-login")
            .onAppear(perform: refreshStatus)
            .onReceive(
                NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            ) { _ in
                refreshStatus()
            }

            if preloginInstalled {
                Text(
                    "Tastko is also installed for the Mac login window. Reinstall to refresh its copy of your home keyboard."
                )
                .font(.callout)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("prelogin-installation-status")
            }

            if status == .requiresApproval {
                Button("Open Login Items Settings") {
                    SMAppService.openSystemSettingsLoginItems()
                }
            }
            if let errorMessage {
                Text(errorMessage)
                    .font(.callout)
                    .foregroundStyle(.red)
            }
        }
    }

    // MARK: - Registration
    private func setEnabled(_ enabled: Bool) {
        guard !isUpdating else { return }
        isUpdating = true
        errorMessage = nil
        Task { @MainActor in
            defer {
                refreshStatus()
                isUpdating = false
            }
            do {
                let service = SMAppService.mainApp
                if enabled {
                    if service.status == .notRegistered || service.status == .notFound {
                        try service.register()
                    }
                }
                else if service.status != .notRegistered {
                    try await service.unregister()
                }
            }
            catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    // MARK: - Refresh Status
    private func refreshStatus() {
        status = SMAppService.mainApp.status
        preloginInstalled = FileManager.default.fileExists(
            atPath: "/Library/LaunchAgents/com.davutcaliskan.Tastko.LoginWindow.plist"
        )
        Logger(subsystem: "com.davutcaliskan.Tastko", category: "LaunchAtLogin")
            .notice("Login registration status: \(self.status.rawValue)")
    }

    // MARK: - Status
    private var statusMessage: String? {
        switch status {
        case .enabled, .notRegistered: nil
        case .requiresApproval: "Allow Tastko in macOS Login Items to finish enabling startup."
        case .notFound: "macOS couldn’t find the login item. Try turning this on again."
        @unknown default: "Login-item status is unavailable."
        }
    }
}
