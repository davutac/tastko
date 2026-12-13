import SwiftUI

// MARK: - FunctionToolbarView
struct FunctionToolbarView: View {
    let scale: CGFloat
    @Environment(\.keyboardService) private var keyboardService
    @Environment(\.keyInputController) private var input

    // MARK: - Body
    var body: some View {
        HStack(spacing: 4 * scale) {
            ForEach(
                FunctionToolbarItem.items(
                    functionIsActive: keyboardService.heldModifiers.contains(.function)
                        || keyboardService.latchedModifiers.contains(.function)
                )
            ) { item in
                FunctionToolbarItemButton(item: item, scale: scale)
            }
        }
        .padding(.horizontal, KeyboardDesign.Metrics.panelInset + KeyboardDesign.Metrics.keyInset)
        .padding(.vertical, KeyboardDesign.Metrics.functionToolbarVerticalInset * scale)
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

    // MARK: - Body
    var body: some View {
        Button {
            input.press(item)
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
                isExternallyPressed: keyboardService.physicalKeyboard.isPressed(item)
            )
        )
        .help(item.title)
        .accessibilityLabel(item.title)
        .accessibilityIdentifier("function-toolbar-\(item.id)")
    }
}
