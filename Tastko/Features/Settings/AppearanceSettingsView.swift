import Defaults
import SwiftUI

// MARK: - Appearance Settings
struct AppearanceSettingsView: View {
    @Binding var page: SettingsSection
    @Environment(\.colorScheme) private var colorScheme
    @Default(.keyboardTheme) private var themeID
    @Default(.keyboardAppearance) private var appearance
    @Default(.keycapStyle) private var keycapStyle
    @Default(.keycapCorners) private var keycapCorners

    // MARK: - Body
    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 14) {
                previewControls
                KeyboardSettingsPreview()
                    .keyboardTheme()
                    .accessibilityValue(
                        "\(selectedTheme.name), \(keycapStyle.title), \(keycapCorners.title) corners"
                    )

                Picker("Customize", selection: $page) {
                    Text(SettingsSection.themes.rawValue).tag(SettingsSection.themes)
                    Text(SettingsSection.keys.rawValue).tag(SettingsSection.keys)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .accessibilityIdentifier("appearance.page")
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 8)

            ScrollView {
                if page == .keys {
                    keySettings
                        .id(SettingsSection.keys)
                }
                else {
                    themeSettings
                        .id(SettingsSection.themes)
                }
            }
            .contentMargins(.horizontal, 20, for: .scrollContent)
            .contentMargins(.top, 12, for: .scrollContent)
            .contentMargins(.bottom, 20, for: .scrollContent)
            .id(page.rawValue)
        }
    }

    // MARK: - Preview Controls
    private var previewControls: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(selectedTheme.name)
                    .font(.title3.weight(.semibold))
                Text("\(keycapStyle.title) · \(keycapCorners.title) corners")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if selectedTheme.isAdaptive {
                Picker("Color scheme", selection: $appearance) {
                    ForEach(KeyboardAppearance.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()
                .accessibilityIdentifier("appearance.color-scheme")
            }
            else {
                Label(
                    "\(selectedTheme.appearanceDescription) only",
                    systemImage: selectedTheme.dark == nil ? "sun.max" : "moon"
                )
                .foregroundStyle(.secondary)
                .help("Choose a theme with both light and dark colors to change the color scheme.")
            }
        }
    }

    // MARK: - Theme Gallery
    private var themeSettings: some View {
        VStack(alignment: .leading, spacing: 20) {
            ForEach(KeyboardTheme.Group.allCases, id: \.self) { group in
                VStack(alignment: .leading, spacing: 10) {
                    Text(group.title)
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    LazyVGrid(columns: themeColumns, spacing: 14) {
                        ForEach(KeyboardTheme.all.filter { $0.group == group }) { theme in
                            AppearanceOptionCard(
                                title: theme.name,
                                subtitle: theme.appearanceDescription,
                                isSelected: theme.id == selectedTheme.id
                            ) {
                                themeID = theme.id
                            } preview: {
                                ThemeSwatch(theme: theme)
                                    .environment(\.keycapStyle, keycapStyle)
                                    .environment(\.keycapCorners, keycapCorners)
                            }
                            .id(theme.name)
                            .accessibilityIdentifier("appearance.theme.\(theme.id)")
                        }
                    }
                }
            }
        }
    }

    // Both theme collections fit complete rows of three or six.
    private var themeColumns: [GridItem] {
        Array(repeating: GridItem(.adaptive(minimum: 128), spacing: 14), count: 3)
    }

    // MARK: - Key Gallery
    private var keySettings: some View {
        VStack(spacing: 20) {
            Picker("Corners", selection: $keycapCorners) {
                ForEach(KeycapCorners.allCases) { corners in
                    Text(corners.title).tag(corners)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("appearance.corners")

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 106), spacing: 14)], spacing: 14) {
                ForEach(KeycapStyle.allCases) { style in
                    AppearanceOptionCard(
                        title: style.title,
                        isSelected: style == keycapStyle
                    ) {
                        keycapStyle = style
                    } preview: {
                        SwatchKeys(unit: 42)
                            .keyboardPalette(
                                selectedTheme.palette(for: appearance.colorScheme ?? colorScheme)
                            )
                            .environment(\.keycapStyle, style)
                            .environment(\.keycapCorners, keycapCorners)
                    }
                    .id(style.title)
                    .accessibilityIdentifier("appearance.style.\(style.id)")
                }
            }
        }
    }

    // MARK: - Selected Theme
    private var selectedTheme: KeyboardTheme {
        KeyboardTheme.named(themeID)
    }
}

#Preview {
    @Previewable @State var page = SettingsSection.themes
    AppearanceSettingsView(page: $page)
        .frame(width: 650, height: 640)
}
