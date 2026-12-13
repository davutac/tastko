import SwiftUI

// MARK: - Settings Stepper Row
/// The slider covers the full range. The stepper makes precise changes without dragging.
struct SettingsStepperRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let valueText: Text
    var accessibilityTitle: String?
    var detail: String?

    // MARK: - Body
    var body: some View {
        LabeledContent {
            HStack(spacing: 8) {
                Slider(value: $value, in: range, step: step) {
                    Text(accessibilityTitle ?? title)
                }
                .labelsHidden()
                .accessibilityValue(valueText)
                .frame(minWidth: 100, idealWidth: 160, maxWidth: 190)
                valueText
                    .monospacedDigit()
                    .frame(minWidth: 52, alignment: .trailing)
                    .accessibilityHidden(true)
                Stepper(accessibilityTitle ?? title, value: $value, in: range, step: step)
                    .labelsHidden()
                    .accessibilityValue(valueText)
            }
        } label: {
            Text(title)
            if let detail { Text(detail) }
        }
    }
}
