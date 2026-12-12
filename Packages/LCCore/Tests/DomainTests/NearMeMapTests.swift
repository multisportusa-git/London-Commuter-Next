import Foundation
import Testing
@testable import Domain

@Suite("Change 252b: Near me map maths")
struct NearMeMapTests {
    private func c(_ lat: Double, _ lon: Double) -> NearMeCoordinate { NearMeCoordinate(latitude: lat, longitude: lon) }

    // MARK: fit

    @Test func nothingToFrameShowsCentralLondon() {
        #expect(NearMeFit.region(for: []) == NearMeFit.londonFallback)
        #expect(NearMeFit.region(for: [c(.nan, 0), c(200, 0)]) == NearMeFit.londonFallback, "invalid points are ignored, never framed")
    }

    @Test func aSinglePointGetsTheMinimumSpan() {
        let r = NearMeFit.region(for: [c(51.4865, 0.0316)], minSpan: 0.01)
        #expect(r.latitude == 51.4865)
        #expect(r.latitudeDelta == 0.01)
        #expect(r.longitudeDelta == 0.01)
    }

    @Test func severalPointsAreCentredAndPadded() {
        let r = NearMeFit.region(for: [c(51.48, 0.02), c(51.50, 0.06)], padding: 1.5, minSpan: 0.001)
        #expect(abs(r.latitude - 51.49) < 1e-9)
        #expect(abs(r.longitude - 0.04) < 1e-9)
        #expect(abs(r.latitudeDelta - 0.03) < 1e-9)
        #expect(abs(r.longitudeDelta - 0.06) < 1e-9)
    }

    // MARK: follow

    @Test func aPointInsideTheMarginDoesNotPan() {
        let region = GeoRegion(latitude: 51.5, longitude: 0, latitudeDelta: 0.1, longitudeDelta: 0.1)
        #expect(!NearMeFollow.needsPan(c(51.51, 0.01), in: region))
        #expect(NearMeFollow.needsPan(c(51.53, 0), in: region), "0.03 of 0.1 is past the 0.22 margin")
        #expect(NearMeFollow.needsPan(c(51.5, 0.03), in: region))
    }

    @Test func anInvalidPointNeverPans() {
        let region = GeoRegion(latitude: 51.5, longitude: 0, latitudeDelta: 0.1, longitudeDelta: 0.1)
        #expect(!NearMeFollow.needsPan(c(.nan, 0), in: region))
    }

    @Test func metresIsRoughlyRightAndNeverFiniteForABadPlace() {
        let d = NearMeFollow.metres(c(51.4865, 0.0316), c(51.4905, 0.0316))
        #expect(d > 430 && d < 460, "0.004 deg of latitude is about 445 m")
        #expect(NearMeFollow.metres(c(.nan, 0), c(51, 0)) == .infinity)
    }

    @Test func projectionPutsTheCentreInTheMiddleAndRefusesADegenerateRegion() throws {
        let r = GeoRegion(latitude: 51.4865, longitude: 0.0316, latitudeDelta: 0.02, longitudeDelta: 0.02)
        let p = try #require(NearMeProjection.point(for: c(51.4865, 0.0316), in: r, width: 400, height: 600))
        #expect(abs(p.x - 200) < 1e-6)
        #expect(abs(p.y - 300) < 1)
        #expect(NearMeProjection.point(for: c(51.4865, 0.0316), in: GeoRegion(latitude: 51, longitude: 0, latitudeDelta: 0, longitudeDelta: 0), width: 400, height: 600) == nil)
        #expect(NearMeProjection.point(for: c(.nan, 0), in: r, width: 400, height: 600) == nil)
    }

    // MARK: declutter

    private let region = GeoRegion(latitude: 51.4865, longitude: 0.0316, latitudeDelta: 0.02, longitudeDelta: 0.02)

    private func item(_ id: String, _ lat: Double, _ lon: Double, _ text: String = "Charlton", priority: Int) -> NearMeDeclutter.Item {
        .init(id: id, coordinate: c(lat, lon), text: text, priority: priority)
    }

    @Test func withoutASizeOnlyPriorityZeroIsShown() {
        let shown = NearMeDeclutter.visible([item("a", 51.4865, 0.0316, priority: 0), item("b", 51.487, 0.032, priority: 1)],
                                            region: region, width: 0, height: 0)
        #expect(shown == ["a"])
    }

    @Test func aNameThatWouldOverlapAnEarlierOneWaits() {
        let items = [item("near", 51.4865, 0.0316, priority: 1), item("onTop", 51.48651, 0.03161, "Charlton Rd", priority: 2)]
        let shown = NearMeDeclutter.visible(items, region: region, width: 400, height: 600)
        #expect(shown == ["near"])
    }

    @Test func farApartNamesAreAllShown() {
        let items = [item("a", 51.4865, 0.0316, priority: 1), item("b", 51.4925, 0.0416, priority: 2)]
        #expect(NearMeDeclutter.visible(items, region: region, width: 400, height: 600) == ["a", "b"])
    }

    @Test func priorityZeroIsShownEvenWhenCrowded() {
        let items = [item("a", 51.4865, 0.0316, priority: 1), item("sel", 51.48651, 0.03161, priority: 0)]
        let shown = NearMeDeclutter.visible(items, region: region, width: 400, height: 600)
        #expect(shown.contains("sel"))
        #expect(!shown.contains("a"), "the priority-0 name is placed first, so the other waits")
    }

    @Test func theSelectedCalloutKeepsNamesClearOfItsPlace() {
        let items = [item("a", 51.4880, 0.0316, "Near", priority: 1)]   // above the selected point, inside the 170 x 84 callout
        let shown = NearMeDeclutter.visible(items, region: region, width: 400, height: 600, avoiding: [c(51.4865, 0.0316)])
        #expect(shown.isEmpty)
    }

    @Test func offScreenAndInvalidNamesAreSkipped() {
        let items = [item("off", 52.0, 0.0316, priority: 1), item("bad", .nan, 0, priority: 1), item("ok", 51.4865, 0.0316, priority: 1)]
        #expect(NearMeDeclutter.visible(items, region: region, width: 400, height: 600) == ["ok"])
    }

    @Test func aDegenerateRegionShowsNothingRatherThanCrashing() {
        let flat = GeoRegion(latitude: 51.4865, longitude: 0.0316, latitudeDelta: 0, longitudeDelta: 0.02)
        #expect(NearMeDeclutter.visible([item("a", 51.4865, 0.0316, priority: 1)], region: flat, width: 400, height: 600).isEmpty)
    }
}
