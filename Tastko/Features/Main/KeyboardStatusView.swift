import SwiftUI

// MARK: - KeyboardStatusView
struct KeyboardStatusView: View {
    @Environment(\.accessibilityService) private var accessibilityService
    @Environment(\.keyboardService) private var keyboardService
    @Environment(\.textPredictionService) private var textPredictionService
    @Environment(\.floatingWindowController) private var floatingWindowController
    @Environment(\.keyboardPalette) private var palette
    @Environment(\.windowDimensions) private var windowDimensions

    let profileError: String?
    let reloadProfiles: () -> Void

    @State private var showsProfileError = false

    // MARK: - Body
    var body: some View {
        let isCompact = windowDimensions.size.width < KeyboardDesign.Metrics.compactWidth
        HStack(spacing: isCompact ? 4 : KeyboardDesign.Metrics.rowSpacing) {
            statusContent
                .frame(maxWidth: .infinity, alignment: .leading)
            KeyboardLanguageCycleButton()
                .buttonStyle(.keycap)
                .fixedSize()
            FunctionToolbarToggleButton()
                .buttonStyle(.keycap)
                .fixedSize()
        }
        .modifier(KeycapGroup())
        .controlSize(isCompact ? .small : .regular)
        .font(KeyboardDesign.Typography.toolbar)
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(
            .horizontal,
            KeyboardDesign.Metrics.panelInset + KeyboardDesign.Metrics.keyInset
        )
        .padding(.top, KeyboardDesign.Metrics.suggestionTopInset)
        .padding(.bottom, KeyboardDesign.Metrics.suggestionBottomInset)
        .frame(height: PanelEditorWindowMetrics.statusBarHeight)
    }

    // MARK: - Status Content
    private var statusContent: some View {
        HStack(spacing: KeyboardDesign.Metrics.rowSpacing) {
            if floatingWindowController.isScreenLocked {
                Label(
                    keyboardService.lastError?.localizedDescription
                        ?? "Lock-screen keyboard · predictions paused",
                    systemImage: "lock"
                )
            }
            else if !accessibilityService.isAuthorized {
                Label("Allow Accessibility access to type", systemImage: "accessibility")
                Spacer(minLength: 0)
                Button("Allow Access") {
                    accessibilityService.requestAuthorization()
                }
                .buttonStyle(.keycap)
            }
            else if let profileError {
                Label("Some profiles could not be loaded", systemImage: "exclamationmark.triangle")
                Spacer(minLength: 0)
                Button("Details") {
                    showsProfileError = true
                }
                .popover(isPresented: $showsProfileError) {
                    ScrollView {
                        Text(profileError)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding()
                    }
                    .frame(width: 360, height: 180)
                }
                Button("Reload", action: reloadProfiles)
            }
            else if let error = keyboardService.lastError {
                Label(error.localizedDescription, systemImage: "exclamationmark.triangle")
                    .help(error.localizedDescription)
            }
            else if !floatingWindowController.showsWordSuggestions {
                Spacer(minLength: 0)
            }
            else if textPredictionService.hasTextContext {
                WordSuggestionsView(service: textPredictionService)
            }
            else {
                ViewThatFits(in: .horizontal) {
                    Label(
                        "Select a text field in another app",
                        systemImage: "character.cursor.ibeam"
                    )
                    Text("Select a text field")
                    Text("Select field")
                    Image(systemName: "character.cursor.ibeam")
                }
                .foregroundStyle(palette.secondaryLabel)
                .padding(.leading, KeyboardDesign.Metrics.keyInset)
                .accessibilityLabel("Select a text field in another app")
            }
        }
    }
}
