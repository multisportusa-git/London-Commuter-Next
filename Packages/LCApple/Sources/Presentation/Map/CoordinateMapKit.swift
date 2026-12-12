import Application
import CoreLocation
import Domain

/// Presentation's one bridge from Domain's coordinate to MapKit's (trial T2): the core never sees CoreLocation.
extension Coordinate {
    public var cl: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
}
extension CLLocationCoordinate2D {
    public var domain: Coordinate { Coordinate(latitude: latitude, longitude: longitude) }
}
