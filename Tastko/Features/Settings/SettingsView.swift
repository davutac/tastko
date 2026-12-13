import SwiftUI

// MARK: - Settings View
struct SettingsView: View {
    let updateService: AppUpdateService
    let aiService: AIProviderService
    @Environment(\.floatingWindowController) private var floatingWindowController
    @SceneStorage("settings.pane") private var selection = SettingsPane.general
    @SceneStorage("settings.appearance.page") private var appearancePage = SettingsSection.themes
    @State private var destination: SettingsSection?
    @State private var query = ""
    @FocusState private var searchFocused: Bool
    #if DEBUG
        @State private var debugPrompt = ""
    #endif

    // MARK: - Body
    var body: some View {
        NavigationSplitView {
            SettingsSidebar(
                selection: $selection,
                destination: destination,
                query: query,
                open: open
            )
            .navigationSplitViewColumnWidth(min: 186, ideal: 210, max: 250)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            ScrollViewReader { proxy in
                detail
                    .navigationTitle(selection.title)
                    .onChange(of: destination) {
                        guard let destination else { return }
                        if let option = destination.galleryOption(matching: query) {
                            proxy.scrollTo(option, anchor: .center)
                        }
                        else {
                            proxy.scrollTo(destination, anchor: .top)
                        }
                    }
            }
            .frame(minWidth: 500)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    keyboardButton
                }
            }
        }
        .onSubmit(of: .search) {
            if let match = SettingsSection.matching(query).first { open(match) }
        }
        .searchable(text: $query, placement: .sidebar, prompt: "Search Settings")
        .searchFocused($searchFocused)
        .onKeyPress("f", phases: .down) { key in
            guard key.modifiers == .command else { return .ignored }
            searchFocused = true
            return .handled
        }
        .onChange(of: query) { destination = nil }
        .onChange(of: appearancePage) {
            if destination != appearancePage { destination = nil }
        }
        .windowResizeBehavior(.enabled)
        .background(SettingsWindowConfiguration())
        .frame(
            minWidth: 720,
            idealWidth: 860,
            maxWidth: 1_100,
            minHeight: 480,
            idealHeight: 640,
            maxHeight: 900
        )
    }

    // MARK: - Search Navigation
    private func open(_ section: SettingsSection) {
        selection = section.pane
        if section.pane == .appearance { appearancePage = section }
        destination = section
    }

    // MARK: - Keyboard Visibility
    private var keyboardButton: some View {
        let visible = floatingWindowController.isVisible
        let title = visible ? "Hide Keyboard" : "Show Keyboard"
        return Button(title, systemImage: visible ? "keyboard.chevron.compact.down" : "keyboard") {
            // Finish an accessibility press before showing the keyboard starts AX observation.
            Task { @MainActor in floatingWindowController.toggle() }
        }
        .labelStyle(.titleAndIcon)
        .help(title)
        .disabled(floatingWindowController.isScreenLocked)
        .accessibilityIdentifier("settings.keyboard-visibility")
    }

    // MARK: - Detail
    @ViewBuilder
    private var detail: some View {
        switch selection {
        case .general:
            GeneralSettingsView(updateService: updateService)
        case .appearance:
            AppearanceSettingsView(page: $appearancePage)
        case .typing:
            TypingSettingsView()
        case .ai:
            AIProviderSettingsView(service: aiService, revealPrompt: destination == .prompt)
        case .advanced:
            AdvancedSettingsView()
        #if DEBUG
            case .debug:
                AIDebugView(service: aiService, prompt: $debugPrompt) {
                    query = ""
                    destination = nil
                    selection = .ai
                }
        #endif
        }
    }
}

#Preview {
    SettingsView(
        updateService: AppUpdateService(),
        aiService: AIProviderService(persistence: AppPersistence(inMemory: true))
    )
}
