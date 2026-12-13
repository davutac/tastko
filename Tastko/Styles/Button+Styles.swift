import SwiftUI

// MARK: - TitlebarButtonStyle
struct TitlebarButtonStyle: ButtonStyle {
    var isWindowControl = false

    // MARK: - Body
    func makeBody(configuration: Configuration) -> some View {
        TitlebarButtonContent(configuration: configuration, isWindowControl: isWindowControl)
    }
}

// MARK: - TitlebarButtonContent
private struct TitlebarButtonContent: View {
    let configuration: ButtonStyleConfiguration
    let isWindowControl: Bool
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controlSize) private var controlSize
    @Environment(\.keyboardPalette) private var palette
    @State private var isHovered = false

    // MARK: - Body
    var body: some View {
        let size = KeyboardDesign.Metrics.titlebarButtonSize
        let isCompact = controlSize == .small
        configuration.label
            .font(
                isWindowControl
                    ? KeyboardDesign.Typography.windowIcon : KeyboardDesign.Typography.titlebarIcon
            )
            .imageScale(isCompact ? .small : .medium)
            .frame(minWidth: isCompact ? 17 : 22, maxWidth: size)
            .frame(height: size)
            .background {
                Circle()
                    .fill(palette.label.opacity(backgroundOpacity))
                    .frame(maxWidth: isWindowControl ? 19 : 24)
                    .padding(.horizontal, 1)
            }
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(.rect)
            .onHover { isHovered = $0 }
    }

    // MARK: - Feedback
    private var backgroundOpacity: Double {
        if configuration.isPressed { return 0.24 }
        if isEnabled && isHovered { return 0.16 }
        return isWindowControl ? 0.09 : 0
    }
}

// MARK: - ScaledIconButtonStyle
struct ScaledIconButtonStyle: ButtonStyle {
    let size: CGSize
    let symbolScaleFactor: CGFloat
    let minimumSymbolSize: CGFloat
    @Environment(\.keyboardPalette) private var palette

    // MARK: - Initialization
    init(
        size: CGSize,
        symbolScaleFactor: CGFloat,
        minimumSymbolSize: CGFloat = 24
    ) {
        self.size = size
        self.symbolScaleFactor = symbolScaleFactor
        self.minimumSymbolSize = minimumSymbolSize
    }

    // MARK: - Body
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: symbolSize, weight: .semibold))
            .foregroundStyle(.primary)
            .frame(width: size.width, height: size.height)
            .background(palette.keyFill, in: .rect(cornerRadius: cornerRadius))
            .contentShape(.rect(cornerRadius: cornerRadius))
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
    }

    // MARK: - Metrics
    private var symbolSize: CGFloat {
        max(minimumSymbolSize, min(size.width, size.height) * symbolScaleFactor)
    }

    private var cornerRadius: CGFloat {
        max(12, min(size.width, size.height) * 0.24)
    }
}

// MARK: - ButtonStyle Extension
extension ButtonStyle where Self == TitlebarButtonStyle {
    static var titlebar: TitlebarButtonStyle {
        TitlebarButtonStyle()
    }
}

extension ButtonStyle where Self == ScaledIconButtonStyle {
    static func scaledIcon(
        size: CGSize,
        symbolScaleFactor: CGFloat,
        minimumSymbolSize: CGFloat = 24
    ) -> ScaledIconButtonStyle {
        ScaledIconButtonStyle(
            size: size,
            symbolScaleFactor: symbolScaleFactor,
            minimumSymbolSize: minimumSymbolSize
        )
    }
}
