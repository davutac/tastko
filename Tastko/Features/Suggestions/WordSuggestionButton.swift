import SwiftUI

// MARK: - WordSuggestionButton
struct WordSuggestionButton: View {
    let word: String
    let index: Int
    let service: TextPredictionService
    @Environment(\.soundService) private var soundService

    @State private var pressedButton: KeyMouseButton?
    @State private var isPressActive = false
    @State private var isHovered = false

    // MARK: - Body
    var body: some View {
        WordSuggestionKeycap(
            word: word,
            typedPrefix: service.typedPrefix,
            isPressed: pressedButton == .left,
            isHovered: isHovered
        )
        .scaleEffect(pressedButton == .left ? 0.97 : 1)
        .animation(nil, value: pressedButton)
        .overlay {
            KeyMouseEventView(
                pressedButton: $pressedButton,
                mousePressed: beginPress,
                mouseReleasedInside: releasePress,
                mouseCancelled: cancelPress
            )
            .accessibilityHidden(true)
        }
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Insert \(word)")
        .accessibilityIdentifier("prediction-\(index)")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction {
            soundService.play(.keyPress)
            service.accept(word: word)
        }
        .onDisappear(perform: cancelPress)
    }

    // MARK: - Press Lifecycle
    private func beginPress(_ button: KeyMouseButton) {
        guard button == .left, !isPressActive else { return }
        isPressActive = true
        soundService.play(.keyPress)
        service.accept(word: word)
    }

    // MARK: - Release
    private func releasePress(_ button: KeyMouseButton) {
        guard button == .left else { return }
        cancelPress()
    }

    // MARK: - Cancellation
    private func cancelPress() {
        isPressActive = false
    }
}

// MARK: - WordSuggestionKeycap
struct WordSuggestionKeycap: View {
    let word: String
    let typedPrefix: String
    var isPressed = false
    var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.keyboardPalette) private var palette
    @Environment(\.keycapCorners) private var corners
    @Environment(\.controlSize) private var controlSize

    // MARK: - Body
    var body: some View {
        KeycapSurface(
            shape: KeycapShape(cornerRadius: corners.radius),
            isPressed: isPressed,
            isHovered: isHovered
        ) {
            suggestionLabel
                .contentTransition(reduceMotion ? .identity : .opacity)
                .font(KeyboardDesign.Typography.suggestion)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .animation(
                    reduceMotion ? nil : .easeOut(duration: 0.14),
                    value: typedPrefix
                )
                .padding(
                    .horizontal,
                    controlSize == .small ? 8 : KeyboardDesign.Metrics.suggestionInset
                )
                .frame(height: KeyboardDesign.Metrics.suggestionHeight)
        }
    }

    // MARK: - Completion Highlight
    private var suggestionLabel: Text {
        guard !typedPrefix.isEmpty else {
            return Text(word).font(KeyboardDesign.Typography.suggestionCompletion)
        }
        guard
            let prefixRange = word.range(
                of: typedPrefix,
                options: [.anchored, .caseInsensitive]
            )
        else { return Text(word) }
        let prefix = Text(String(word[..<prefixRange.upperBound]))
            .font(KeyboardDesign.Typography.suggestionPrefix)
            .foregroundStyle(palette.secondaryLabel)
        let completion = Text(String(word[prefixRange.upperBound...]))
            .font(KeyboardDesign.Typography.suggestionCompletion)
        return Text("\(prefix)\(completion)")
    }
}
