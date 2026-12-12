// R-INT (10 Dec): v4 CommuterCoreTests' device tests (files, logs, diagnostics, CLLocation), parked by T3 in
// LCCore/Device_moved/Tests where no target compiled them; carried here onto the Device layer they test.
// moved: compares Domain's RoutePath.metres with CoreLocation's CLLocation.distance (Device)
import CoreLocation
import Foundation
import Testing
@testable import Domain

@Suite("Geodesic: Domain's distance agrees with CoreLocation (Device side)")
struct GeodesicAgainstCLLocationTests {

    @Test func agreesWithCLLocationAcrossLondonStretches() {
        var generator = SystemRandomNumberGenerator()
        var worst = 0.0
        for _ in 0..<500 {
            let la = Double.random(in: 51.40..<51.60, using: &generator), lo = Double.random(in: -0.30..<0.20, using: &generator)
            let la2 = la + Double.random(in: -0.02..<0.02, using: &generator), lo2 = lo + Double.random(in: -0.03..<0.03, using: &generator)
            let apple = CLLocation(latitude: la, longitude: lo).distance(from: CLLocation(latitude: la2, longitude: lo2))
            let ours = RoutePath.metres(Coordinate(latitude: la, longitude: lo), Coordinate(latitude: la2, longitude: lo2))
            worst = max(worst, abs(apple - ours) / max(apple, 1))
        }
        #expect(worst < 2e-4, "worst relative difference from LocationFix \(worst)")
    }
}
