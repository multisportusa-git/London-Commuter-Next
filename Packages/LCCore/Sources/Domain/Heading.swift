import Foundation

public enum Heading: Sendable {
    /// Compass bearing from a to b in degrees (0 = north, clockwise).
    /// Total (R16): a place that is not a number gives 0 (north) rather than NaN, which `Int()` traps on.
    public static func bearing(_ a: Coordinate, _ b: Coordinate) -> Double {
        guard a.latitude.isFinite, a.longitude.isFinite, b.latitude.isFinite, b.longitude.isFinite else { return 0 }
        let lat1 = a.latitude * .pi / 180, lat2 = b.latitude * .pi / 180
        let dLon = (b.longitude - a.longitude) * .pi / 180
        let y = sin(dLon) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLon)
        let degrees = (atan2(y, x) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
        return degrees.isFinite ? degrees : 0
    }

    /// The compass in `step`-degree buckets, for a "did it turn?" comparison. A bearing that is not a number
    /// is bucket 0 (the map used `Int(($0 / 3).rounded())`, which traps on NaN).
    public static func bucket(_ bearing: Double, step: Double = 3) -> Int {
        guard step.isFinite, step > 0 else { return Int(safe: bearing) }
        return Int(safe: (bearing / step).rounded())
    }
}

/// What the vehicle is doing, shown by the halo behind it.
public enum VehiclePhase: Equatable, Sendable {
    /// Between stops: the soft orange glow.
    case moving
    /// On the last stretch, the next stop is where you get off: orange
    /// glow, with a strobe running ahead to that stop on the map.
    case finalApproach
    /// Calling at a stop along the way: the orange glow radiating outward.
    case stopped
    /// At the stop it departs from: solid blue, radiating outward.
    case departing
    /// At the last stop: light red, radiating outward.
    case arrived
}
