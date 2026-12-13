# Keyboard design system

Keys, predictions, and window controls share a palette and typography. Typing keys and Space use the standard key color. Modifiers and navigation keys sit closer to the chassis color. Return uses blue in Tastko and reverses the label and face colors in other themes. Layouts determine key positions and actions.

## Where to make changes

| Concern | Source |
| --- | --- |
| Tastko light and dark colors | `Tastko/Assets.xcassets/Keyboard*.colorset` |
| Theme catalog and role colors | `Tastko/DesignSystem/KeyboardTheme.swift` and `KeyboardPalette.swift` |
| Mapping physical keys to roles | `Tastko/DesignSystem/KeycapRole.swift` |
| Dimensions and fonts | `Tastko/DesignSystem/KeyboardDesign.swift` |
| Keycap styles, borders, hover, press, and active states | `Tastko/DesignSystem/KeycapSurface.swift` |
| Imported key labels, sizing, and active indicator | `Tastko/Components/Keyboard/PanelEditorKeycap.swift` |
| SwiftUI keycap buttons | `Tastko/DesignSystem/KeycapButtonStyle.swift` |
| Light and dark component previews | `Tastko/DesignSystem/KeyboardDesignPreview.swift` |

Read `keyboardPalette` from the environment. Adaptive themes follow the System, Light, or Dark appearance preference. A theme with a single palette always uses that palette. Update both appearances of a Tastko color together. `KeyboardDesignTests` checks for 4.5:1 contrast on resting key faces and on the chassis behind Outline labels.

Choose the role from the physical action so modifier and language changes keep the same colors. An imported `DisplayColor` supplies the face and `FontColor` supplies both labels. If a profile sets only one color, use the normal typing palette for the missing color, even on Return. Preserve the profile's sRGB components and alpha in either appearance.

## Components and behavior

Wrap the label in `KeycapSurface` and pass the shape, role, scale, and interaction state. The default Mechanical style centers the label on the raised face and keeps the lower edge inside the key. `KeycapGroup` lets adjacent Glass keys share a material container. Reduce Transparency and Increase Contrast give Glass keys opaque faces. `KeycapButtonStyle` applies the surface to controls such as the language switch. The underlying control owns input delivery, accessibility labels, sounds, and focus. Visual insets and rounded corners leave the pointer regions intact, including the ISO Return notch.

The titlebar centers the layout menu between window controls and status icons. The buttons share hover and press feedback and have 26-point targets at normal widths. Below 240 points, the layout menu shows an icon and the language and function controls use shorter labels. The layout name remains available in the tooltip and to VoiceOver.

The menu switches between built-in and imported layouts, opens macOS Panel Editor, and reloads imported profiles. Standard and Large Keys use the same key renderer and input handling as imported panels.

Use the metrics and typography in `KeyboardDesign`. Key labels scale with the panel. Shifted symbols occupy the upper right, with the primary label offset toward the lower left. F and J show home-row marks when the key is at least 32 points across and still displays its matching letter. The panel keeps a 5-point outer inset.

Prediction buttons are 32 points high and align to the leading edge. The row keeps the first result and shows as many additional words as fit. The typed prefix uses the secondary label color and the completion uses semibold text. Prefix changes can fade unless Reduce Motion is on. Reordered suggestions move into place immediately so words never slide across other buttons.

Keypress feedback is immediate. Increase Contrast strengthens key borders. Extend `KeycapSurface` and its previews to add a state, keeping pointer regions fixed.

An active modifier shows a selection dot. A locked one shows a lock on both sides of the keyboard. VoiceOver reports the selection, lock or repeat state. Automatic layout changes preserve one-shot and locked modifiers, including Fn. Switching applications cancels held keys and repeat tasks. Hiding, minimizing, locking, quitting, or explicitly choosing a different layout releases virtual input.

The optional function toolbar sits directly below the titlebar and above predictions. Its complete height comes from the scaled keycap height plus vertical insets. Display-synchronized frame updates drive its clipped reveal and the native window geometry, keeping the main key area stable. Constraints and saved geometry update at completion. One permanent toggle sits to the right of the language selector in the prediction row. Imported toolbar toggles remain hidden without reflowing the other keys. The function row follows the standard F-key preference. Selecting Fn swaps the two layers while preserving the identities of the twelve buttons.

## Settings

The resizable Settings window uses a native `NavigationSplitView`. The sidebar lists General, Appearance, Typing, Predictions & AI, and Advanced. Debug builds also include AI Debug. The toolbar shows the current pane and a button to show or hide the floating keyboard. `SettingsWindowConfiguration` keeps the unified toolbar style when the Settings scene attaches to its AppKit window.

`SettingsSection` supplies section titles, search terms, and scroll destinations. Press **⌘F** to search and **Return** to open the first result. Heading matches take priority, with ties in sidebar order. Theme, key style, and sound names come from their catalogs. A search can reveal an option without changing the saved preference.

Appearance keeps the interactive keyboard preview visible above the Themes and Key Style galleries. A checkmark and a border identify the selected option. Adaptive themes show both palettes and offer System, Light, and Dark. Other themes show the supported color scheme and preserve the saved choice.

Other preferences use grouped forms with native controls. Sliders and steppers share a binding so users can make precise adjustments without dragging. Predictions & AI groups word suggestions, sentence completions, model availability, and the expandable prompt editor. AI Debug has separate input and output panes and supports **⌘Return** to generate.
