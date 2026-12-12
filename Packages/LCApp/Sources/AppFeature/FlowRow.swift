import Domain
import SwiftUI

/// Lays children out left to right, wrapping to a new line when the row
/// is full.
struct FlowRow: Layout {
    var spacing: CGFloat = 6

    // W3: sizing and placing share one rule (FlowLayoutMath), so a row sized as one line is never drawn as two.
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        return FlowLayoutMath.arrange(sizes: sizes, spacing: spacing, width: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let arranged = FlowLayoutMath.arrange(sizes: sizes, spacing: spacing, width: bounds.width)
        for (view, (origin, size)) in zip(subviews, zip(arranged.origins, sizes)) {
            view.place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), proposal: ProposedViewSize(size))
        }
    }
}
