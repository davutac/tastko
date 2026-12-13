import SwiftUI

// MARK: - Settings Toggle Row
/// Keep the switch named when the form renders its label and description separately.
struct SettingsToggleRow<Detail: View>: View {
    let title: LocalizedStringKey
    @Binding var isOn: Bool
    @ViewBuilder let detail: Detail

    // MARK: - Body
    var body: some View {
        Toggle(isOn: $isOn) {
            Text(title)
            detail
        }
        .accessibilityLabel(title)
    }
}
