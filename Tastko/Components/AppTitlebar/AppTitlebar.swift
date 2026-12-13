import SwiftUI

// MARK: - AppTitlebar
struct AppTitlebar<TitleContent: View>: View {
    @Environment(\.floatingWindowController) private var floatingWindowController
    @Environment(\.keyboardPalette) private var palette
    @Environment(\.windowDimensions) private var windowDimensions
    let close: () -> Void
    let minimize: () -> Void
    let titleContent: TitleContent

    // MARK: - Initialization
    init(
        close: @escaping () -> Void,
        minimize: @escaping () -> Void,
        @ViewBuilder titleContent: () -> TitleContent
    ) {
        self.close = close
        self.minimize = minimize
        self.titleContent = titleContent()
    }

    // MARK: - Body
    var body: some View {
        let isCompact = windowDimensions.size.width < KeyboardDesign.Metrics.compactWidth
        HStack(spacing: isCompact ? 2 : 4) {
            HStack(spacing: 0) {
                AppTitlebarWindowButton(kind: .close, action: close)
                AppTitlebarWindowButton(kind: .minimize, action: minimize)
            }
            .buttonStyle(TitlebarButtonStyle(isWindowControl: true))
            .disabled(floatingWindowController.isScreenLocked)
            .frame(maxWidth: .infinity, alignment: .leading)

            titleContent
                .buttonStyle(.plain)
                .font(KeyboardDesign.Typography.title)
                .foregroundStyle(palette.label)
                .layoutPriority(1)

            HStack(spacing: 0) {
                #if DEBUG
                    KeyboardDebugWindowToggleButton()
                #endif
                SwipeTypingToggleButton()
                AppUpdateButton()
                SystemAccessibilityKeyboardButton()
                AccessibilityStatusButton()
            }
            .buttonStyle(.titlebar)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .controlSize(isCompact ? .small : .regular)
        .padding(.horizontal, KeyboardDesign.Metrics.panelInset)
        .frame(height: AppConstants.titlebarHeight)
        .background {
            LinearGradient(
                colors: [palette.chrome, palette.chassis],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }
}

// MARK: - AppTitlebarWindowButton
private struct AppTitlebarWindowButton: View {
    let kind: AppTitlebarWindowButtonKind
    let action: () -> Void

    // MARK: - Body
    var body: some View {
        Button(kind.accessibilityLabel, systemImage: kind.symbolName, action: action)
            .labelStyle(.iconOnly)
            .accessibilityLabel(kind.accessibilityLabel)
            .help(kind.accessibilityLabel)
    }
}

// MARK: - AppTitlebarWindowButtonKind
private enum AppTitlebarWindowButtonKind {
    case close
    case minimize

    var symbolName: String {
        switch self {
        case .close:
            "xmark"
        case .minimize:
            "minus"
        }
    }

    var accessibilityLabel: String {
        switch self {
        case .close:
            "Close"
        case .minimize:
            "Minimize"
        }
    }
}
