import Defaults
import SwiftUI

// MARK: - General Settings
struct GeneralSettingsView: View {
    let updateService: AppUpdateService
    @Default(.floatingWindowMinimumScale) private var minimumScale
    @Default(.pointerAutoHideEnabled) private var pointerAutoHideEnabled
    @Default(.pointerAutoHideDelay) private var pointerAutoHideDelay
    @Default(.hotCornerDwellDuration) private var hotCornerDwellDuration
    @Environment(\.floatingWindowController) private var floatingWindowController

    // MARK: - Body
    var body: some View {
        Form {
            keyboardWindowSettings
                .id(SettingsSection.window)
            hotCornerSettings
                .id(SettingsSection.hotCorner)
            Section(SettingsSection.app.rawValue) {
                LaunchAtLoginSettingsView()
                AppUpdateSettingsView(updateService: updateService)
            }
            .id(SettingsSection.app)
        }
        .formStyle(.grouped)
        .toggleStyle(.switch)
    }

    // MARK: - Keyboard Window
    private var keyboardWindowSettings: some View {
        Section(SettingsSection.window.rawValue) {
            SettingsStepperRow(
                title: "Minimum keyboard scale",
                value: minimumScaleBinding,
                range: minimumScaleRange,
                step: 0.05,
                valueText: Text(minimumScale, format: .percent.precision(.fractionLength(0)))
            )
            SettingsToggleRow(title: "Hide when the pointer is idle", isOn: $pointerAutoHideEnabled)
            {
                Text("Move the pointer to show the keyboard again.")
            }
            .accessibilityIdentifier("settings.auto-hide")
            SettingsStepperRow(
                title: "Hide after",
                value: $pointerAutoHideDelay,
                range: PointerVisibilityPolicy.inactivityDelayRange,
                step: 5,
                valueText: Text("\(pointerAutoHideDelay, format: .number) s")
            )
            .disabled(!pointerAutoHideEnabled)
        }
    }

    // MARK: - Hot Corner
    private var hotCornerSettings: some View {
        Section(SettingsSection.hotCorner.rawValue) {
            HStack(spacing: 12) {
                HotCornerPreview()
                Text("Pause in the bottom-right corner of the screen to hide or show the keyboard.")
                    .fixedSize(horizontal: false, vertical: true)
            }
            SettingsStepperRow(
                title: "Dwell time",
                value: $hotCornerDwellDuration,
                range: PointerVisibilityPolicy.cornerDwellRange,
                step: 0.5,
                valueText: Text("\(hotCornerDwellDuration, format: .number) s"),
                accessibilityTitle: "Hot corner dwell time"
            )
        }
    }

    // MARK: - Minimum Size
    private var minimumScaleRange: ClosedRange<Double> {
        let range = FloatingWindowDefaults.allowedMinimumKeyboardScaleRange
        return Double(range.lowerBound)...Double(range.upperBound)
    }

    private var minimumScaleBinding: Binding<Double> {
        Binding {
            minimumScale
        } set: { newValue in
            minimumScale = Double(
                CGFloat(newValue).clamped(
                    to: FloatingWindowDefaults.allowedMinimumKeyboardScaleRange
                )
            )
            floatingWindowController.updateSettings()
        }
    }
}

// MARK: - Hot Corner Preview
private struct HotCornerPreview: View {
    // MARK: - Body
    var body: some View {
        RoundedRectangle(cornerRadius: 5)
            .fill(Color.accentColor.opacity(0.1))
            .strokeBorder(.secondary.opacity(0.5), lineWidth: 1.5)
            .frame(width: 48, height: 30)
            .overlay(alignment: .bottomTrailing) {
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 10, height: 10)
                    .padding(3)
                    .overlay {
                        Image(systemName: "cursorarrow")
                            .font(.system(size: 15, weight: .semibold))
                            .offset(x: 5, y: 7)
                    }
            }
            .padding(.trailing, 5)
            .padding(.bottom, 5)
            .environment(\.layoutDirection, .leftToRight)
            .accessibilityHidden(true)
    }
}
