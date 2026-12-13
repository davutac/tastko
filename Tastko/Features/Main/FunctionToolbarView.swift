import GameController
import SwiftUI

// MARK: - FunctionToolbarView
struct FunctionToolbarView: View {
    let scale: CGFloat
    @Environment(\.keyboardService) private var keyboardService
    @AppStorage("com.apple.keyboard.fnState") private var standardKeys = false
    @State private var keyMap = FunctionKeyMap.fallback

    // MARK: - Body
    var body: some View {
        HStack(spacing: 4 * scale) {
            ForEach(
                FunctionToolbarItem.items(
                    functionIsActive: keyboardService.effectiveModifiers.contains(.function),
                    standardKeys: standardKeys,
                    map: keyMap
                )
            ) { item in
                FunctionToolbarItemButton(item: item, scale: scale)
            }
        }
        .modifier(KeycapGroup())
        .padding(.horizontal, KeyboardDesign.Metrics.panelInset + KeyboardDesign.Metrics.keyInset)
        .padding(.vertical, KeyboardDesign.Metrics.functionToolbarVerticalInset * scale)
        .onAppear { keyMap = .connected() }
        .onReceive(NotificationCenter.default.publisher(for: .GCKeyboardDidConnect)) { _ in
            keyMap = .connected()
        }
        .onReceive(NotificationCenter.default.publisher(for: .GCKeyboardDidDisconnect)) { _ in
            keyMap = .connected()
        }
    }
}

// MARK: - FunctionToolbarItemButton
/// Observes only its own physical key/control state so unrelated physical keystrokes never
/// invalidate the toolbar.
private struct FunctionToolbarItemButton: View {
    let item: FunctionToolbarItem
    let scale: CGFloat
    @Environment(\.keyboardService) private var keyboardService
    @Environment(\.keyInputController) private var input
    @State private var pressedButton: KeyMouseButton?

    // MARK: - Body
    var body: some View {
        let button = item.button
        Button {
            input.activate(button, with: .leftClick)
        } label: {
            if let symbol = item.symbol {
                Image(systemName: symbol)
            }
            else {
                Text(item.title)
            }
        }
        .buttonStyle(
            .keycap(
                scale: scale,
                fillsWidth: true,
                isExternallyPressed: pressedButton != nil
                    || keyboardService.physicalKeyboard.isPressed(item)
            )
        )
        .overlay {
            KeyMouseEventView(
                pressedButton: $pressedButton,
                mousePressed: { input.press(button, with: $0.actionTrigger) },
                mouseReleasedInside: { _ in input.release(button) },
                mouseCancelled: { input.cancel(button) }
            )
            .accessibilityHidden(true)
        }
        .modifier(KeyDwell(button: button, pressed: pressedButton != nil))
        .onDisappear { input.cancel(button) }
        .onChange(of: keyboardService.inputSession) {
            input.cancel(button)
            pressedButton = nil
        }
        .help(item.title)
        .accessibilityLabel(item.title)
        .accessibilityIdentifier("function-toolbar-\(item.id)")
    }
}
