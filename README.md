# Tastko

A floating accessibility keyboard for macOS. Type into other apps without taking focus, swipe across letters to type whole words in English and German, and get word suggestions from macOS or Apple Intelligence.

![Tastko accessibility keyboard with an English layout](docs/images/tastko-keyboard.webp)

## Install

Requires an Apple Silicon Mac running macOS 27 or later.

1. [Download the latest release](https://github.com/davutac/tastko/releases/latest), open the DMG, and drag Tastko into Applications.
2. Open Tastko and allow it in System Settings → Privacy & Security → Accessibility.
3. Select a text field in another app and click the keys to type.

Apple Intelligence suggestions require Apple Intelligence to be enabled and its model downloaded. macOS suggestions work without it.

## Keyboard layouts

Tastko opens with **Standard** if you have no custom keyboards. Click the layout name in the titlebar to switch to **Large Keys** for bigger targets at the same window width. Both built-in layouts follow the active macOS input source. Tastko remembers your choice between launches.

Panel Editor is optional. To add a custom layout, choose **Open Panel Editor** from the layout menu, save a keyboard, then choose **Reload Panel Editor Profiles**. App-specific panels still appear when you switch to their associated apps.

## Settings

Open **Settings…** from Tastko’s menu bar icon. Press **⌘F** to search for a control, theme, or sound. Press **Return** to open the first result. Clearing the search keeps the current pane open.

In **Appearance**, try themes, key styles, and corners on the keyboard preview. Use **Show Keyboard** in the toolbar to see your changes at full size. In **Predictions & AI**, turn on word suggestions and choose a provider for sentence completions. Choose **Off** to keep only word suggestions.

## Typing and shortcuts

Click **Shift**, **Option**, **Control**, **Command** or **Fn** once to apply it to the next key. Combine modifiers by selecting them in sequence. Double-click a modifier to lock it, then click either side to release it. Hold one down with the mouse to release it when you let go, for example for push-to-talk. VoiceOver also offers **Lock modifier** and **Unlock modifier**.

The function row follows the connected keyboard and the Mac's standard function key preference. Select **Fn** to switch layers. Fn with Delete, Return or an arrow gives Forward Delete, keypad Enter, Home, End, Page Up or Page Down.

Right-click a key to send it with Shift. For example, right-clicking A types “A” and right-clicking Left Arrow extends the selection. Change this in **Settings → Typing → Right-click**.

In **Settings → Typing**, choose when a click enters a key and whether to use dwell, automatic capitalization, punctuation spacing or swipe typing. With mouse-down entry, holding a key repeats it at the Mac's repeat rate. With mouse-up entry, drag off the key to cancel.

See [Keyboard input and Panel Editor macros](docs/keyboard-input.md) for supported recordings, examples, and verification steps.

## Build

Requires Xcode with the macOS 27 SDK or later. Open `Tastko.xcodeproj`, or run from the repository root:

```sh
./script/build_and_run.sh
```

The `Tastko` scheme runs and tests **Debug**; profiling and archiving use **Release**. The project uses the Swift 6 language mode.

To run the unit tests, as CI does on every pull request:

```sh
xcodebuild test -project Tastko.xcodeproj -scheme Tastko -destination 'platform=macOS' -only-testing:TastkoTests
```
The app identities are defined in `Configuration/Debug.xcconfig` and `Configuration/Release.xcconfig`:

| Configuration | App | Bundle ID |
| --- | --- | --- |
| Debug | Tastko Debug.app | `com.davutcaliskan.Tastko.debug` |
| Release | Tastko.app | `com.davutcaliskan.Tastko` |

Enable each app separately in **System Settings → Privacy & Security → Accessibility**, and Input Monitoring if requested. Keep Debug's Apple Development signing identity and app location stable across rebuilds to retain permissions.

Debug has separate preferences and imported sounds, uses no production App Group, and disables Sparkle updates. Both apps read keyboards from macOS Panel Editor.

The script defaults to Debug and stops only the selected app. To build and run Release locally:

```sh
TASTKO_BUILD_CONFIGURATION=Release ./script/build_and_run.sh
```

To build Debug, stop the running Debug app, replace `/Applications/Tastko Debug.app`, and launch the installed copy:

```sh
./script/install_debug.sh
```

The installer stages the build before stopping Debug and verifies launch from `/Applications`. Release stays running.

## Documentation

- [App updates and releases](docs/app-updates.md)
- [Text prediction](docs/text-prediction-performance.md)
- [AI providers and Debug requests](docs/ai-providers.md)
- [Login-window keyboard](docs/login-window-keyboard.md)
- [Experimental lock-screen keyboard](docs/lock-screen-display.md)
- [Design system](docs/design-system.md)

Keyboard sounds from [tplai/kbsim](https://github.com/tplai/kbsim), used under the [MIT license](Tastko/Resources/KeyboardSounds/LICENSE-kbsim.txt).
