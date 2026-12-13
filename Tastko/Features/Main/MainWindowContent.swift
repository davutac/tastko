import AppKit
import Defaults
import SwiftUI

// MARK: - MainWindowContent
struct MainWindowContent: View {
    @Default(.selectedPanelEditorPanelID) private var selectedPanelIdentifier

    @Environment(\.keyboardService) private var keyboardService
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
        let scale = toolbarScale(for: panel)

        return VStack(alignment: .leading, spacing: 0) {
            AppTitlebar(
                close: hide,
                minimize: minimize
            ) {
                PanelEditorPanelPickerMenu(
                    profiles: profileStore.profiles,
                    selectedPanel: panel,
                    selectPanel: selectPanel,
                    reload: reloadProfilesAndWindow
                )
            }
            .zIndex(2)

            FunctionToolbarRow(scale: scale)

            KeyboardStatusView(
                profileError: panel == nil ? nil : profileStore.errorDescription,
                reloadProfiles: reloadProfilesAndWindow
            )
            .zIndex(1)

            panelContent(panel)
                .frame(maxWidth: .infinity)
                .frame(
                    height: panel.map {
                        $0.layoutBounds.height * scale
                            + PanelEditorWindowMetrics.panelPadding
                    }
                )
                .zIndex(0)
        }
        .frame(maxHeight: .infinity, alignment: .bottom)
        .onAppear {
            if profileStore.profiles.isEmpty {
                reloadProfiles()
            }
            else {
                repairSelection()
                profileStore.reloadIfChangedInBackground { repairSelection() }
            }
        }
        .onChange(of: profileStore.panelIDs) {
            repairSelection()
        }
        .onReceive(
            NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
        ) { _ in
            profileStore.reloadIfChangedInBackground { repairSelection() }
        }
    }

    // MARK: - Panel Content
    private func toolbarScale(for panel: PanelEditorPanel?) -> CGFloat {
        guard let panel else { return 1 }
        return PanelEditorWindowMetrics.keyboardScale(
            for: panel.layoutBounds.size,
            width: windowDimensions.size.width
        )
    }

    @ViewBuilder
    private func panelContent(_ panel: PanelEditorPanel?) -> some View {
        if let panel {
            PanelEditorLayoutView(panel: panel)
                .padding(KeyboardDesign.Metrics.panelInset)
        }
        else {
            ContentUnavailableView {
                Label("No Panel Editor Layout", systemImage: "rectangle.3.group")
            } description: {
                Text(
                    profileStore.errorDescription
                        ?? "Create a panel in macOS Panel Editor, then reload profiles."
                )
            } actions: {
                Button("Reload", systemImage: "arrow.clockwise") {
                    reloadProfilesAndWindow()
                }
            }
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
    private var selectedPanel: PanelEditorPanel? {
        if let selectedPanelIdentifier,
            let selectedPanel = profileStore.panel(withID: selectedPanelIdentifier)
        {
            return selectedPanel
        }
        return profileStore.panels.first
    }

    private func selectPanel(_ panel: PanelEditorPanel) {
        keyboardService.releaseAll()
        selectedPanelIdentifier = panel.id
        floatingWindowController.updateSettings()
    }

    private func repairSelection() {
        let nextID = selectedPanel?.id
        if selectedPanelIdentifier != nextID {
            selectedPanelIdentifier = nextID
        }
    }

    private func reloadProfiles() {
        profileStore.reload()
        repairSelection()
    }

    private func reloadProfilesAndWindow() {
        reloadProfiles()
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
