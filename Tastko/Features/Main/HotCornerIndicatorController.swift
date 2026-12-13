import AppKit
import Observation
import SwiftUI

// MARK: - HotCornerProgressModel
@Observable
@MainActor
private final class HotCornerProgressModel {
    var progress: HotCornerProgress

    init(progress: HotCornerProgress) {
        self.progress = progress
    }
}

// MARK: - HotCornerIndicatorController
@MainActor
final class HotCornerIndicatorController {
    private var panel: HotCornerIndicatorPanel?
    private var model: HotCornerProgressModel?

    // MARK: - Progress
    func update(_ progress: HotCornerProgress?) {
        guard let progress else {
            if panel?.isVisible == true { panel?.orderOut(nil) }
            return
        }

        let panel = panel ?? makePanel(progress: progress)
        let size = panel.frame.size
        let origin = CGPoint(
            x: progress.screenFrame.maxX - size.width - 12,
            y: progress.screenFrame.minY + 12
        )
        if panel.frame.origin != origin { panel.setFrameOrigin(origin) }
        if model?.progress != progress { model?.progress = progress }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    // MARK: - Panel
    private func makePanel(progress: HotCornerProgress) -> HotCornerIndicatorPanel {
        let panel = HotCornerIndicatorPanel()
        let model = HotCornerProgressModel(progress: progress)
        panel.contentView = NSHostingView(rootView: HotCornerProgressView(model: model))
        self.model = model
        self.panel = panel
        return panel
    }
}

// MARK: - HotCornerIndicatorPanel
final class HotCornerIndicatorPanel: NSPanel {
    // MARK: - Initialization
    init() {
        super.init(
            contentRect: CGRect(x: 0, y: 0, width: 60, height: 60),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// MARK: - HotCornerProgressView
private struct HotCornerProgressView: View {
    let model: HotCornerProgressModel

    // MARK: - Body
    var body: some View {
        HotCornerProgressRing(model: model)
            .keyboardTheme()
    }
}

// MARK: - HotCornerProgressRing
private struct HotCornerProgressRing: View {
    let model: HotCornerProgressModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.keyboardPalette) private var palette

    // MARK: - Body
    var body: some View {
        let progress = model.progress
        ZStack {
            Circle().fill(palette.chassis)
            Circle().stroke(palette.border, lineWidth: 1)
            Circle()
                .trim(from: 0, to: progress.fraction)
                .stroke(
                    palette.active,
                    style: StrokeStyle(lineWidth: 3, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .padding(5)
                .animation(reduceMotion ? nil : .linear(duration: 0.1), value: progress.fraction)
            Text("\(progress.remaining, format: .number.precision(.fractionLength(1)))s")
                .font(.system(size: 13, weight: .medium).monospacedDigit())
                .foregroundStyle(palette.label)
        }
        .padding(1)
        .frame(width: 60, height: 60)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
