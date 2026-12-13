import SwiftUI

// MARK: - PanelEditorKeycap
struct PanelEditorKeycap: View {
    let button: PanelEditorButton
    let presentation: ResolvedKey
    let scale: CGFloat
    let isPressed: Bool
    let isHovered: Bool
    let isActive: Bool
    var isLocked = false
    @Environment(\.keyboardPalette) private var palette
    @Environment(\.keycapCorners) private var corners

    // MARK: - Body
    var body: some View {
        let keyShape = PanelEditorKeyShape(
            buttonShape: button.shape,
            cornerRadius: corners.radius * scale,
            frameInset: keyInset
        )
        let role = KeycapRole(button: button)
        let foreground = KeyboardPalette.imported(button.foregroundColor)

        KeycapSurface(
            shape: keyShape,
            role: role,
            scale: scale,
            fill: KeyboardPalette.imported(button.backgroundColor),
            isPressed: isPressed,
            isHovered: isHovered,
            isActive: isActive,
            isDeadKey: presentation.isDeadKey
        ) {
            Text(displayTitle)
                .font(KeyboardDesign.Typography.key(size: button.fontSize * scale, height: keySide))
                .lineLimit(1)
                .minimumScaleFactor(0.45)
                .foregroundStyle(foreground ?? palette.label(for: role))
                .padding(.horizontal, 4 * scale)
                .padding(.vertical, 3 * scale)
                .padding(.leading, labelLeadingInset)
                .offset(labelOffset)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .topTrailing) {
                    if let secondaryTitle = presentation.secondaryTitle {
                        Text(secondaryTitle)
                            .font(KeyboardDesign.Typography.secondaryKey(height: keySide))
                            .lineLimit(1)
                            .foregroundStyle(foreground ?? palette.secondaryLabel)
                            .padding(.top, 3 * scale + cornerInset)
                            .padding(.trailing, 4 * scale + cornerInset)
                    }
                }
                .overlay(alignment: .bottom) {
                    if showsHomeMark {
                        Capsule()
                            .fill((foreground ?? palette.label).opacity(0.38))
                            .frame(width: keySide * 0.21, height: max(1, 1.5 * scale))
                            .padding(.bottom, 3 * scale)
                    }
                }
                .overlay(alignment: .topLeading) { stateIndicator }
        }
        .padding(keyInset)
        .scaleEffect(isPressed ? 0.98 : 1)
        .offset(y: isPressed ? max(1, scale) : 0)
        .transaction { $0.animation = nil }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: - Metrics
    private var keyInset: CGFloat {
        max(1, KeyboardDesign.Metrics.keyInset * scale)
    }

    private var keySide: CGFloat { min(button.frame.width, button.frame.height) * scale }

    /// Circular caps have less space at the corners for secondary legends and lock icons.
    private var cornerInset: CGFloat { corners == .pill ? keySide * 0.055 : 0 }

    // MARK: - Legend Placement
    private var labelOffset: CGSize {
        if presentation.secondaryTitle != nil {
            let distance = min(keySide * 0.12, max(2, keySide * 0.06)) + cornerInset / 2
            return CGSize(width: -distance, height: distance)
        }
        if showsStateIcon && keySide < 28 {
            return CGSize(width: 2, height: 1)
        }
        return .zero
    }

    private var showsStateIcon: Bool { isLocked || (isActive && button.pressBehavior == .sticky) }

    // MARK: - State Indicator
    @ViewBuilder
    private var stateIndicator: some View {
        if showsStateIcon {
            Image(systemName: isLocked ? "lock.fill" : "repeat")
                .font(.system(size: min(keySide * 0.36, max(6, 9 * scale)), weight: .semibold))
                .foregroundStyle(palette.active)
                .padding(4 * scale + cornerInset)
        }
        else if isActive {
            Circle()
                .fill(palette.active)
                .frame(width: max(3, 5 * scale), height: max(3, 5 * scale))
                .padding(5 * scale + cornerInset)
        }
    }

    // MARK: - Home Row
    private var showsHomeMark: Bool {
        guard keySide >= 32, case .keyStroke(let stroke) = button.primaryAction,
            stroke.key == .f || stroke.key == .j, stroke.modifiers.isEmpty
        else { return false }
        return presentation.title.uppercased() == stroke.key.displayTitle
    }

    // MARK: - Label
    /// Centers an ISO Return label over its narrower lower part.
    private var labelLeadingInset: CGFloat {
        switch button.shape {
        case .rectangle: 0
        case .isoReturn:
            button.frame.width * scale * PanelEditorISOEnterMetrics.lowerLeadingInsetFraction
        }
    }

    private var displayTitle: String {
        switch presentation.title {
        case "ISO Section": "§"
        case "Page Up": "pg up"
        case "Page Down": "pg dn"
        case "Space": "space"
        default: presentation.title
        }
    }
}
