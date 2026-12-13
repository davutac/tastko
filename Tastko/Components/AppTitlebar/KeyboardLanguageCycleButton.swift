import SwiftUI

// MARK: - KeyboardLanguageCycleButton
struct KeyboardLanguageCycleButton: View {
    @Environment(\.keyboardLanguageService) private var keyboardLanguageService
    @Environment(\.soundService) private var soundService
    @Environment(\.controlSize) private var controlSize

    // MARK: - Body
    var body: some View {
        Button {
            soundService.play(.keyPress)
            keyboardLanguageService.selectNextLanguage()
        } label: {
            HStack(spacing: 5) {
                if controlSize != .small {
                    Image(systemName: "globe")
                        .accessibilityHidden(true)
                }
                Text(title)
                    .font(KeyboardDesign.Typography.title)
            }
        }
        .disabled(keyboardLanguageService.languages.isEmpty)
        .accessibilityLabel(helpText)
        .accessibilityIdentifier("keyboard-language")
        .accessibilityHint("Switches to the next enabled keyboard language")
        .help(helpText)
    }

    // MARK: - Text
    private var title: String {
        keyboardLanguageService.selectedLanguage?.shortTitle ?? "--"
    }

    private var helpText: String {
        guard let selectedLanguage = keyboardLanguageService.selectedLanguage else {
            return "Keyboard language"
        }

        return "Keyboard language: \(selectedLanguage.name)"
    }
}
