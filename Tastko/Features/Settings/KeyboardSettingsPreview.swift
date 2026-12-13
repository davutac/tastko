import SwiftUI

// MARK: - KeyboardSettingsPreview
/// A small pressable keyboard drawn with the current palette and keycap settings.
struct KeyboardSettingsPreview: View {
    @Environment(\.keyboardPalette) private var palette

    // MARK: - Body
    var body: some View {
        GeometryReader { proxy in
            let unit = min(proxy.size.width / 13, proxy.size.height / 3)
            keys(unit: unit)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(13.0 / 3.0, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .padding(12)
        .background(palette.chassis, in: .rect(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(palette.border, lineWidth: 1)
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Keyboard preview")
        .accessibilityIdentifier("appearance.preview")
    }

    // MARK: - Sample Rows
    private func keys(unit: CGFloat) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                SampleKey("esc", width: 1.5, unit: unit, role: .control)
                ForEach(Array("QWERTYUIOP"), id: \.self) { SampleKey(String($0), unit: unit) }
                SampleKey("⌫", width: 1.5, unit: unit, role: .control)
            }
            HStack(spacing: 0) {
                SampleKey("⇧", width: 2, unit: unit, role: .control, isActive: true)
                ForEach(Array("ASDFGHJK"), id: \.self) { SampleKey(String($0), unit: unit) }
                SampleKey("´", unit: unit, isDeadKey: true)
                SampleKey("↩", width: 2, unit: unit, role: .returnKey)
            }
            HStack(spacing: 0) {
                SampleKey("fn", width: 1.5, unit: unit, role: .control)
                SampleKey("⌥", width: 1.25, unit: unit, role: .control)
                SampleKey("⌘", width: 1.25, unit: unit, role: .control)
                SampleKey("space", width: 5, unit: unit)
                ForEach(Array("←↑↓→"), id: \.self) {
                    SampleKey(String($0), unit: unit, role: .control)
                }
            }
        }
        .modifier(KeycapGroup())
    }
}

// MARK: - ThemeSwatch
/// A theme's chassis and keys; adaptive themes show their light and dark palettes side by side.
struct ThemeSwatch: View {
    let theme: KeyboardTheme

    // MARK: - Body
    var body: some View {
        GeometryReader { proxy in
            let unit = min(40, proxy.size.width / 5)
            HStack(spacing: 0) {
                if let light = theme.light {
                    SwatchKeys(unit: unit)
                        .keyboardPalette(light)
                }
                if let dark = theme.dark {
                    SwatchKeys(unit: unit)
                        .keyboardPalette(dark)
                }
            }
        }
    }
}

// MARK: - SwatchKeys
/// A plain and a latched key on the palette's chassis, filling the swatch.
struct SwatchKeys: View {
    let unit: CGFloat
    @Environment(\.keyboardPalette) private var palette

    // MARK: - Body
    var body: some View {
        HStack(spacing: 0) {
            SampleKey("A", unit: unit)
            SampleKey("⇧", unit: unit, role: .control, isActive: true)
        }
        .modifier(KeycapGroup())
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.chassis)
    }
}

// MARK: - SampleKey
/// A single preview key that shows hover and press states like a real keycap.
struct SampleKey: View {
    let title: String
    let width: CGFloat
    let unit: CGFloat
    let role: KeycapRole
    let isActive: Bool
    let isDeadKey: Bool
    @Environment(\.keycapCorners) private var corners
    @GestureState private var isPressed = false
    @State private var isHovered = false

    // MARK: - Initialization
    init(
        _ title: String,
        width: CGFloat = 1,
        unit: CGFloat = 46,
        role: KeycapRole = .typing,
        isActive: Bool = false,
        isDeadKey: Bool = false
    ) {
        self.title = title
        self.width = width
        self.unit = unit
        self.role = role
        self.isActive = isActive
        self.isDeadKey = isDeadKey
    }

    // MARK: - Body
    var body: some View {
        let scale = unit / 40
        KeycapSurface(
            shape: KeycapShape(cornerRadius: corners.radius * scale),
            role: role,
            scale: scale,
            isPressed: isPressed,
            isHovered: isHovered,
            isActive: isActive,
            isDeadKey: isDeadKey
        ) {
            Text(title)
                .font(KeyboardDesign.Typography.key(size: unit * 0.38, height: unit))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(KeyboardDesign.Metrics.keyInset * scale)
        .scaleEffect(isPressed ? 0.98 : 1)
        .offset(y: isPressed ? 1 : 0)
        .frame(width: unit * width, height: unit)
        .contentShape(.rect)
        .onHover { isHovered = $0 }
        .gesture(
            DragGesture(minimumDistance: 0)
                .updating($isPressed) { _, isPressed, _ in isPressed = true }
        )
        .transaction { $0.animation = nil }
    }
}
