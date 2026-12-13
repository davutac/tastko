import Defaults
import SwiftUI

// MARK: - Typing Settings
@MainActor
struct TypingSettingsView: View {
    @Default(.textPredictionEnabled) private var textPredictionEnabled
    @Default(.swipeTypingEnabled) private var swipeTypingEnabled
    @Default(.keyActivation) private var keyActivation
    @Default(.keyRightClick) private var keyRightClick
    @Default(.keyDwellEnabled) private var keyDwellEnabled
    @Default(.keyDwellDuration) private var keyDwellDuration
    @Default(.keyDwellTolerance) private var keyDwellTolerance
    @Default(.sentenceCapitalization) private var sentenceCapitalization
    @Default(.punctuationSpacing) private var punctuationSpacing
    @Environment(\.floatingWindowController) private var floatingWindowController
    @Environment(\.textPredictionService) private var textPredictionService

    // MARK: - Body
    var body: some View {
        Form {
            SettingsPaneHeader(pane: .typing)

            Section {
                Picker("Enter keys", selection: $keyActivation) {
                    Text("Follow macOS").tag(KeyActivation.system)
                    Text("On mouse down").tag(KeyActivation.mouseDown)
                    Text("On mouse up").tag(KeyActivation.mouseUp)
                }
                Picker("Right-click", selection: $keyRightClick) {
                    Text("Follow macOS").tag(KeyRightClick.system)
                    Text("Select key").tag(KeyRightClick.primary)
                    Text("Select shifted key").tag(KeyRightClick.shifted)
                    Text("Ignore").tag(KeyRightClick.disabled)
                }
            } header: {
                Text("Key presses")
            } footer: {
                Text(
                    "Follow macOS uses your Accessibility Keyboard settings. Click a modifier once for the next key or double-click to lock it. Click again to release it."
                )
            }

            dwellSettings

            Section {
                Picker("Capitalize sentences", selection: $sentenceCapitalization) {
                    writingOptions
                }
                Picker("Adjust punctuation spacing", selection: $punctuationSpacing) {
                    writingOptions
                }
            } header: {
                Text("Writing")
            } footer: {
                Text(
                    "Applies at the end of a line in readable text fields. Shortcuts and macros keep their original input."
                )
            }

            Section {
                Toggle("Suggest words while typing", isOn: $textPredictionEnabled)
                LabeledContent("Prediction model") {
                    Text(textPredictionService.modelStatus)
                        .multilineTextAlignment(.trailing)
                }
            } header: {
                Text("Predictions")
            } footer: {
                Text("Suggestions appear above the keyboard. Click one to insert it.")
            }

            Section {
                Toggle("Type words by swiping across letters", isOn: $swipeTypingEnabled)
            } header: {
                Text("Swipe Typing")
            } footer: {
                Text(
                    """
                    Press the first letter of a word, move through its letters, and release. \
                    Suggestions show other matches in English and German. Letter taps type \
                    on release. With mouse-down entry, hold a letter still to repeat it. \
                    The hand button in the title bar also switches swipe typing on or off.
                    """
                )
            }

            ButtonSoundSettingsView()
        }
        .formStyle(.grouped)
        .toggleStyle(.switch)
        .onChange(of: textPredictionEnabled) {
            floatingWindowController.updatePredictionLifecycle()
        }
    }

    // MARK: - Writing Preferences
    @ViewBuilder private var writingOptions: some View {
        Text("Follow macOS").tag(KeyboardWritingPreference.system)
        Text("On").tag(KeyboardWritingPreference.on)
        Text("Off").tag(KeyboardWritingPreference.off)
    }

    // MARK: - Key Dwell
    private var dwellSettings: some View {
        Section {
            Toggle("Select keys by dwelling", isOn: $keyDwellEnabled)
            if keyDwellEnabled {
                SettingsStepperRow(
                    title: "Dwell time",
                    value: $keyDwellDuration,
                    range: 0.3...5,
                    step: 0.1,
                    valueText: Text(
                        "\(keyDwellDuration, format: .number.precision(.fractionLength(1))) seconds"
                    )
                )
                SettingsStepperRow(
                    title: "Movement tolerance",
                    value: $keyDwellTolerance,
                    range: 0...40,
                    step: 1,
                    valueText: Text(
                        "\(keyDwellTolerance, format: .number.precision(.fractionLength(0))) points"
                    )
                )
            }
        } header: {
            Text("Dwell")
        } footer: {
            Text(
                "Rest the pointer on a key to select it once. Move away before selecting it again. Leave this off if macOS Dwell already clicks for you."
            )
        }
    }
}
