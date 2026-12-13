import SwiftUI

// MARK: - KeycapGroup
/// Adjacent glass keys share a backdrop pass. Other styles need no material container.
struct KeycapGroup: ViewModifier {
    @Environment(\.keycapStyle) private var style

    // MARK: - Body
    func body(content: Content) -> some View {
        if style == .glass {
            GlassEffectContainer(spacing: 0) { content }
        }
        else {
            content
        }
    }
}

// MARK: - KeycapSurface
/// Draws a keycap and its content using the environment's style and palette.
/// `fill` overrides the palette's key color, for keys that bring their own.
struct KeycapSurface<KeyShape: Shape, Content: View>: View {
    let shape: KeyShape
    var role: KeycapRole = .typing
    var scale: CGFloat = 1
    var fill: Color?
    var isPressed = false
    var isHovered = false
    var isActive = false
    var isDeadKey = false
    @ViewBuilder var content: Content
    @Environment(\.keyboardPalette) private var palette
    @Environment(\.keycapStyle) private var style
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    // MARK: - Body
    var body: some View {
        keycap
            .overlay {
                if let borderColor {
                    shape.stroke(borderColor, lineWidth: borderWidth)
                        // Keep the outside edge aligned with a one-point stroke at any weight.
                        .padding((borderWidth - 1) / 2)
                        .allowsHitTesting(false)
                }
            }
    }

    // MARK: - Keycap
    /// The content on its surface, inside the glass for the glass style so its shared
    /// backdrop does not blur the labels. Other styles skip `glassEffect` entirely: even
    /// `.identity` glass misplaces a pressed key scaled inside a `GlassEffectContainer`.
    @ViewBuilder
    private var keycap: some View {
        let keycap =
            content
            .foregroundStyle(palette.label(for: role))
            .offset(y: -skirtHeight / 2)
            .background { surface.allowsHitTesting(false) }
        if style == .glass {
            keycap.glassEffect(.regular.tint(glassTint), in: shape)
        }
        else {
            keycap
        }
    }

    // MARK: - Styles
    @ViewBuilder
    private var surface: some View {
        switch style {
        case .mechanical: mechanical
        case .raised: raised
        case .flat: face(keyFill)
        case .floating: floating
        case .outline: outline
        case .underline: underline
        case .glass:
            // Native glass desaturates in the nonactivating keyboard panel.
            face(keyFill.opacity(glassFaceOpacity))
        case .soft: soft
        case .inset: inset
        case .bold: face(keyFill)
        }
    }

    // MARK: - Mechanical
    /// Keep the ledge inside the key's bounds, even at the smallest keyboard scale.
    private var skirtHeight: CGFloat {
        style == .mechanical && !isPressed ? KeyboardDesign.Metrics.keySkirtHeight * scale : 0
    }

    private var mechanical: some View {
        let inset = KeyboardDesign.Metrics.keyFaceInset * scale
        return ZStack {
            shape.fill(ledgeColor)

            face(keyFill)
                .padding(.horizontal, inset)
                .padding(.top, inset / 2)
                .padding(.bottom, inset / 2 + skirtHeight)
        }
    }

    // Shadows are shape styles on the fill rather than `.shadow` modifiers, so dozens of
    // keys don't each render an offscreen blur layer.

    /// A face with a thin drop edge and soft shadow.
    private var raised: some View {
        face(keyFill).background {
            if !isPressed {
                shape
                    .fill(
                        palette.keyEdge.shadow(.drop(color: palette.keyShadow, radius: 1.5, y: 1))
                    )
                    .offset(y: 1)
            }
        }
    }

    /// A face lifted off the chassis by a diffused shadow.
    private var floating: some View {
        face(
            keyFill.shadow(
                .drop(
                    color: palette.keyShadow,
                    radius: isPressed ? 1 : 5,
                    y: isPressed ? 0 : 3
                )
            )
        )
    }

    /// A transparent key defined by its border; keys with their own color stay filled.
    private var outline: some View {
        face(fill ?? (role == .returnKey ? keyFill : .clear))
    }

    /// A face with a bar along its bottom edge that carries the key's state color.
    private var underline: some View {
        face(keyFill)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(accentColor ?? palette.label.opacity(0.14))
                    .frame(height: accentColor == nil ? 2 : 3)
            }
            .clipShape(shape)
    }

    /// A face lit from the top left, with a highlight and a shadow on opposite sides.
    private var soft: some View {
        face(
            keyFill
                .shadow(
                    .drop(
                        color: isPressed ? .clear : highlightColor,
                        radius: 2.5,
                        x: -1.5,
                        y: -1.5
                    )
                )
                .shadow(
                    .drop(
                        color: palette.keyShadow,
                        radius: isPressed ? 1 : 3,
                        x: isPressed ? 0.5 : 1.5,
                        y: isPressed ? 0.5 : 2
                    )
                )
        )
    }

    /// A face carved into the chassis by an inner shadow that deepens when pressed.
    private var inset: some View {
        face(
            keyFill.shadow(
                .inner(
                    color: palette.keyEdge,
                    radius: isPressed ? 3 : 1.5,
                    y: isPressed ? 2 : 1
                )
            )
        )
    }

    /// The key shape filled with `style`, with the hover, press, or latch tint on top.
    private func face(_ style: some ShapeStyle) -> some View {
        shape
            .fill(style)
            .overlay {
                if let tint { shape.fill(tint) }
            }
    }

    // MARK: - Colors
    private var keyFill: Color { fill ?? palette.fill(for: role) }

    private var ledgeColor: Color {
        if palette.colorScheme == .dark { return keyFill.mix(with: .black, by: 0.30) }
        return keyFill.mix(with: role == .returnKey ? .black : palette.label, by: 0.24)
    }

    private var glassFaceOpacity: Double {
        if reduceTransparency || emphasizesBorders { return 1 }
        if fill != nil { return 0.65 }
        return role == .returnKey ? 0.9 : 0.5
    }

    private var glassTint: Color? {
        fill ?? (role == .returnKey ? keyFill : nil)
    }

    private var highlightColor: Color {
        .white.opacity(palette.colorScheme == .dark ? 0.06 : 0.9)
    }

    private var emphasizesBorders: Bool {
        contrast == .increased || palette.emphasizesBorders
    }

    private var tint: Color? {
        if isPressed { return palette.active.opacity(0.24) }
        // Keys with their own color keep it while latched; the border marks them instead.
        if isActive, fill == nil { return palette.active.opacity(0.16) }
        if isHovered { return palette.label(for: role).opacity(0.10) }
        return nil
    }

    private var accentColor: Color? {
        if isActive || isPressed { return palette.active }
        if isDeadKey { return palette.deadKey }
        return nil
    }

    private var borderColor: Color? {
        if style == .underline { return emphasizesBorders ? palette.label.opacity(0.55) : nil }
        if let accentColor { return accentColor }
        if emphasizesBorders { return palette.label.opacity(0.55) }
        if isHovered && style != .bold { return palette.label.opacity(0.4) }
        switch style {
        case .raised: return palette.border
        case .outline: return palette.label.opacity(0.24)
        case .bold: return palette.label.opacity(isHovered ? 0.85 : 0.6)
        case .glass: return palette.label.opacity(0.08)
        default: return nil
        }
    }

    private var borderWidth: CGFloat {
        if style == .bold { return accentColor == nil ? 2 : 3 }
        if emphasizesBorders || isDeadKey { return 2 }
        return accentColor == nil ? 1 : 1.5
    }
}
