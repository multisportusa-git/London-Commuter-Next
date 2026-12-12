import Device
import Foundation
import CoreLocation
import Domain
import Application

/// v4's `LocationManager` (Apple Maps integration, build 7), the CoreLocation half: a single foreground fix per "do I
/// need your location" moment, never continuous tracking. It drives Application's `RiderLocation`, which the screens read.
@MainActor
public final class LocationManager: NSObject, CLLocationManagerDelegate {
    public let model: RiderLocation
    private let manager: CLLocationManager
    private let launch: DebugLaunch
    private let now: @MainActor () -> Date

    public convenience init(launch: DebugLaunch, now: @escaping @MainActor () -> Date) {
        self.init(launch: launch, now: now, manager: CLLocationManager())
    }

    /// Over a given manager (the seam for `AppDeviceTests`).
    init(launch: DebugLaunch, now: @escaping @MainActor () -> Date, manager: CLLocationManager) {
        self.manager = manager
        self.launch = launch; self.now = now
        var request: () -> Void = {}
        model = RiderLocation(request: { request() })
        super.init()
        request = { [weak self] in self?.requestIfNeeded() }
        model.update(status: Self.permission(manager.authorizationStatus, launch: launch),
                     isPrecise: manager.accuracyAuthorization == .fullAccuracy)
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        seedFromLastKnown()
    }

    /// Change 97 (F4): the phone's last known position, if from the last ten minutes, stands in until the fresh fix.
    private func seedFromLastKnown() {
        guard model.location == nil, model.status == .authorizedWhenInUse || model.status == .authorizedAlways,
              let last = manager.location, now().timeIntervalSince(last.timestamp) < 600 else { return }
        model.update(location: LocationFix(last))
    }

    private func requestIfNeeded() {
        switch model.status {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways: seedFromLastKnown(); manager.startUpdatingLocation()
        case .denied, .restricted: break
        }
    }

    /// The phone's permission, or in a DEBUG build the one forced by `-qaLocation` (P1-C-11).
    private static func permission(_ real: CLAuthorizationStatus, launch: DebugLaunch) -> LocationAuthorization {
        let s: CLAuthorizationStatus
        #if DEBUG
        s = QALocation.status(real, launch: launch, denied: .denied, restricted: .restricted)
        #else
        s = real
        #endif
        switch s {
        case .notDetermined: return .notDetermined
        case .restricted: return .restricted
        case .denied: return .denied
        case .authorizedAlways: return .authorizedAlways
        case .authorizedWhenInUse: return .authorizedWhenInUse
        @unknown default: return .denied
        }
    }

    nonisolated public func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated {
            model.update(status: Self.permission(manager.authorizationStatus, launch: launch),
                         isPrecise: manager.accuracyAuthorization == .fullAccuracy)
            switch model.status {
            case .authorizedWhenInUse, .authorizedAlways: manager.startUpdatingLocation()
            case .denied, .restricted: manager.stopUpdatingLocation()
            default: break
            }
        }
    }

    nonisolated public func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        MainActor.assumeIsolated {
            guard let latest = locations.last else { return }
            model.update(location: LocationFix(latest))
            // Change 202: stop only once the fix is fresh (10 s).
            if abs(latest.timestamp.timeIntervalSince(now())) <= 10 { manager.stopUpdatingLocation() }
        }
    }

    nonisolated public func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}
