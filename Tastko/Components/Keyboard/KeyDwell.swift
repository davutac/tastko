import SwiftUI

// MARK: - KeyDwellConfiguration
nonisolated struct KeyDwellConfiguration: Equatable, Sendable {
    let duration: TimeInterval
    let tolerance: CGFloat

    // MARK: - Initialization
    init(duration: TimeInterval, tolerance: CGFloat) {
        self.duration = duration.isFinite ? min(5, max(0.3, duration)) : 1
        self.tolerance = tolerance.isFinite ? min(40, max(0, tolerance)) : 8
    }
}

// MARK: - Dwell Environment
extension EnvironmentValues {
    @Entry var keyDwell: KeyDwellConfiguration?
}

// MARK: - KeyDwellState
nonisolated enum KeyDwellState: Equatable {
    case idle
    case counting(anchor: CGPoint, start: Date)
    case selected

    var start: Date? {
        if case .counting(_, let start) = self { return start }
        return nil
    }

    // MARK: - Movement
    mutating func move(to point: CGPoint, at now: Date, tolerance: CGFloat) {
        switch self {
        case .selected:
            return
        case .counting(let anchor, _):
            if hypot(point.x - anchor.x, point.y - anchor.y) <= tolerance { return }
        case .idle:
            break
        }
        self = .counting(anchor: point, start: now)
    }

    // MARK: - Activation
    mutating func complete(startedAt start: Date) -> Bool {
        guard self.start == start else { return false }
        self = .selected
        return true
    }
}

// MARK: - KeyDwell
struct KeyDwell: ViewModifier {
    @Environment(\.keyDwell) private var configuration
    @Environment(\.keyboardService) private var keyboard
    @Environment(\.keyInputController) private var input
    @Environment(\.keyboardPalette) private var palette
    @Environment(\.isEnabled) private var enabled
    @State private var state: KeyDwellState = .idle

    let button: PanelEditorButton
    let pressed: Bool

    // MARK: - Body
    func body(content: Content) -> some View {
        if let configuration, enabled, !keyboard.isScreenLocked, !button.primaryAction.isNone {
            content
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let point):
                        if pressed || NSEvent.pressedMouseButtons != 0 {
                            state = .selected
                        }
                        else {
                            state.move(to: point, at: .now, tolerance: configuration.tolerance)
                        }
                    case .ended:
                        state = .idle
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if let start = state.start {
                        countdown(start, duration: configuration.duration)
                    }
                }
                .task(id: state.start) {
                    guard let start = state.start else { return }
                    let session = keyboard.inputSession
                    try? await Task.sleep(for: .seconds(configuration.duration))
                    guard !Task.isCancelled, session == keyboard.inputSession,
                        !keyboard.isScreenLocked, NSEvent.pressedMouseButtons == 0,
                        state.complete(startedAt: start)
                    else { return }
                    input.dwell(button)
                }
                .onChange(of: pressed) { if pressed { state = .selected } }
                .onChange(of: keyboard.inputSession) { state = .idle }
                .onChange(of: button.primaryAction) { state = .idle }
                .onChange(of: configuration) { state = .idle }
                .onDisappear { state = .idle }
        }
        else {
            content
        }
    }

    // MARK: - Progress Indicator
    private func countdown(_ start: Date, duration: TimeInterval) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24)) { timeline in
            let progress = min(1, max(0, timeline.date.timeIntervalSince(start) / duration))
            Circle()
                .stroke(palette.active.opacity(0.25), lineWidth: 2)
                .overlay {
                    Circle()
                        .trim(from: 0, to: progress)
                        .stroke(palette.active, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
        }
        .frame(width: 11, height: 11)
        .padding(6)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
