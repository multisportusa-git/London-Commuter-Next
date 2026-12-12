import CoreGraphics
import Foundation

/// The wrapping rule of the app's `FlowRow` layout (route strips, chains of stops), as plain arithmetic so it can be tested.
/// The layout asks twice: how big are you at this width (sizing), and where does each child go inside the bounds it was given
/// (placing). Both must wrap at exactly the same child, or a strip sized for one line is drawn on two and the second line
/// lands on whatever is below it (W3, P9: "3 min" walk over "1 change" on the Choose journey card).
public enum FlowLayoutMath {
    public struct Arrangement: Equatable, Sendable {
        /// Each child's top-left, relative to the layout's own top-left corner.
        public let origins: [CGPoint]
        public let size: CGSize
    }

    /// Left to right, wrapping to a new line when the next child does not fit in `width`.
    /// `originX` is where the layout's left edge sits in its parent; the result is the same whatever it is.
    public static func arrange(sizes: [CGSize], spacing: CGFloat, width: CGFloat, originX: CGFloat = 0) -> Arrangement {
        let limit = width.isFinite ? width : .greatestFiniteMagnitude
        var origins: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        for size in sizes {
            if x > 0, x + size.width > limit + tolerance { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            origins.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return Arrangement(origins: origins, size: CGSize(width: min(limit, widest), height: sizes.isEmpty ? 0 : y + rowHeight))
    }

    /// A fraction of a point of rounding never starts a new line.
    static let tolerance: CGFloat = 0.01
}
