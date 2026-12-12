import Foundation

/// A place on the earth in degrees (WGS84). Replaces CoreLocation's value type in the core (trial, COA B): the core
/// never imports a device framework; Device maps `LocationFix` to `LocationFix` at the port.
public typealias Degrees = Double
public typealias Metres = Double

public struct Coordinate: Hashable, Sendable, Codable {
    public var latitude: Degrees
    public var longitude: Degrees
    public init(latitude: Degrees, longitude: Degrees) { self.latitude = latitude; self.longitude = longitude }
    public init() { self.init(latitude: 0, longitude: 0) }
    /// CoreLocation's rule: latitude within ±90, longitude within ±180.
    public var isValid: Bool { abs(latitude) <= 90 && abs(longitude) <= 180 }
}

/// One position fix from the rider's device (Device builds it from `LocationFix`).
public struct LocationFix: Sendable, Equatable {
    public let coordinate: Coordinate
    public let altitude: Metres
    public let horizontalAccuracy: Metres
    public let verticalAccuracy: Metres
    public let course: Degrees
    public let speed: Double
    public let timestamp: Date
    public init(coordinate: Coordinate, altitude: Metres, horizontalAccuracy: Metres, verticalAccuracy: Metres,
                course: Degrees, speed: Double, timestamp: Date) {
        self.coordinate = coordinate; self.altitude = altitude; self.horizontalAccuracy = horizontalAccuracy
        self.verticalAccuracy = verticalAccuracy; self.course = course; self.speed = speed; self.timestamp = timestamp
    }
    public init(coordinate: Coordinate, altitude: Metres, horizontalAccuracy: Metres, verticalAccuracy: Metres, timestamp: Date) {
        self.init(coordinate: coordinate, altitude: altitude, horizontalAccuracy: horizontalAccuracy,
                  verticalAccuracy: verticalAccuracy, course: -1, speed: -1, timestamp: timestamp)
    }
    public init(latitude: Degrees, longitude: Degrees) {
        self.init(coordinate: Coordinate(latitude: latitude, longitude: longitude), altitude: 0, horizontalAccuracy: 0,
                  verticalAccuracy: -1, course: -1, speed: -1, timestamp: Date(timeIntervalSinceReferenceDate: 0))
    }
    /// Metres on the WGS-84 ellipsoid: v4's own pure geodesic (`RoutePath.metres`, Change 260), which agrees with
    /// `CLLocation.distance` within 2e-4 (that cross-check runs in Device, which has CoreLocation).
    public func distance(from other: LocationFix) -> Metres { RoutePath.metres(coordinate, other.coordinate) }
}
