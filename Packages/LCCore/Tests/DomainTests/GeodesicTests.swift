@testable import Domain
import Foundation
import Testing

// Change 260: `RoutePath.metres` is a pure function (not `LocationFix.distance`, which is not repeatable under load), so a route's
// geometry is the same every time it is built. It must still agree with Apple's distance, and never be NaN or negative.

@Suite("RoutePath.metres: a pure geodesic distance")
struct GeodesicTests {

    @Test func knownDistances() {
        // One degree of latitude at London is ~111.25 km; 0.001 degrees of longitude at 51.5 N is ~69.4 m.
        let a = Coordinate(latitude: 51.5, longitude: 0)
        #expect(abs(RoutePath.metres(a, Coordinate(latitude: 52.5, longitude: 0)) - 111_250) < 150)
        #expect(abs(RoutePath.metres(a, Coordinate(latitude: 51.5, longitude: 0.001)) - 69.4) < 0.3)
        #expect(RoutePath.metres(a, a) == 0)
    }

    @Test func symmetricAndRepeatable() {
        let a = Coordinate(latitude: 51.4871, longitude: 0.0312), b = Coordinate(latitude: 51.4874, longitude: 0.0318)
        #expect(RoutePath.metres(a, b) == RoutePath.metres(b, a))
        #expect((0..<100).allSatisfy { _ in RoutePath.metres(a, b) == RoutePath.metres(a, b) })
    }

    @Test func farOrAwkwardPairsAreFiniteAndNeverNegative() {
        let pairs: [(Coordinate, Coordinate)] = [
            (.init(latitude: 51.5, longitude: 0), .init(latitude: -51.5, longitude: 180)),   // near-antipodal: haversine stands in
            (.init(latitude: 90, longitude: 0), .init(latitude: -90, longitude: 0)),
            (.init(latitude: 0, longitude: 0), .init(latitude: 0, longitude: 179.9)),
            (.init(latitude: 51.5, longitude: 179.99), .init(latitude: 51.5, longitude: -179.99)),
        ]
        for (a, b) in pairs {
            let d = RoutePath.metres(a, b)
            #expect(d.isFinite && d >= 0, "\(a) to \(b): \(d)")
        }
    }
}
