import SwiftUI

// MARK: - Settings Sidebar
struct SettingsSidebar: View {
    @Binding var selection: SettingsPane
    let destination: SettingsSection?
    let query: String
    let open: (SettingsSection) -> Void

    // MARK: - Body
    var body: some View {
        let searching = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let results = SettingsSection.matching(query)

        Group {
            if searching {
                List(results, selection: resultSelection) { section in
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(section.rawValue)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(section.pane.title)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        SettingsPaneIcon(pane: section.pane)
                    }
                    .tag(section)
                }
                .overlay {
                    if results.isEmpty {
                        ContentUnavailableView.search(text: query)
                    }
                }
            }
            else {
                List(SettingsPane.allCases, selection: paneSelection) { pane in
                    Label {
                        Text(pane.title)
                    } icon: {
                        SettingsPaneIcon(pane: pane)
                    }
                    .tag(pane)
                }
            }
        }
        .listStyle(.sidebar)
        .accessibilityIdentifier("settings.sidebar")
    }

    // MARK: - Pane Selection
    private var paneSelection: Binding<SettingsPane?> {
        Binding {
            selection
        } set: { pane in
            if let pane { selection = pane }
        }
    }

    // MARK: - Search Result
    private var resultSelection: Binding<SettingsSection?> {
        Binding {
            destination
        } set: { section in
            if let section { open(section) }
        }
    }
}
