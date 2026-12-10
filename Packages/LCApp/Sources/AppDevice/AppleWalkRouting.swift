import Device
import Domain
import Application
import Foundation
import MapKit

/// Device: Apple Maps walking directions (v4's calls from CountdownView and LeaveByBoardView, unchanged).
public struct AppleWalkRouting: WalkRouting {
    public init() {}

    public func etaFromHere(to place: Coordinate) async throws -> (seconds: Int, metres: Int) {
        let request = MKDirections.Request()
        request.source = MKMapItem.forCurrentLocation()
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: place.cl))
        request.transportType = .walking
        let eta = try await MKDirections(request: request).calculateETA()
        return (Int(eta.expectedTravelTime), Int(eta.distance))
    }

    public func route(from: Coordinate, to: Coordinate) async -> (seconds: Double, metres: Double, path: [Coordinate])? {
        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: from.cl))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: to.cl))
        request.transportType = .walking
        guard let response = try? await MKDirections(request: request).calculate(), let route = response.routes.first else { return nil }
        var coords = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid, count: route.polyline.pointCount)
        route.polyline.getCoordinates(&coords, range: NSRange(location: 0, length: route.polyline.pointCount))
        return (route.expectedTravelTime, route.distance, coords.map(Coordinate.init))
    }
}
