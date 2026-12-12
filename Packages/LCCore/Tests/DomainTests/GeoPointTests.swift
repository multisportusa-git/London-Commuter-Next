import Foundation
import Testing
@testable import Domain

// ADR-033 PR 1: `GeoPoint` is always a place (nothing downstream ever draws, frames or measures a NaN, R16), and the
// framing helper never makes a region with a NaN or a zero span.

@Suite("ADR-033: GeoPoint and framing are never a NaN")
struct GeoPointTests {
    @Test func aPlaceIsKept() throws {
        let p = try #require(GeoPoint(latitude: 51.4826, longitude: 0.0077))
        #expect(p.latitude == 51.4826 && p.longitude == 0.0077)
        #expect(p.coordinate.latitude == 51.4826)
        #expect(GeoPoint(Coordinate(latitude: 51.5, longitude: -0.1)) != nil)
    }

    @Test(arguments: [
        (Double.nan, 0.1), (51.5, Double.nan), (Double.infinity, 0.1), (51.5, -Double.infinity),
        (91.0, 0.1), (-91.0, 0.1), (51.5, 181.0), (51.5, -181.0), (0.0, 0.0),
    ])
    func notAPlaceIsNil(lat: Double, lon: Double) {
        #expect(GeoPoint(latitude: lat, longitude: lon) == nil)
        #expect(GeoPoint(Coordinate(latitude: lat, longitude: lon)) == nil)
    }

    @Test func theEquatorAndMeridianAreStillPlaces() {
        // Only (0, 0) together is the missing value; either axis alone is a real place.
        #expect(GeoPoint(latitude: 0, longitude: 10) != nil)
        #expect(GeoPoint(latitude: 10, longitude: 0) != nil)
    }

    @Test func enclosingNeedsPoints() {
        #expect(GeoRegion.enclosing([]) == nil)
    }

    @Test func enclosingOnePointIsAtLeastTheMinimum() throws {
        let p = try #require(GeoPoint(latitude: 51.48, longitude: 0.03))
        let r = try #require(GeoRegion.enclosing([p], minimumMetres: 300))
        #expect(r.latitude == 51.48 && r.longitude == 0.03)
        #expect(r.heightMetres >= 299 && r.widthMetres >= 299)
        #expect(r.latitudeDelta.isFinite && r.longitudeDelta.isFinite)
    }

    @Test func enclosingContainsEveryPointWithPadding() throws {
        let a = try #require(GeoPoint(latitude: 51.48, longitude: 0.03))
        let b = try #require(GeoPoint(latitude: 51.50, longitude: 0.05))
        let r = try #require(GeoRegion.enclosing([a, b], padding: 1.25))
        #expect(abs(r.latitude - 51.49) < 1e-9 && abs(r.longitude - 0.04) < 1e-9)
        #expect(r.latitudeDelta >= 0.02 * 1.25 - 1e-9 && r.longitudeDelta >= 0.02 * 1.25 - 1e-9)
    }

    @Test func enclosingIgnoresABadPaddingOrMinimum() throws {
        let a = try #require(GeoPoint(latitude: 51.48, longitude: 0.03))
        for padding in [Double.nan, .infinity, -3, 0] {
            for minimum in [Double.nan, .infinity, -5, 0] {
                let r = try #require(GeoRegion.enclosing([a], padding: padding, minimumMetres: minimum))
                #expect(r.latitudeDelta.isFinite && r.latitudeDelta > 0, "padding \(padding) minimum \(minimum)")
                #expect(r.longitudeDelta.isFinite && r.longitudeDelta > 0, "padding \(padding) minimum \(minimum)")
            }
        }
    }

    /// MKMapView.setRegion raises on a span over 180 / 360 degrees; valid points can be further apart than that.
    @Test func enclosingNeverAsksForMoreThanTheGlobe() throws {
        let north = try #require(GeoPoint(latitude: 89.9, longitude: -179.9))
        let south = try #require(GeoPoint(latitude: -89.9, longitude: 179.9))
        let r = try #require(GeoRegion.enclosing([north, south]))
        #expect(r.latitudeDelta <= 180 && r.longitudeDelta <= 360)
    }
}
