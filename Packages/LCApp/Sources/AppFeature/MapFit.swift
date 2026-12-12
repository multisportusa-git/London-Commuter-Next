import Domain
import MapKit
import SwiftUI
import Presentation

/// The map region that holds a set of points, with room around them.
enum MapFit {
    static func region(for points: [Coordinate], padding: Double = 1.5, minSpan: Double = 0.004) -> MKCoordinateRegion {
        let valid = points.filter { CLLocationCoordinate2DIsValid($0.cl) }
        guard let first = valid.first else {
            return MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 51.5074, longitude: -0.1278),
                                      span: MKCoordinateSpan(latitudeDelta: 0.12, longitudeDelta: 0.12))
        }
        var minLat = first.latitude, maxLat = first.latitude, minLon = first.longitude, maxLon = first.longitude
        for p in valid {
            minLat = min(minLat, p.latitude); maxLat = max(maxLat, p.latitude)
            minLon = min(minLon, p.longitude); maxLon = max(maxLon, p.longitude)
        }
        return MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2, longitude: (minLon + maxLon) / 2),
            span: MKCoordinateSpan(latitudeDelta: max(minSpan, (maxLat - minLat) * padding),
                                   longitudeDelta: max(minSpan, (maxLon - minLon) * padding)))
    }
}
