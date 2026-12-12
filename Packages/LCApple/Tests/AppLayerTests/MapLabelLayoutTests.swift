@testable import Presentation
@testable import Application
import CoreGraphics
import Testing

// A145: the expanded map view shows stop labels without overlap. Stops are sorted by priority;
// a label that would cover an already-placed one is dropped.
@Suite("A145: map label layout")
struct MapLabelLayoutTests {
    @Test func denseStopsSamePositionDropsLowerPriority() {
        let stops = [
            MapLabelLayout.Stop(id: "A", point: CGPoint(x: 100, y: 100), priority: 0),
            MapLabelLayout.Stop(id: "B", point: CGPoint(x: 100, y: 100), priority: 1)
        ]
        let placed = MapLabelLayout.layout(stops, labelSize: CGSize(width: 60, height: 20))
        #expect(placed.map(\.id).contains("A"), "higher priority (0) kept")
        #expect(!placed.map(\.id).contains("B"), "lower priority (1) dropped at same position")
    }

    @Test func wellSeparatedStopsAreAllPlaced() {
        let stops = [
            MapLabelLayout.Stop(id: "A", point: CGPoint(x: 0, y: 0), priority: 0),
            MapLabelLayout.Stop(id: "B", point: CGPoint(x: 200, y: 200), priority: 0)
        ]
        let placed = MapLabelLayout.layout(stops, labelSize: CGSize(width: 60, height: 20))
        #expect(placed.count == 2, "well-separated stops are both placed")
    }

    // Finding 4 RED: zero-size label must still drop overlapping stops via the minimum-size clamp.
    @Test func labelSizeZeroFallsBackToMinimum() {
        let stops = [
            MapLabelLayout.Stop(id: "A", point: CGPoint(x: 100, y: 100), priority: 0),
            MapLabelLayout.Stop(id: "B", point: CGPoint(x: 100, y: 100), priority: 1)
        ]
        let placed = MapLabelLayout.layout(stops, labelSize: .zero)
        #expect(placed.count < stops.count, "zero-area labels still collide after minimum-size clamp")
    }
}
