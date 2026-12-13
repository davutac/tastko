import Defaults
import FoundationModels
import SwiftUI

// MARK: - Sentence Prompt Settings
struct SentencePromptSettingsView: View {
    var revealPrompt = false
    @Default(.sentenceCompletionSystemPrompt) private var customPrompt
    @Environment(\.floatingWindowController) private var floatingWindowController
    @State private var isExpanded = false
    @State private var usage: (count: Int, limit: Int)?
    @FocusState private var editorFocused: Bool

    // MARK: - Body
    var body: some View {
        Section {
            DisclosureGroup(isExpanded: $isExpanded) {
                promptEditor
            } label: {
                HStack {
                    Text(usesDefault ? "Default instructions" : "Custom instructions")
                    Spacer()
                    if let usage {
                        Text("\(usage.count) / \(usage.limit) tokens")
                            .monospacedDigit()
                            .font(.callout)
                            .foregroundStyle(
                                usage.count > usage.limit ? Color.red : Color.secondary
                            )
                    }
                }
            }
            .accessibilityIdentifier("ai.prompt-disclosure")
            if let usage, usage.count > usage.limit {
                Label(
                    "Shorten the prompt or reset it to resume suggestions.",
                    systemImage: "exclamationmark.triangle"
                )
                .font(.callout)
                .foregroundStyle(.red)
            }
        } header: {
            Text(SettingsSection.prompt.rawValue)
        } footer: {
            if isExpanded {
                Text(
                    "Changes save automatically. Leave this blank to use the default prompt. Completions always keep your original text."
                )
            }
        }
        .onChange(of: revealPrompt, initial: true) {
            if revealPrompt { isExpanded = true }
        }
        .task(id: customPrompt) {
            usage = nil
            do {
                try await Task.sleep(for: .milliseconds(250))
                let result = try await Self.measure(customPrompt)
                try Task.checkCancellation()
                usage = result
            }
            catch {}
        }
        .onChange(of: customPrompt) {
            floatingWindowController.sentenceService?.instructionsDidChange()
        }
    }

    // MARK: - Prompt Editor
    @ViewBuilder private var promptEditor: some View {
        TextField(
            "Sentence completion system prompt",
            text: $customPrompt,
            prompt: Text(SentenceCompletionPrompt.instructions),
            axis: .vertical
        )
        .font(.body)
        .textFieldStyle(.plain)
        .labelsHidden()
        .lineLimit(4...8)
        .focused($editorFocused)
        .accessibilityLabel("Sentence completion system prompt")
        .accessibilityHint("Leave empty to use the default prompt")
        .accessibilityIdentifier("ai.sentence-system-prompt")

        HStack {
            Spacer()
            if usesDefault {
                Button("Edit Default Prompt") {
                    customPrompt = SentenceCompletionPrompt.instructions
                    editorFocused = true
                }
            }
            else {
                Button("Reset to Default") { customPrompt = "" }
            }
        }
    }

    private var usesDefault: Bool {
        customPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: - Prompt Usage
    @concurrent private static func measure(_ prompt: String) async throws -> (
        count: Int, limit: Int
    ) {
        let model = SystemLanguageModel.default
        let count = try await model.tokenCount(
            for: Instructions(SentenceCompletionPrompt.resolvedInstructions(prompt))
        )
        return (count, AppleCompletionBudget.instructionLimit(for: model.contextSize))
    }
}
