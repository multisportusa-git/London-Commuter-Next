import Domain
import Device
import Foundation
import MapKit

/// Choose journey's "Open in Apple Maps": transit directions between two named places (the multi-item hand-off,
/// `MKMapItem.openMaps(with:launchOptions:)`, which can carry both ends).
public enum MapsLauncher {
    /// Transit directions from one named place to another (v4 CommuteRoutes' hand-off).
    public static func openTransitDirections(from: (Coordinate, String), to: (Coordinate, String)) {
        openTransitDirections(from: from, to: to, open: { MKMapItem.openMaps(with: $0, launchOptions: $1) })
    }

    /// With a given opener (the seam for `AppDeviceTests`).
    static func openTransitDirections(from: (Coordinate, String), to: (Coordinate, String), open: ([MKMapItem], [String: Any]) -> Void) {
        func item(_ p: (Coordinate, String)) -> MKMapItem {
            let item = MKMapItem(placemark: MKPlacemark(coordinate: p.0.cl)); item.name = p.1; return item
        }
        open([item(from), item(to)], [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeTransit])
    }
}

/// The system's Settings page for this app, and opening a URL outside the app (UIKit's `UIApplication`, which MapKit brings).
@MainActor
public enum SystemPages {
    public static var settingsURLString: String { UIApplication.openSettingsURLString }
    public static func open(_ url: URL) { UIApplication.shared.open(url) }
}
