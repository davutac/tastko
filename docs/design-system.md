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

Settings uses a native segmented picker centered in the compact toolbar, with General, AI Providers, and the Debug-only AI Debug destination. The compact window has no sidebar. System materials, colors, typography, selection highlights, and control shapes follow macOS appearance and accessibility preferences.

The navigation picker uses the system large control size, intrinsic sizing, text-only segment labels, and per-segment help. This follows Apple's [segmented control guidance](https://developer.apple.com/design/human-interface-guidelines/segmented-controls) for macOS toolbar view switching. Apple's [AppKit design session](https://developer.apple.com/videos/play/wwdc2025/310/) explains that smaller controls retain rounded rectangles while large controls use capsules; the app does not draw or clip the selection highlight itself.

General and AI Providers use grouped `Form` sections with labeled rows and standard toggles, pickers, and buttons. The active provider is a single picker; each provider has its own model, option, status, and configuration rows. Provider refresh sits at the trailing edge of a compact title bar. A narrow `SettingsWindowConfiguration` bridge applies the native compact AppKit toolbar style because the Settings scene otherwise forces an expanded preference toolbar. No custom glass menu wrappers, hit areas, or corner radii are applied.

AI Debug uses native input and output groups, system body text, the standard editor background, and a default Generate button. View spacing and page insets use SwiftUI defaults; no explicit glass containers wrap ordinary settings controls. Descriptions appear only when needed to explain behavior, status, or recovery. Settings services and persistence are independent of the presentation.
