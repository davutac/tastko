import SwiftUI

// MARK: - PanelEditorISOEnterMetrics
/// Panel Editor's ISO Return is a 46 × 77 frame whose lower part starts where the key to
/// its left ends (8) plus the 2-point gap Panel Editor leaves between keys.
nonisolated enum PanelEditorISOEnterMetrics {
    nonisolated static let lowerLeadingInsetFraction: CGFloat = 10 / 46
    nonisolated static let upperHeightFraction: CGFloat = 37 / 77
}

// MARK: - PanelEditorKeyShape
struct PanelEditorKeyShape: Shape {
    let buttonShape: PanelEditorButtonShape
    var cornerRadius: CGFloat = 0
    /// How far `rect` is already inset from the button's frame. The notch edges move in by
    /// the same amount, so the gaps beside them match the gaps between other keys.
    var frameInset: CGFloat = 0

    // MARK: - Path
    nonisolated func path(in rect: CGRect) -> Path {
        switch buttonShape {
        case .rectangle:
            return KeycapShape(cornerRadius: cornerRadius).path(in: rect)
        case .isoReturn:
            // Measured on the button's frame, then moved in by `frameInset` like the outer edges.
            let lowerLeadingInset =
                (rect.width + 2 * frameInset) * PanelEditorISOEnterMetrics.lowerLeadingInsetFraction
            let upperSectionHeight =
                (rect.height + 2 * frameInset) * PanelEditorISOEnterMetrics.upperHeightFraction
                - 2 * frameInset
            let c0 = CGPoint(x: rect.minX, y: rect.minY)
            let c1 = CGPoint(x: rect.maxX, y: rect.minY)
            let c2 = CGPoint(x: rect.maxX, y: rect.maxY)
            let c3 = CGPoint(x: rect.minX + lowerLeadingInset, y: rect.maxY)
            let c4 = CGPoint(
                x: rect.minX + lowerLeadingInset,
                y: rect.minY + upperSectionHeight
            )
            let c5 = CGPoint(x: rect.minX, y: rect.minY + upperSectionHeight)
            var path = Path()
            if cornerRadius > 0 {
                let r = min(cornerRadius, lowerLeadingInset / 2)
                path.move(to: CGPoint(x: rect.minX, y: rect.minY + upperSectionHeight / 2))
                path.addArc(tangent1End: c0, tangent2End: c1, radius: r)
                path.addArc(tangent1End: c1, tangent2End: c2, radius: r)
                path.addArc(tangent1End: c2, tangent2End: c3, radius: r)
                path.addArc(tangent1End: c3, tangent2End: c4, radius: r)
                path.addArc(tangent1End: c4, tangent2End: c5, radius: r)
                path.addArc(tangent1End: c5, tangent2End: c0, radius: r)
            }
            else {
                path.move(to: c0)
                path.addLine(to: c1)
                path.addLine(to: c2)
                path.addLine(to: c3)
                path.addLine(to: c4)
                path.addLine(to: c5)
            }
            path.closeSubpath()
            return path
        }
    }
}
