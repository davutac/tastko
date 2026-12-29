import SwiftUI

// MARK: - PanelEditorButtonView
struct PanelEditorButtonView: View {
    @Environment(\.keyInputController) private var input
    @Environment(\.keyboardService) private var keyboardService

    let button: PanelEditorButton
    let scale: CGFloat

    @State private var pressedButton: KeyMouseButton?
    @State private var isHovered = false

    // MARK: - Body
    var body: some View {
        let key = input.resolve(button)
        let isEngaged = input.isEngaged(button)
        let isLocked = input.isLocked(button)

        ZStack {
            PanelEditorKeycap(
                button: button,
                presentation: key,
                scale: scale,
                isPressed: isPressed,
                isHovered: isHovered,
                isActive: isEngaged,
                isLocked: isLocked
            )

            KeyMouseEventView(
                pressedButton: $pressedButton,
                hitRegion: hitRegion,
                mousePressed: { input.press(button, with: $0.actionTrigger) },
                mouseReleasedInside: { _ in input.release(button) },
                mouseCancelled: { input.cancel(button) },
                pointer: KeyPointerTracking(
                    began: {
                        input.pointerDown(button, at: panelPoint($0), time: $1, clickCount: $2)
                    },
                    moved: { input.pointerMoved(button, to: panelPoint($0), time: $1) },
                    ended: {
                        input.pointerUp(button, at: panelPoint($0), time: $1, inside: $2)
                    }
                ),
                endsSelection: { input.endsSelection(button) }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityHidden(true)
        }
        .contentShape(PanelEditorKeyShape(buttonShape: button.shape))
        .modifier(KeyDwell(button: button, pressed: pressedButton != nil))
        .disabled(key.leftClickAction.isNone && key.rightClickAction.isNone)
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier(button.id)
        .accessibilityLabel(accessibilityLabel(for: key))
        .accessibilityValue(accessibilityValue(locked: isLocked, engaged: isEngaged))
        .accessibilityAddTraits(isEngaged ? [.isButton, .isSelected] : .isButton)
        .accessibilityHint(accessibilityHint(for: key))
        .accessibilityAction { input.activate(button, with: .leftClick) }
        .accessibilityActions {
            if button.pressBehavior == .oneShot, case .modifier = button.primaryAction {
                Button(isLocked ? "Unlock modifier" : "Lock modifier") {
                    input.toggleLock(button)
                }
            }
            if !key.rightClickAction.isNone, key.rightClickAction != key.leftClickAction {
                Button(keyboardService.isCapsLockEnabled ? "Lowercase key" : "Shifted key") {
                    input.activate(button, with: .rightClick)
                }
            }
        }
        .onDisappear { input.cancel(button) }
        .onChange(of: keyboardService.inputSession) {
            input.cancel(button)
            pressedButton = nil
        }
    }

    // MARK: - Pointer Positions
    /// A point in this key's view as a point in the panel's coordinates, where swipe typing
    /// reads every key.
    private func panelPoint(_ point: CGPoint) -> CGPoint {
        let scale = scale > 0 ? scale : 1
        return CGPoint(
            x: button.frame.minX + point.x / scale,
            y: button.frame.minY + point.y / scale
        )
    }

    // MARK: - State
    private var isPressed: Bool {
        pressedButton != nil
            || keyboardService.physicalKeyboard.isPressed(button.primaryAction)
    }

    private var hitRegion: KeyMouseHitRegion {
        switch button.shape {
        case .rectangle: .rectangle
        case .isoReturn: .isoReturn
        }
    }

    // MARK: - Accessibility
    private func accessibilityValue(locked: Bool, engaged: Bool) -> String {
        if locked { return "Locked" }
        if engaged { return button.pressBehavior == .sticky ? "Repeating" : "Selected" }
        return isPressed ? "Pressed" : ""
    }

    // MARK: - Key Name
    private func accessibilityLabel(for key: ResolvedKey) -> String {
        // Speak the effect of symbol-only keys, including the current Fn layer.
        // Explicit Panel Editor labels and translated letters stay as displayed.
        switch key.leftClickAction {
        case .modifier(let modifier) where key.title == modifier.key.panelEditorDisplayTitle:
            return modifier.key.displayTitle
        case .keyStroke(let stroke)
        where key.title == stroke.key.panelEditorDisplayTitle
            || (stroke.key == .escape && key.title == "esc"):
            if !KeyboardLayoutTranslator.isPrintable(stroke.key) { return stroke.key.displayTitle }
        default:
            break
        }
        let title = key.title.isEmpty ? "Unavailable panel button" : key.title
        return key.isDeadKey ? "\(title), accent dead key" : title
    }

    // MARK: - Activation Hint
    private func accessibilityHint(for key: ResolvedKey) -> String {
        if button.pressBehavior == .sticky {
            return input.isEngaged(button)
                ? "Activate to stop repeating" : "Activate to start repeating"
        }
        if key.isDeadKey {
            return "Combines an accent with the next character"
        }
        switch button.primaryAction {
        case .none:
            return "This panel action is unavailable"
        case .macro(let steps):
            return steps.count == 1 ? "Inserts the saved text" : "Plays a recorded keyboard macro"
        case .toggleFunctionToolbar:
            return "Shows or hides the system controls and function keys"
        case .keyStroke(let stroke) where stroke.key == .capsLock:
            return "Toggles system Caps Lock"
        case .modifier where button.pressBehavior == .momentary:
            return "Hold to apply this modifier"
        case .modifier:
            return input.isLocked(button)
                ? "Activate to unlock"
                : "Select for the next key or double-click to lock"
        default:
            return ""
        }
    }
}
