import Foundation
import Testing
@testable import Domain

@Suite("Map framing")
struct MapFramingTests {
    // The Charlton area region the Stations map asked for on JB's phone (7 points, padded).
    private let charlton = GeoRegion(latitude: 51.4915, longitude: 0.0341, latitudeDelta: 0.0311, longitudeDelta: 0.0596)

    private func aspect(_ r: GeoRegion) -> Double { r.widthMetres / r.heightMetres }

    @Test func resultHasTheViewsShape() {
        for (w, h) in [(390.0, 377.0), (390.0, 491.0), (390.0, 383.0), (820.0, 300.0), (300.0, 800.0)] {
            let f = charlton.fitted(toViewWidth: w, height: h)
            #expect(abs(aspect(f) - w / h) < 1e-9, "\(w)x\(h): got aspect \(aspect(f))")
        }
    }

    @Test func containsTheOriginalAndKeepsTheCentre() {
        for (w, h) in [(390.0, 377.0), (390.0, 491.0), (820.0, 300.0), (300.0, 800.0)] {
            let f = charlton.fitted(toViewWidth: w, height: h)
            #expect(f.latitude == charlton.latitude && f.longitude == charlton.longitude)
            #expect(f.latitudeDelta >= charlton.latitudeDelta - 1e-12)
            #expect(f.longitudeDelta >= charlton.longitudeDelta - 1e-12)
        }
    }

    @Test func addsOnlyTheNeededAxis() {
        // Charlton is about 1.2 wide (width over height) in metres. A 2:1 view needs more width; a 1:2 view more height.
        let wideView = charlton.fitted(toViewWidth: 800, height: 400)
        #expect(wideView.latitudeDelta == charlton.latitudeDelta && wideView.longitudeDelta > charlton.longitudeDelta)
        let tallView = charlton.fitted(toViewWidth: 400, height: 800)
        #expect(tallView.longitudeDelta == charlton.longitudeDelta && tallView.latitudeDelta > charlton.latitudeDelta)
    }

    @Test func sameInputsSameOutputWhateverTheOrder() {
        // Layout reported 383, 491, 377 points high on the phone; only the last matters.
        let direct = charlton.fitted(toViewWidth: 390, height: 377)
        var viaSteps = charlton
        for h in [383.0, 491.0, 377.0] { viaSteps = charlton.fitted(toViewWidth: 390, height: h) }
        #expect(viaSteps == direct)
    }

    @Test func fittingIsIdempotent() {
        let once = charlton.fitted(toViewWidth: 390, height: 377)
        let twice = once.fitted(toViewWidth: 390, height: 377)
        #expect(abs(once.latitudeDelta - twice.latitudeDelta) < 1e-12 && abs(once.longitudeDelta - twice.longitudeDelta) < 1e-12)
    }

    @Test func degenerateInputsAreReturnedUnchanged() {
        #expect(charlton.fitted(toViewWidth: 0, height: 377) == charlton)
        #expect(charlton.fitted(toViewWidth: 390, height: 0) == charlton)
        let flat = GeoRegion(latitude: 51.5, longitude: 0, latitudeDelta: 0, longitudeDelta: 0.05)
        #expect(flat.fitted(toViewWidth: 390, height: 377) == flat)
    }
}
