@testable import AppDevice
import Application
import CoreLocation
import Device
import Domain
import Foundation
import MapKit
import Testing

/// A location manager that answers what a test sets and keeps what it was asked; it never reaches the phone's GPS.
private final class FakeManager: CLLocationManager {
    var status = CLAuthorizationStatus.notDetermined, accuracy = CLAccuracyAuthorization.fullAccuracy, last: CLLocation?
    var calls: [String] = []
    override var authorizationStatus: CLAuthorizationStatus { status }
    override var accuracyAuthorization: CLAccuracyAuthorization { accuracy }
    override var location: CLLocation? { last }
    override func requestWhenInUseAuthorization() { calls.append("ask") }
    override func startUpdatingLocation() { calls.append("start") }
    override func stopUpdatingLocation() { calls.append("stop") }
}

@MainActor @Suite struct LocationManagerTests {
    private let now = Date(timeIntervalSince1970: 1_792_000_000)
    private func fix(_ age: TimeInterval, lat: Double = 51.5) -> CLLocation {
        CLLocation(coordinate: .init(latitude: lat, longitude: -0.1), altitude: 12, horizontalAccuracy: 20, verticalAccuracy: 5, course: 90, speed: 1.5,
                   timestamp: now.addingTimeInterval(-age))
    }
    private func made(_ status: CLAuthorizationStatus, last: CLLocation? = nil, _ arguments: [String] = [],
                      accuracy: CLAccuracyAuthorization = .fullAccuracy) -> (LocationManager, FakeManager) {
        let fake = FakeManager(); fake.status = status; fake.last = last; fake.accuracy = accuracy
        let now = now
        return (LocationManager(launch: DebugLaunch(arguments: arguments), now: { now }, manager: fake), fake)
    }

    @Test func eachPermissionIsMapped() {
        let all: [(CLAuthorizationStatus, LocationAuthorization)] = [(.notDetermined, .notDetermined), (.restricted, .restricted), (.denied, .denied),
                                                                     (.authorizedAlways, .authorizedAlways), (.authorizedWhenInUse, .authorizedWhenInUse)]
        for (real, ours) in all { #expect(made(real).0.model.status == ours) }
        #expect(made(.authorizedWhenInUse).0.model.isPrecise)
        #expect(!made(.authorizedWhenInUse, accuracy: .reducedAccuracy).0.model.isPrecise)
        #expect(made(.authorizedWhenInUse, ["app", "-qaLocation", "denied"]).0.model.status == .denied, "the QA launch value wins in DEBUG")
    }

    @Test func startsFromTheLastKnownFixOnlyWhenRecentAndAllowed() {
        let (recent, fake) = made(.authorizedWhenInUse, last: fix(599))
        #expect(recent.model.location == LocationFix(fix(599)))
        #expect(recent.model.location?.coordinate == Coordinate(latitude: 51.5, longitude: -0.1))
        #expect(fake.delegate === recent && fake.desiredAccuracy == kCLLocationAccuracyHundredMeters)
        #expect(fake.calls.isEmpty, "nothing is asked of the phone before a screen asks")
        #expect(made(.authorizedWhenInUse, last: fix(600)).0.model.location == nil)
        #expect(made(.denied, last: fix(1)).0.model.location == nil)
    }

    @Test func aScreensRequestAsksStartsOrDoesNothing() {
        for (status, calls) in [(CLAuthorizationStatus.notDetermined, ["ask"]), (.authorizedWhenInUse, ["start"]), (.authorizedAlways, ["start"]),
                                (.denied, []), (.restricted, [])] {
            let (manager, fake) = made(status)
            manager.model.requestIfNeeded()
            #expect(fake.calls == calls, "\(status.rawValue)")
        }
    }

    @Test func aPermissionChangeStartsOrStopsAndDropsTheFix() {
        let (manager, fake) = made(.authorizedWhenInUse, last: fix(5))
        fake.status = .denied
        manager.locationManagerDidChangeAuthorization(fake)
        #expect(manager.model.status == .denied && manager.model.location == nil && fake.calls == ["stop"])
        fake.status = .authorizedWhenInUse; fake.accuracy = .reducedAccuracy
        manager.locationManagerDidChangeAuthorization(fake)
        #expect(manager.model.status == .authorizedWhenInUse && !manager.model.isPrecise && fake.calls == ["stop", "start"])
    }

    @Test func updatesStopOnceTheFixIsFresh() {
        let (manager, fake) = made(.authorizedWhenInUse)
        manager.locationManager(fake, didUpdateLocations: [])
        #expect(manager.model.location == nil)
        manager.locationManager(fake, didUpdateLocations: [fix(60, lat: 51.1), fix(11, lat: 51.2)])
        #expect(manager.model.location?.coordinate.latitude == 51.2 && fake.calls.isEmpty, "an old fix is used, and the updates go on")
        manager.locationManager(fake, didFailWithError: CLError(.locationUnknown))
        #expect(manager.model.location?.coordinate.latitude == 51.2, "a failed update keeps the last fix")
        manager.locationManager(fake, didUpdateLocations: [fix(10, lat: 51.3)])
        #expect(manager.model.location?.coordinate.latitude == 51.3 && fake.calls == ["stop"])
    }
}

@Suite struct MapsLauncherTests {
    @Test func directionsGoFromAndToTheNamedPlacesByTransit() {
        var opened: [(items: [MKMapItem], options: [String: Any])] = []
        MapsLauncher.openTransitDirections(from: (Coordinate(latitude: 51.4866, longitude: 0.0314), "Charlton"),
                                           to: (Coordinate(latitude: 51.5035, longitude: -0.0187), "Canary Wharf")) { opened.append(($0, $1)) }
        #expect(opened.count == 1)
        #expect(opened.first?.items.map(\.name) == ["Charlton", "Canary Wharf"])
        #expect(opened.first?.items.map(\.placemark.coordinate.latitude) == [51.4866, 51.5035])
        #expect(opened.first?.items.map(\.placemark.coordinate.longitude) == [0.0314, -0.0187])
        #expect(opened.first?.options as? [String: String] == [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeTransit])
    }
    @MainActor @Test func theSettingsPageIsThisApps() {
        #expect(URL(string: SystemPages.settingsURLString)?.scheme == "app-settings")
    }
}
