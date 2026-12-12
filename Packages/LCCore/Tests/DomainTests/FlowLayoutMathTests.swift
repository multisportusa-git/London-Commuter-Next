import CoreGraphics
@testable import Domain
import Foundation
import Testing

// W3 (P9 FAIL2): sizing and placing of a wrapping row must agree, wherever the row sits in its parent.

@Suite("W3: flow layout wraps the same way when sized and when placed")
struct FlowLayoutMathTests {
    /// Widths that add up (with spacing) to a total that is not exact in binary floating point.
    private let sizes: [CGSize] = [95.69, 56.33, 73.143, 74.358, 35.56, 85.0].map { CGSize(width: $0, height: 20) }
    private var total: CGFloat { sizes.reduce(0) { $0 + $1.width } + 6 * CGFloat(sizes.count - 1) }

    @Test func aRowThatJustFitsStaysOneLineWhateverItsLeftEdge() {
        let sized = FlowLayoutMath.arrange(sizes: sizes, spacing: 6, width: total)
        #expect(Set(sized.origins.map(\.y)) == [0], "sized as one line")
        for originX in [0, 14, 14.3, 16.5, 100.7] as [CGFloat] {
            let placed = FlowLayoutMath.arrange(sizes: sizes, spacing: 6, width: sized.size.width, originX: originX)
            #expect(Set(placed.origins.map(\.y)) == [0], "placed at x=\(originX) in the bounds the sizing returned: still one line")
            #expect(placed.size == sized.size)
        }
    }

    @Test func aRowThatReallyDoesNotFitWrapsAndGrowsTaller() {
        let sized = FlowLayoutMath.arrange(sizes: sizes, spacing: 6, width: total - 5)
        #expect(Set(sized.origins.map(\.y)).count == 2)
        #expect(sized.size.height == CGFloat(46), "two lines and the gap between them")
        let placed = FlowLayoutMath.arrange(sizes: sizes, spacing: 6, width: sized.size.width, originX: 14.3)
        #expect(placed == sized, "re-arranging in the returned width gives the same lines")
    }

    @Test func noChildOverlapsAnotherAndNothingLeavesTheReturnedSize() {
        let tall: [CGSize] = [CGSize(width: 90, height: 24), CGSize(width: 40, height: 14), CGSize(width: 120, height: 30), CGSize(width: 60, height: 16)]
        let a = FlowLayoutMath.arrange(sizes: tall, spacing: 6, width: 150)
        let frames = zip(a.origins, tall).map { CGRect(origin: $0, size: $1) }
        for i in frames.indices { for j in frames.indices where i < j { #expect(!frames[i].intersects(frames[j]), "child \(i) over \(j)") } }
        for f in frames { #expect(f.maxX <= a.size.width + 0.01 && f.maxY <= a.size.height + 0.01) }
    }

    @Test func emptyAndUnboundedInputsAreSafe() {
        #expect(FlowLayoutMath.arrange(sizes: [], spacing: 6, width: 100).size == .zero)
        let one = FlowLayoutMath.arrange(sizes: sizes, spacing: 6, width: .infinity)
        #expect(Set(one.origins.map(\.y)) == [0] && one.size.width.isFinite)
        let nan = FlowLayoutMath.arrange(sizes: sizes, spacing: 6, width: .nan)
        #expect(nan.size.height.isFinite)
    }
}
