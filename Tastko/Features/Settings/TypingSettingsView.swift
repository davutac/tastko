import Defaults
import SwiftUI

// MARK: - Typing Settings
struct TypingSettingsView: View {
    @Default(.swipeTypingEnabled) private var swipeTypingEnabled
    @Default(.keyActivation) private var keyActivation
    @Default(.keyRightClick) private var keyRightClick
    @Default(.keyDwellEnabled) private var keyDwellEnabled
    @Default(.keyDwellDuration) private var keyDwellDuration
    @Default(.keyDwellTolerance) private var keyDwellTolerance
    @Default(.sentenceCapitalization) private var sentenceCapitalization
    @Default(.punctuationSpacing) private var punctuationSpacing

    // MARK: - Body
    var body: some View {
        Form {
            keyPressSettings
                .id(SettingsSection.presses)
            pointerSettings
                .id(SettingsSection.pointer)
            writingSettings
                .id(SettingsSection.writing)
            ButtonSoundSettingsView()
                .id(SettingsSection.sounds)
        }
        .formStyle(.grouped)
        .toggleStyle(.switch)
    }

    // MARK: - Key Presses
    private var keyPressSettings: some View {
        Section {
            Picker("Enter keys", selection: $keyActivation) {
                Text("Follow macOS").tag(KeyActivation.system)
                Text("On mouse down").tag(KeyActivation.mouseDown)
                Text("On mouse up").tag(KeyActivation.mouseUp)
            }
            .accessibilityLabel("Enter keys")
            .help("Hold to repeat on mouse down. With mouse up, drag off a key to cancel.")
            Picker("Right-click", selection: $keyRightClick) {
                Text("Follow macOS").tag(KeyRightClick.system)
                Text("Select key").tag(KeyRightClick.primary)
                Text("Select shifted key").tag(KeyRightClick.shifted)
                Text("Ignore").tag(KeyRightClick.disabled)
            }
            .accessibilityLabel("Right-click")
        } header: {
            Text(SettingsSection.presses.rawValue)
        } footer: {
            Text(
                "“Follow macOS” uses your Accessibility Keyboard settings. Double-click a modifier to lock it, then click once to release it."
            )
        }
    }

    // MARK: - Pointer Input
    private var pointerSettings: some View {
        Section(SettingsSection.pointer.rawValue) {
            SettingsToggleRow(title: "Select keys by dwelling", isOn: $keyDwellEnabled) {
                Text(
                    "Rest the pointer on a key to select it once. Leave this off if macOS Dwell already clicks for you."
                )
            }
            .accessibilityIdentifier("settings.key-dwell")
            if keyDwellEnabled {
                SettingsStepperRow(
                    title: "Dwell time",
                    value: $keyDwellDuration,
                    range: 0.3...5,
                    step: 0.1,
                    valueText: Text(
                        "\(keyDwellDuration, format: .number.precision(.fractionLength(1))) s"
                    ),
                    accessibilityTitle: "Key dwell time"
                )
                SettingsStepperRow(
                    title: "Movement tolerance",
                    value: $keyDwellTolerance,
                    range: 0...40,
                    step: 1,
                    valueText: Text("\(keyDwellTolerance, format: .number) pt"),
                    detail: "Moving farther restarts the timer."
                )
            }
            SettingsToggleRow(title: "Swipe typing", isOn: $swipeTypingEnabled) {
                Text(
                    "Drag through the letters of an English or German word, then release to type it."
                )
            }
            .accessibilityIdentifier("settings.swipe-typing")
            if swipeTypingEnabled {
                Text(
                    "Letter taps type on release. With mouse-down entry, hold a letter still to repeat it. Use the hand button on the keyboard to turn swiping on or off."
                )
                .font(.callout)
                .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Writing
    private var writingSettings: some View {
        Section {
            Picker("Capitalize sentences", selection: $sentenceCapitalization) {
                writingOptions
            }
            .accessibilityLabel("Capitalize sentences")
            Picker("Adjust punctuation spacing", selection: $punctuationSpacing) {
                writingOptions
            }
            .accessibilityLabel("Adjust punctuation spacing")
        } header: {
            Text(SettingsSection.writing.rawValue)
        } footer: {
            Text(
                "Applies at the end of a line in readable text fields. Shortcuts and macros stay unchanged."
            )
        }
    }

    // MARK: - Writing Options
    @ViewBuilder private var writingOptions: some View {
        Text("Follow macOS").tag(KeyboardWritingPreference.system)
        Text("On").tag(KeyboardWritingPreference.on)
        Text("Off").tag(KeyboardWritingPreference.off)
    }
}
