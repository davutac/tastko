# Keyboard input and Panel Editor macros

Place the insertion point in a document, then use Tastko's floating keyboard. The document keeps focus. Allow Tastko in **System Settings → Privacy & Security → Accessibility**. If you also use Tastko Debug, grant the two builds access separately.

## Choose a modifier

| Gesture | Result |
| --- | --- |
| Click Shift, Option, Command, Control or Fn | A dot marks the selection for the next key. Click the selected modifier again to cancel. Other apps don't see that second click, so one click can start a hold-to-talk shortcut and the next one end it. |
| Click Command, then Shift, then Z | The receiving app gets Command-Shift-Z. Both one-shot selections clear on release. |
| Hold a modifier with the mouse button for 0.75 seconds or longer | The modifier is released when you let go, like a hardware key. Use this for hold-to-talk shortcuts in other apps. A longer key repeat delay in macOS raises the 0.75 seconds. Needs mouse-down entry. |
| Double-click a modifier | A lock marks the selection. It stays active until you click that modifier on either side. VoiceOver also has lock and unlock actions. |
| Click Caps Lock | Changes the system Caps Lock state. The indicator also follows the physical keyboard. |
| Click Option, or Option and Shift | Letter and symbol keys show the current input source's alternate characters. Select a highlighted accent to preview combinations with the next letter. |

The layout and the posted key events use the same keyboard type. Accents depend on the input source. For example, on the U.S. layout, Option-E followed by E enters “é”. Input methods that do not supply a character layout handle composition themselves. See [Apple's Accessibility Keyboard guide](https://support.apple.com/en-gb/guide/mac-help/mchlc74c1c9f/mac).

With Accessibility access, selected modifiers also work with outside keys, clicks, drags and scrolling. A one-shot modifier follows the first outside press through its release. The event tap also hides left clicks on a selected modifier from other apps, since some hold-to-talk shortcuts cancel on any click. It runs while a modifier is selected or an Fn-remapped key still needs its matching release. It ignores Tastko's own events, skips secure input and never reads the typed characters. The keyboard's prediction and spelling features have separate text-access rules.

## Use the function row

Show the row with the toolbar button beside the language selector. The **Use F1, F2, etc. keys as standard function keys** setting selects the normal layer. Fn switches layers. The connected keyboard's reported functions determine which controls appear. Slots without a known control show the F key. If the driver supplies no mapping, Tastko uses a fallback row. See [Apple's guide to function keys](https://support.apple.com/en-mn/guide/mac-help/mchlp2596/mac).

| With Fn selected | Result |
| --- | --- |
| Delete | Forward Delete |
| Return | Keypad Enter |
| Left or Right Arrow | Home or End |
| Up or Down Arrow | Page Up or Page Down |

Volume, display brightness and keyboard backlight levels can repeat while held. Toggles such as mute fire once. The result of system controls depends on the hardware and macOS settings.

## Set pointer and writing behavior

**Settings → Typing** follows the [macOS Accessibility Keyboard settings](https://support.apple.com/en-gb/guide/mac-help/mchlae61a6de/27/mac/27) for key entry, sentence capitalization and punctuation spacing unless you override them.

- **On mouse down** starts the key immediately. Hold for the system repeat delay to start repeating. Release or drag away to stop.
- **On mouse up** enters one key if released inside the key. Drag away to cancel. The key does not repeat while waiting.
- **Right-click** defaults to **Select shifted key**. It adds Shift for that press only, including for symbols and arrow keys. With Caps Lock on, right-click a letter to type it in lowercase. Choose **Select key** to match a left-click, **Ignore** to disable right-click, or **Follow macOS** to use the Accessibility Keyboard setting.
- **Dwell** selects a key once when the pointer rests on it. Change the delay and movement tolerance in Typing. Leave the key before selecting it again. Keep this option off if macOS Dwell already performs clicks. Tastko's dwell setting covers its own keys.
- **Swipe typing** is off by default. Existing saved choices are preserved. When enabled, a letter waits for release so a drag can become a word. With mouse-down entry a stationary hold starts repeating after the system delay.
- **Writing** uses the readable text before an insertion point at the end of a line. Tastko rechecks the field and selection before inserting or removing a space. Automatic corrections skip shortcuts, recorded sequences, pending accents, unreadable fields and secure input.

## Import recordings

Choose **Open Panel Editor** from the layout menu. Save a panel in [Apple's Panel Editor](https://support.apple.com/en-bh/guide/mac-help/mh43606/mac), then choose **Reload Panel Editor Profiles**. Tastko reads the saved configuration without modifying it.

- Mac virtual keys and USB keyboard usages include left and right modifiers, navigation, keypad keys, international keys and F1–F20. A shortcut with recorded modifiers preserves those flags.
- Panel Editor can save the left key code for the modifiers on both sides of the space bar. If a panel repeats a left modifier and has no right one, Tastko sends the right key for the rightmost button.
- A keyboard macro may contain multiple key codes and literal strings. Events start in recorded order. Held keys repeat as key-down events, then release in the same order. Literal text keeps its case, whitespace and Unicode characters. Mixed recordings use one event stream so text cannot overtake preceding keys.
- A modifier marked **Do not lock** lasts only for the press. A sticky repeating button starts on one activation and stops on the next. Switching apps cancels held keys and repeats. Hiding or minimizing Tastko, locking the screen, quitting or manually switching layouts also clears virtual modifiers.
- Panel links can navigate within the current profile, return home, open the standard keyboard, go back or open Panel Editor. The function row and the word suggestions toolbar support show, hide and toggle actions. The permanent function-row button replaces imported toggles for that row. Showing suggestions leaves the prediction settings unchanged.
- Tastko disables an entire keyboard recording if a step cannot be decoded. It does not execute scripts, launch files, invoke power actions or implement system-wide Switch Control pointer automation. Use recordings from sources you trust. Shortcuts can affect the focused app.

## Verify the behavior

Run the following command on a Mac with a graphical login session. The delivery test needs Accessibility access for Tastko Debug and an input source with A at virtual key code 0.

```sh
xcodebuild test -project Tastko.xcodeproj -scheme Tastko \
  -destination 'platform=macOS' -parallel-testing-enabled NO \
  -only-testing:TastkoUITests/KeyboardDeliveryTests
```

Xcode builds a separate, sandboxed AppKit receiver for the UI tests. It shows a disposable field and recent events received by that app. The tests check foreground ownership before clicking, field contents, modifier and navigation events, and the keyboard state after relaunch. The accent check supports U.S., ABC and German input sources. The receiver is excluded from the shipped app.

To compare hardware-dependent behavior manually, use a blank document. Try a one-shot and locked Shift, a shortcut, an accent and Fn with each arrow. Check both choices of the standard F-key setting. Test media, brightness, Dictation and Focus controls only when you intend to change the corresponding system state. Automated tests use fake receivers for those actions.
