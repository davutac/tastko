import AppKit
import Defaults
import SwiftUI

// MARK: - MainWindowContent
struct MainWindowContent: View {
    @Default(.keyDwellEnabled) private var dwellEnabled
    @Default(.keyDwellDuration) private var dwellDuration
    @Default(.keyDwellTolerance) private var dwellTolerance
    @Environment(\.floatingWindowController) private var floatingWindowController
    @Environment(\.panelEditorProfileStore) private var profileStore
    @Environment(\.windowDimensions) private var windowDimensions
    @Environment(\.keyboardPalette) private var palette

    let presentationState: FloatingWindowPresentationState
    let minimumSize: CGSize
    let hide: () -> Void
    let minimize: () -> Void
    let expand: () -> Void

    // MARK: - Body
    var body: some View {
        Group {
            switch presentationState {
            case .expanded:
                expandedContent
            case .minimized:
                minimizedContent
            }
        }
        .background(palette.chassis)
        .clipShape(.rect(cornerRadius: cornerRadius))
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius)
                .strokeBorder(palette.border, lineWidth: 1)
                .allowsHitTesting(false)
        }
    }

    // MARK: - Expanded Content
    private var expandedContent: some View {
        let panel = selectedPanel
        let scale = PanelEditorWindowMetrics.keyboardScale(
            for: panel.layoutBounds.size,
            width: windowDimensions.size.width
        )

        return VStack(alignment: .leading, spacing: 0) {
            AppTitlebar(
                close: hide,
                minimize: minimize
            ) {
                PanelEditorPanelPickerMenu(
                    profiles: profileStore.profiles,
                    selectedPanel: panel,
                    selectPanel: floatingWindowController.selectPanel,
                    reload: reloadProfilesAndWindow
                )
            }
            .zIndex(2)

            FunctionToolbarRow(scale: scale)

            KeyboardStatusView(
                profileError: profileStore.errorDescription,
                reloadProfiles: reloadProfilesAndWindow
            )
            .zIndex(1)

            PanelEditorLayoutView(panel: panel)
                .padding(KeyboardDesign.Metrics.panelInset)
                .frame(maxWidth: .infinity)
                .frame(
                    height: panel.layoutBounds.height * scale
                        + PanelEditorWindowMetrics.panelPadding
                )
                .zIndex(0)
        }
        .frame(maxHeight: .infinity, alignment: .bottom)
        .environment(
            \.keyDwell,
            dwellEnabled
                ? KeyDwellConfiguration(duration: dwellDuration, tolerance: dwellTolerance) : nil
        )
        .onAppear {
            refreshProfilesIfChanged()
        }
        .onReceive(
            NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
        ) { _ in
            refreshProfilesIfChanged()
        }
    }

    // MARK: - Minimized Content
    private var minimizedContent: some View {
        GeometryReader { proxy in
            let buttonSize = CGSize(
                width: max(FloatingWindowDefaults.miniButtonSideLength, proxy.size.width),
                height: max(FloatingWindowDefaults.miniButtonSideLength, proxy.size.height)
            )

            ZStack {
                Button(action: expand) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                }
                .buttonStyle(
                    .scaledIcon(
                        size: buttonSize,
                        symbolScaleFactor: 0.46
                    )
                )
                .accessibilityLabel("Expand")
                .help("Expand")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(FloatingWindowDefaults.miniContentPadding)
        .frame(
            minWidth: minimumSize.width,
            maxWidth: .infinity,
            minHeight: minimumSize.height,
            maxHeight: .infinity
        )
    }

    // MARK: - Styling
    private var cornerRadius: CGFloat {
        switch presentationState {
        case .expanded:
            KeyboardDesign.Metrics.windowRadius
        case .minimized:
            14
        }
    }

    // MARK: - Selection
    private var selectedPanel: PanelEditorPanel {
        profileStore.selectedPanel(for: floatingWindowController.selectedPanelID)
    }

    // MARK: - Background Refresh
    private func refreshProfilesIfChanged() {
        let previousSize = selectedPanel.layoutBounds.size
        profileStore.reloadIfChangedInBackground {
            if selectedPanel.layoutBounds.size != previousSize {
                floatingWindowController.updateSettings()
            }
        }
    }

    // MARK: - Manual Reload
    private func reloadProfilesAndWindow() {
        profileStore.reload()
        floatingWindowController.updateSettings()
    }
}

// MARK: - FunctionToolbarRow
/// Isolates `functionToolbarProgress` animation frames from `MainWindowContent` and avoids
/// mounting `FunctionToolbarView` while collapsed (`progress == 0`).
private struct FunctionToolbarRow: View {
    @Environment(\.floatingWindowController) private var floatingWindowController

    let scale: CGFloat

    // MARK: - Body
    var body: some View {
        let progress = floatingWindowController.functionToolbarProgress
        let baseHeight = PanelEditorWindowMetrics.functionToolbarBaseHeight * scale
        Group {
            if progress > 0 {
                FunctionToolbarView(scale: scale)
                    .frame(height: baseHeight)
                    .frame(height: baseHeight * progress, alignment: .bottom)
                    .clipped()
                    .allowsHitTesting(progress == 1)
                    .accessibilityHidden(progress < 1)
            }
        }
    }
}
