import AppKit
import SwiftUI

// MARK: - PanelEditorPanelPickerMenu
struct PanelEditorPanelPickerMenu: View {
    @Environment(\.keyboardPalette) private var palette
    @Environment(\.controlSize) private var controlSize
    @State private var isHovered = false
    let profiles: [PanelEditorProfile]
    let selectedPanel: PanelEditorPanel
    let selectPanel: (PanelEditorPanel) -> Void
    let reload: () -> Void

    // MARK: - Body
    var body: some View {
        Menu {
            ForEach(profiles) { profile in
                Section(profile.displayName) {
                    ForEach(profile.panels) { panel in
                        Button {
                            selectPanel(panel)
                        } label: {
                            Label(
                                panel.name,
                                systemImage: isSelected(panel) ? "checkmark" : "rectangle.3.group"
                            )
                        }
                    }
                }
            }

            Divider()

            Button("Open Panel Editor", systemImage: "square.and.pencil") {
                PanelEditorLauncher.open()
            }

            Button("Reload Panel Editor Profiles", systemImage: "arrow.clockwise") {
                reload()
            }
        } label: {
            Group {
                if controlSize == .small {
                    Image(systemName: "rectangle.3.group")
                        .frame(width: 26)
                }
                else {
                    HStack(spacing: 5) {
                        Text(selectedPanel.name)
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, 10)
                }
            }
            .frame(height: 23)
            .background(palette.label.opacity(isHovered ? 0.14 : 0.07), in: .capsule)
        }
        .menuIndicator(.hidden)
        .onHover { isHovered = $0 }
        .accessibilityLabel(selectedPanel.name)
        .accessibilityHint("Choose a keyboard layout")
        .help("Switch keyboard layout (\(selectedPanel.name))")
    }

    // MARK: - Selection
    private func isSelected(_ panel: PanelEditorPanel) -> Bool {
        selectedPanel.id == panel.id
    }
}

// MARK: - PanelEditorLauncher
@MainActor
enum PanelEditorLauncher {
    // MARK: - Panel Editor
    static func open() {
        let workspace = NSWorkspace.shared
        let applicationURL =
            workspace.urlForApplication(
                withBundleIdentifier: "com.apple.AssistiveControl.editor"
            )
            ?? URL(
                filePath:
                    "/System/Library/Input Methods/Assistive Control.app/Contents/Resources/Panel Editor.app"
            )

        Task {
            do {
                _ = try await workspace.openApplication(
                    at: applicationURL,
                    configuration: NSWorkspace.OpenConfiguration()
                )
            }
            catch {
                NSApp.presentError(error)
            }
        }
    }
}
