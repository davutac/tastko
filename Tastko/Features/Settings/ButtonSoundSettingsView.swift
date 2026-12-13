import Defaults
import SwiftUI
import UniformTypeIdentifiers

// MARK: - ButtonSoundSettingsView
struct ButtonSoundSettingsView: View {
    @Default(.buttonSound) private var buttonSound
    @Default(.customButtonSound) private var customButtonSound
    @Environment(\.soundService) private var soundService
    @State private var isChoosingFile = false
    @State private var importError: String?

    // MARK: - Body
    var body: some View {
        Section(SettingsSection.sounds.rawValue) {
            LabeledContent("Key sound") {
                HStack {
                    soundPicker
                        .labelsHidden()
                    Button("Preview sound", systemImage: "play.fill") {
                        soundService.play(.keyPress)
                    }
                    .labelStyle(.iconOnly)
                    .help("Preview sound")
                    .disabled(buttonSound == .none)
                    .accessibilityIdentifier("settings.preview-sound")
                }
            }
            LabeledContent {
                Button("Choose Sound File…") {
                    isChoosingFile = true
                }
            } label: {
                Text("Custom sound")
                if let customButtonSound {
                    Text(customButtonSound.displayName)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(customButtonSound.displayName)
                }
                else {
                    Text("Choose an audio clip up to one second long.")
                }
            }
        }
        .fileImporter(
            isPresented: $isChoosingFile,
            allowedContentTypes: [.audio],
            onCompletion: importSound
        )
        .alert(
            "Couldn’t import sound",
            isPresented: Binding(
                get: { importError != nil },
                set: { if !$0 { importError = nil } }
            )
        ) {
            Button("OK", role: .cancel) { importError = nil }
        } message: {
            Text(importError ?? "Choose a different audio file.")
        }
    }

    // MARK: - Sound Picker
    private var soundPicker: some View {
        Picker("Key sound", selection: $buttonSound) {
            Text(ButtonSound.none.title).tag(ButtonSound.none)
            Text(ButtonSound.keyClick.title).tag(ButtonSound.keyClick)

            Section("Mechanical switches") {
                ForEach(ButtonSound.mechanicalSwitches, id: \.self) { sound in
                    Text(sound.title).tag(sound)
                }
            }

            if customButtonSound != nil {
                Section {
                    Text(ButtonSound.custom.title).tag(ButtonSound.custom)
                }
            }
        }
    }

    // MARK: - Import
    private func importSound(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            try soundService.importButtonSound(from: url)
        }
        catch {
            importError = error.localizedDescription
        }
    }
}
