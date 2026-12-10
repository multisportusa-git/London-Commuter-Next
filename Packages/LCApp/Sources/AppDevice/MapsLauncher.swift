import Device
import Domain
import Device
import MapKit

/// Shared "Open in Apple Maps" walking-directions launcher (Apple Maps
/// integration, build 8 — see apple-maps-implementation-plan.md §3.1/
/// §3.2). Both RouteSetupView's route map and CountdownView's walk-time
/// row hand off to Apple Maps the same way: walking directions from the
/// user's current location to a named destination coordinate.
///
/// Uses the class-level `MKMapItem.openMaps(with:launchOptions:)` (the
/// multi-item hand-off), not the single-item instance method
/// `openInMaps(launchOptions:)` — that one can't carry a "from current
/// location" source item alongside the destination the way this needs.
public enum MapsLauncher {
    /// Transit directions from one named place to another (v4 CommuteRoutes' hand-off).
    public static func openTransitDirections(from: (Coordinate, String), to: (Coordinate, String)) {
        func item(_ p: (Coordinate, String)) -> MKMapItem {
            let item = MKMapItem(placemark: MKPlacemark(coordinate: p.0.cl)); item.name = p.1; return item
        }
        MKMapItem.openMaps(with: [item(from), item(to)], launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeTransit])
    }

    public static func openWalkingDirections(to coordinate: Coordinate, name: String) {
        let placemark = MKPlacemark(coordinate: coordinate.cl)
        let destination = MKMapItem(placemark: placemark)
        destination.name = name
        MKMapItem.openMaps(with: [MKMapItem.forCurrentLocation(), destination],
                            launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeWalking])
    }
}
