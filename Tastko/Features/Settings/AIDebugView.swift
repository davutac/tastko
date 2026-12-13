#if DEBUG
    import SwiftUI

    // MARK: - AI Debug View
    struct AIDebugView: View {
        let service: AIProviderService
        @Binding var prompt: String
        let showProviderSettings: () -> Void
        @State private var output = ""
        @State private var error: String?
        @State private var resultSummary: String?
        @State private var elapsed: TimeInterval?
        @State private var task: Task<Void, Never>?

        // MARK: - Selection
        private var selected: AIProviderSelection? {
            service.activeProvider.flatMap { service.selections[$0] }
        }

        // MARK: - Body
        var body: some View {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Label(
                        selected.map {
                            "\($0.provider.name) · \($0.modelID ?? "Choose a model") · \($0.optionID ?? "Default")"
                        } ?? "No AI provider selected",
                        systemImage: selected == nil ? "power" : "cpu"
                    )
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("ai.debug.selection")
                    Spacer()
                    Button("Predictions & AI…", action: showProviderSettings)
                        .disabled(task != nil)
                }

                HStack(alignment: .top) {
                    GroupBox("Input") {
                        TextEditor(text: $prompt)
                            .font(.body)
                            .scrollContentBackground(.hidden)
                            .overlay(alignment: .topLeading) {
                                if prompt.isEmpty {
                                    Text("Enter a test prompt…")
                                        .foregroundStyle(.secondary)
                                        .padding(.leading, 5)
                                        .allowsHitTesting(false)
                                        .accessibilityHidden(true)
                                }
                            }
                            .padding(8)
                            .accessibilityLabel("Input")
                            .frame(maxHeight: .infinity)
                            .accessibilityIdentifier("ai.debug.input")
                    }
                    GroupBox("Output") {
                        ScrollView {
                            Text(output.isEmpty ? "Generated text appears here." : output)
                                .font(.body)
                                .textSelection(.enabled)
                                .foregroundStyle(output.isEmpty ? Color.secondary : Color.primary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 13)
                                .padding(.vertical, 8)
                                .accessibilityIdentifier("ai.debug.output")
                        }
                        .frame(maxHeight: .infinity)
                    }
                }
                .frame(maxHeight: .infinity)

                HStack {
                    if let elapsed {
                        Label(
                            "\(elapsed, format: .number.precision(.fractionLength(2))) s",
                            systemImage: "clock"
                        )
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if task != nil {
                        ProgressView().controlSize(.small)
                        Button("Cancel") { task?.cancel() }
                            .accessibilityIdentifier("ai.debug.cancel")
                    }
                    Button("Generate", systemImage: "arrow.up", action: generate)
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.return, modifiers: .command)
                        .disabled(
                            task != nil || selected == nil
                                || prompt.trimmingCharacters(in: .whitespacesAndNewlines)
                                    .isEmpty
                        )
                        .accessibilityIdentifier("ai.debug.generate")
                }
                if let resultSummary {
                    Text(resultSummary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let error {
                    Text(error)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("ai.debug.error")
                }
            }
            .scenePadding()
            .onDisappear { task?.cancel() }
        }

        // MARK: - Generate
        private func generate() {
            let request = AIGenerationRequest(prompt: prompt)
            output = ""
            error = nil
            resultSummary = nil
            elapsed = nil
            task = Task { @MainActor in
                let start = Date()
                defer {
                    elapsed = Date().timeIntervalSince(start)
                    task = nil
                }
                do {
                    let result = try await service.generate(request)
                    output = result.text
                    resultSummary =
                        "\(result.selection.provider.name) · \(result.selection.modelID ?? "") · \(result.selection.optionID ?? "Default")"
                }
                catch { self.error = error.localizedDescription }
            }
        }
    }
#endif
