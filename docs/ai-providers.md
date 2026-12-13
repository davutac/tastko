# AI providers

Settings → Predictions & AI → Sentence Completions offers Apple Foundation Model and Off. Generation runs
on-device, without CLI executables, subprocesses, authentication, or provider servers.
A saved legacy provider selection switches to Apple on startup; Off stays Off.

Apple Foundation Model runs on-device. With an active provider and text prediction
enabled, sentence completions begin while typing once at least three letters are
available. Requests contain up to 512 characters before the cursor. Word predictions
remain separate. Set the active provider to Off to disable sentence requests.

## Sentence completions

In Settings → Predictions & AI → Completion Prompt, expand the instructions to edit them.
The placeholder shows the default instructions. Leave the field blank to use them.
Any text other than whitespace replaces the instructions for all providers.
Changes save automatically in the app's preferences and cancel pending completions.
Use **Edit Default Prompt** to edit a copy, or **Reset to Default** to clear
the override. Response schemas and exact-prefix insertion checks remain enforced.

Apple counts input tokens for every request and reuses the instruction and
response-schema token counts while instructions remain unchanged. Concurrent
requests share that counting work; failures can be retried. This cache contains
no typed input or generated suggestions.
Instructions are limited to the smaller of 1,024 tokens or one quarter of the
model's context size. The combined budget reserves output space for one copy
of the input plus its ending, and 256 tokens of headroom. Oversized requests
fail with a clear error; custom instructions are never silently truncated.
Settings displays the instruction token count and limit.

`SentenceCompletionPrompt.swift` owns the shared completion instructions. The
request contains only the existing writing in a single `text` field. No cursor
metadata,
keyboard language, or word suggestions are sent; the model infers the language,
tone, and meaning from the writing and finishes the sentence naturally.
Apple receives the instructions through `LanguageModelSession` and returns a
native `@Generable` object with one `completedText` string. Only one sentence
suggestion is generated and displayed. The original text must be copied exactly
so the app can insert only the added ending. The default instructions measure 126
tokens, down from 245. Custom instructions remain verbatim.
See [sentence latency experiments](sentence-latency-experiments.md) for timings
and quality limits.
Model quality still varies: prefix/format checks reject malformed output, but do
not guarantee grammar or semantic quality.

The child window shows a spinner before the clickable sentence continuations
in a Liquid Glass container. Loading and suggestions can remain visible together. Suggestions animate in unless Reduce
Motion is enabled. Suggestion buttons size to their current text. Requests have a 30-second timeout; failures show an error message
with full details on hover. Failures are not retried and
providers are never switched automatically.

Sentence generation allows two requests in flight, with at least 250 ms between
request starts. Continued typing updates the queued context; each new request uses
the latest input, coalescing intermediate snapshots when both slots are occupied.
A usable result appears as soon as it finishes if its request is newer than the
last result shown and still matches the current text. It does not wait for a later
request to finish. Older requests are cancelled once a newer usable result appears,
and late older results cannot overwrite it. Only one suggestion is displayed.
Failed or empty results preserve any still-valid visible suggestion.
The last successful completion is cached in memory with its input, language, and
model selection. Returning to that input after a focus change or keyboard restart
restores the suggestions without a request. Changing the system prompt clears the
cache; different model options or input require generation. Nothing is written to disk.

Cancelled requests retain their slot until they exit. Continued typing reuses matching endings and trims the typed prefix,
keeping valid suggestions visible during refresh. Edits, focus changes, selecting
text, shortcut modifiers, hiding/minimizing the keyboard, locking, or turning
predictions off invalidate pending suggestions.
Completions are requested only at the end of the text. Clicking revalidates the
full context and target and inserts only the new suffix, preserving existing text
and spacing. Typed context and generated completions are not persisted by Tastko; custom
system instructions are saved in preferences.

## Try a request in Debug

Open Settings → Predictions & AI, choose an active provider, then open **AI Debug**. Enter text and click **Generate** or press **⌘Return**. The view shows the complete response, provider, model, options, elapsed time, and errors. **Cancel** stops the request. Navigating away cancels an in-flight request. AI Debug is excluded from Release builds.

Apple Foundation Model requests use the on-device model. Tastko does not save input or output.

## App-internal API

Use the normal app's `AIProviderService` instance (owned by `AppDelegate`):

```swift
let result = try await service.generate(
    AIGenerationRequest(prompt: "Complete this sentence: Tomorrow I will")
)
// result.text preserves whitespace.
// result.selection identifies the provider/model/options captured at request start.
```

The default timeout is 180 seconds. Cancel the calling Swift task to cancel the request. Off, unavailable selections, timeout/cancellation, invalid output, and model errors have distinct `AIProviderError` cases. No automatic retries or provider fallback occur. A nil option uses light reasoning when the model supports reasoning.

The API has no chat history, streaming, or tool callbacks.

## Persistence and migrations

`AppPersistence` owns the general app-wide `ModelContainer`. The local store is `Application Support/<bundle identifier>/Tastko.store`, keeping Debug and Release separate. Existing Defaults settings are unchanged.

`AppSchemaV1` contains `AISettings`, `AIProviderConfiguration`, and `AIModelCatalogCache`. Selections and catalog metadata are stored. Legacy executable-override and CLI-version fields remain in V1 for store compatibility; runtime code no longer reads executable overrides. Old provider rows are ignored. Prompts, outputs, and credentials are not stored in this schema. Changes are explicitly saved.

For future features, add a new `AppSchemaV2` rather than modifying V1. Include the new version in `AppMigrationPlan.schemas`, add the appropriate migration stage, and point the container at the new current schema. Test opening an actual V1 store with the new plan. An initialization failure must preserve the store; Retry never deletes data or switches to a silent in-memory replacement.

The login-window helper does not initialize app persistence or AI services.

## Developer diagnostics

Build Debug, then run the explicit command-line harness:

```sh
./script/build_and_run.sh build
LLVM_PROFILE_FILE=/tmp/tastko-ai-%p.profraw \
  '.build/DerivedData/Build/Products/Debug/Tastko Debug.app/Contents/MacOS/Tastko Debug' \
  --ai-diagnostics
```

Add `--generate` to send a request through Apple. Optionally use `--provider apple`
and `--model system-default`. Use `--prompt "hi how are you"` to test custom input,
or `--sentence-completions --prompt "I would like to"` to test sentence endings.
The harness uses an in-memory store, leaves saved selections unchanged, and reports
the result and timing. It is excluded from Release.
