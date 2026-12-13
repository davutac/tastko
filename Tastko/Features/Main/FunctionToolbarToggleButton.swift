import SwiftUI

// MARK: - FunctionToolbarToggleButton
struct FunctionToolbarToggleButton: View {
    @Environment(\.floatingWindowController) private var floatingWindowController
    @Environment(\.soundService) private var soundService
    @Environment(\.controlSize) private var controlSize

    // MARK: - Body
    var body: some View {
        Button {
            soundService.play(.keyPress)
            floatingWindowController.toggleFunctionToolbar()
        } label: {
            HStack(spacing: 5) {
                if controlSize != .small {
                    Text("fn")
                        .font(KeyboardDesign.Typography.title)
                }
                Image(
                    systemName: floatingWindowController.isFunctionToolbarVisible
                        ? "chevron.up" : "chevron.down"
                )
                .imageScale(.small)
            }
        }
        .help(label)
        .accessibilityLabel(label)
        .accessibilityValue(floatingWindowController.isFunctionToolbarVisible ? "Shown" : "Hidden")
        .accessibilityIdentifier("function-toolbar-toggle")
    }

    private var label: String {
        floatingWindowController.isFunctionToolbarVisible
            ? "Hide function toolbar" : "Show function toolbar"
    }
}
