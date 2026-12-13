import Carbon
import Foundation

// MARK: - KeyboardWritingAssistance
/// Makes optional corrections only for ordinary character keys at a readable insertion point.
/// App shortcuts and Panel Editor recordings always retain their own event sequence.
@MainActor
struct KeyboardWritingAssistance {
    let preferences: () -> KeyboardWritingOptions
    let capture: (String) -> PredictionContext?

    // MARK: - Focused Editor
    static let system = Self(
        preferences: { .current },
        capture: { language in
            let accessibility = AccessibilityService.shared
            guard !IsSecureEventInputEnabled(),
                let target = try? accessibility.focusedKeyboardTarget(),
                case .readable(let context) = accessibility.predictionSnapshot(
                    for: target,
                    language: language
                )
            else { return nil }
            return context
        }
    )

    // MARK: - Adjustment
    func prepare(
        _ stroke: KeyStroke,
        keyboard: KeyboardService,
        labels: KeyboardLayoutTranslator,
        language: String
    ) throws -> KeyStroke {
        let options = preferences()
        guard options.isEnabled, !keyboard.isScreenLocked, !labels.isComposing,
            stroke.modifiers.subtracting([.shift, .capsLock]).isEmpty,
            let label = labels.label(for: stroke), !label.isDeadKey,
            label.title.count == 1, let character = label.title.first,
            let context = capture(language), context.source == .accessibility,
            context.input.isAtLineEnd
        else { return stroke }
        let adjustment = options.adjustment(
            before: character,
            following: context.input.context,
            language: language
        )
        if adjustment.space != .unchanged {
            // Validate both the field and the cursor again immediately before editing.
            guard capture(language) == context else { return stroke }
            try keyboard.insertPrediction(
                adjustment.space == .insert ? " " : "",
                deletingBackward: adjustment.space == .remove ? 1 : 0,
                into: context.target
            )
        }
        guard adjustment.addShift, stroke.modifiers.isEmpty,
            let upper = labels.label(for: KeyStroke(stroke.key, modifiers: .shift)),
            upper.title.lowercased() == label.title.lowercased()
        else { return stroke }
        return KeyStroke(stroke.key, modifiers: .shift)
    }
}
