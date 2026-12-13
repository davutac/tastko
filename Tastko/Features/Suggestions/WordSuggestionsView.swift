import SwiftUI

// MARK: - WordSuggestionsView
struct WordSuggestionsView: View {
    let service: TextPredictionService
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // MARK: - Body
    var body: some View {
        FittingSuggestionRowLayout(spacing: KeyboardDesign.Metrics.rowSpacing) {
            ForEach(Array(service.suggestions.enumerated()), id: \.element) { index, word in
                WordSuggestionButton(word: word, index: index, service: service)
                    .transition(
                        reduceMotion ? .identity : .offset(x: -8).combined(with: .opacity)
                    )
            }
        }
        .clipped()
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: KeyboardDesign.Metrics.suggestionHeight)
        .animation(
            reduceMotion ? nil : .smooth(duration: 0.32),
            value: service.suggestions
        )
    }
}

// MARK: - FittingSuggestionRowLayout
/// Single-pass horizontal layout that shows as many suggestions as fit cleanly within
/// the available width (always keeping the first suggestion) without mounting O(N²) copies.
private struct FittingSuggestionRowLayout: Layout {
    let spacing: CGFloat

    // MARK: - Sizing
    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        let height = proposal.height ?? KeyboardDesign.Metrics.suggestionHeight
        guard !subviews.isEmpty else { return CGSize(width: 0, height: height) }
        let maxWidth = proposal.width ?? .infinity
        let itemProposal = ProposedViewSize(width: nil, height: height)
        var usedWidth: CGFloat = 0
        for (index, subview) in subviews.enumerated() {
            let width = subview.sizeThatFits(itemProposal).width
            let nextWidth = index == 0 ? min(width, maxWidth) : usedWidth + spacing + width
            if index > 0, nextWidth > maxWidth { break }
            usedWidth = nextWidth
        }
        return CGSize(width: usedWidth, height: height)
    }

    // MARK: - Placement
    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        guard !subviews.isEmpty else { return }
        let height = bounds.height
        let itemProposal = ProposedViewSize(width: nil, height: height)
        var cursorX = bounds.minX
        var overflowed = false

        for (index, subview) in subviews.enumerated() {
            if overflowed {
                subview.place(
                    at: CGPoint(x: bounds.maxX + 10_000, y: bounds.midY),
                    anchor: .leading,
                    proposal: ProposedViewSize(width: 0, height: 0)
                )
                continue
            }
            let idealWidth = subview.sizeThatFits(itemProposal).width
            if index == 0 {
                let placedWidth = min(idealWidth, bounds.width)
                subview.place(
                    at: CGPoint(x: cursorX, y: bounds.midY),
                    anchor: .leading,
                    proposal: ProposedViewSize(width: placedWidth, height: height)
                )
                cursorX += placedWidth
            }
            else if cursorX + spacing + idealWidth <= bounds.maxX + 0.5 {
                cursorX += spacing
                subview.place(
                    at: CGPoint(x: cursorX, y: bounds.midY),
                    anchor: .leading,
                    proposal: ProposedViewSize(width: idealWidth, height: height)
                )
                cursorX += idealWidth
            }
            else {
                overflowed = true
                subview.place(
                    at: CGPoint(x: bounds.maxX + 10_000, y: bounds.midY),
                    anchor: .leading,
                    proposal: ProposedViewSize(width: 0, height: 0)
                )
            }
        }
    }
}
