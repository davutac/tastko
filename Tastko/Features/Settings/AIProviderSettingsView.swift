import Defaults
import SwiftUI

// MARK: - Predictions and AI
struct AIProviderSettingsView: View {
    let service: AIProviderService
    var revealPrompt = false
    @Default(.textPredictionEnabled) private var textPredictionEnabled
    @Environment(\.floatingWindowController) private var floatingWindowController
    @Environment(\.textPredictionService) private var textPredictionService

    // MARK: - Body
    var body: some View {
        Form {
            wordPredictions
                .id(SettingsSection.words)

            if let error = service.persistence.error ?? service.storageError {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                    Button("Retry") { service.start() }
                }
            }
            Group {
                sentenceCompletions
                    .id(SettingsSection.sentences)
                ForEach(service.availableProviders) { provider in
                    AIProviderSettingsRow(service: service, provider: provider)
                        .id(SettingsSection.provider)
                }
                SentencePromptSettingsView(revealPrompt: revealPrompt)
                    .id(SettingsSection.prompt)
            }
            .disabled(service.persistence.container == nil)
        }
        .formStyle(.grouped)
        .toggleStyle(.switch)
        .pickerStyle(.menu)
        .onChange(of: textPredictionEnabled) {
            floatingWindowController.updatePredictionLifecycle()
        }
        .task {
            if service.persistence.container == nil { service.start() }
            await service.refreshProvidersWhileVisible()
        }
    }

    // MARK: - Word Predictions
    private var wordPredictions: some View {
        Section(SettingsSection.words.rawValue) {
            SettingsToggleRow(title: "Suggest words while typing", isOn: $textPredictionEnabled) {
                Text("Click a suggestion above the keyboard to insert it.")
            }
            .accessibilityIdentifier("settings.word-predictions")
            if textPredictionEnabled {
                LabeledContent("Prediction model") {
                    Text(textPredictionService.modelStatus)
                        .multilineTextAlignment(.trailing)
                }
            }
        }
    }

    // MARK: - Sentence Completions
    private var sentenceCompletions: some View {
        Section {
            Picker(
                "Active provider",
                selection: Binding(
                    get: { service.activeProvider },
                    set: { service.selectProvider($0) }
                )
            ) {
                Text("Off").tag(nil as AIProviderID?)
                ForEach(service.availableProviders) { provider in
                    Text(provider.name).tag(Optional(provider))
                }
            }
            .accessibilityLabel("Active provider for sentence completions")
            .accessibilityIdentifier("ai.active-provider")
        } header: {
            Text(SettingsSection.sentences.rawValue)
        } footer: {
            if !textPredictionEnabled {
                Text("Turn on “Suggest words while typing” to use sentence completions.")
            }
            else {
                Text(
                    "Choose a provider to finish sentences on this Mac. Choose Off to keep only word suggestions."
                )
            }
        }
    }
}
