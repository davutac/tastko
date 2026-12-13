import SwiftUI

// MARK: - Settings Pane
nonisolated enum SettingsPane: String, CaseIterable, Identifiable {
    case general
    case appearance
    case typing
    case ai
    case advanced
    #if DEBUG
        case debug
    #endif

    var id: Self { self }

    var title: String {
        switch self {
        case .general: "General"
        case .appearance: "Appearance"
        case .typing: "Typing"
        case .ai: "Predictions & AI"
        case .advanced: "Advanced"
        #if DEBUG
            case .debug: "AI Debug"
        #endif
        }
    }

    var systemImage: String {
        switch self {
        case .general: "gearshape.fill"
        case .appearance: "paintpalette.fill"
        case .typing: "keyboard.fill"
        case .ai: "sparkles"
        case .advanced: "slider.horizontal.3"
        #if DEBUG
            case .debug: "ladybug.fill"
        #endif
        }
    }

    var tint: Color {
        switch self {
        case .general: .gray
        case .appearance: .blue
        case .typing: .green
        case .ai: .purple
        case .advanced: .orange
        #if DEBUG
            case .debug: .red
        #endif
        }
    }
}

// MARK: - Settings Pane Icon
struct SettingsPaneIcon: View {
    let pane: SettingsPane

    // MARK: - Body
    var body: some View {
        Image(systemName: pane.systemImage)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 23, height: 23)
            .background(pane.tint.gradient, in: .rect(cornerRadius: 6))
            .accessibilityHidden(true)
    }
}
