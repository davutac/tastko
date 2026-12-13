import SwiftUI

// MARK: - SwipeTrailView
/// The path of the swipe under way, drawn over the keys. Reading the trail here keeps the
/// pointer's moves from redrawing the keys themselves.
struct SwipeTrailView: View {
    let controller: SwipeTypingController
    /// The panel point at the view's top-left corner.
    let origin: CGPoint
    let scale: CGFloat

    @Environment(\.keyboardPalette) private var palette

    // MARK: - Body
    var body: some View {
        let trail = controller.trail
        if trail.count >= 2 {
            Canvas { context, _ in
                var path = Path()
                let first = trail[0]
                path.move(
                    to: CGPoint(
                        x: (first.x - origin.x) * scale,
                        y: (first.y - origin.y) * scale
                    )
                )
                for i in 1..<trail.count {
                    let point = trail[i]
                    path.addLine(
                        to: CGPoint(
                            x: (point.x - origin.x) * scale,
                            y: (point.y - origin.y) * scale
                        )
                    )
                }
                context.stroke(
                    path,
                    with: .color(palette.active.opacity(0.55)),
                    style: StrokeStyle(lineWidth: 6 * scale, lineCap: .round, lineJoin: .round)
                )
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}
