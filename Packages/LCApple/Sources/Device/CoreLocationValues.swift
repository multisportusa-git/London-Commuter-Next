import CoreLocation
import Domain

/// Device: Core Location's values become Domain's at the edge (the only place the two meet).
extension LocationFix {
    public init(_ l: CLLocation) {
        self.init(coordinate: Coordinate(latitude: l.coordinate.latitude, longitude: l.coordinate.longitude), altitude: l.altitude,
                  horizontalAccuracy: l.horizontalAccuracy, verticalAccuracy: l.verticalAccuracy, course: l.course,
                  speed: l.speed, timestamp: l.timestamp)
    }
}

extension Coordinate {
    /// Core Location's form, for the platform frameworks only (MapKit, Core Location).
    public var cl: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
    public init(_ c: CLLocationCoordinate2D) { self.init(latitude: c.latitude, longitude: c.longitude) }
}
