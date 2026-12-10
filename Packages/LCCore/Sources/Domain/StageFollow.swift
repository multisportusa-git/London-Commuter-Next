import Foundation

/// Change 214 (R28): the legacy Commute tab's three position decisions while following a route: "on the way here or
/// already at it" (a later stage's board), "which stage am I at" and "well away from the start after the aimed train
/// left" (missed it). Feed it `LocationManager.trustedFix()` (Change 202: permission, precise, at most 100 m and 2 min).
public enum StageFollow {
    /// At a station: within this of it.
    public static let nearMetres: Metres = 300
    /// Missed the first train: further than this from its station once it has left.
    public static let awayMetres: Metres = 800

    /// Whether the fix puts the rider at the point: the whole accuracy circle is within `nearMetres` of it.
    public static func isAt(_ fix: LocationFix?, _ point: Coordinate?) -> Bool {
        guard let (distance, accuracy) = measure(fix, point) else { return false }
        return distance + accuracy < nearMetres
    }

    /// The stage the fix puts the rider at (the nearest one within `nearMetres`), else nil.
    public static func stage(at fix: LocationFix?, among stages: [(id: Int, coordinate: Coordinate?)]) -> Int? {
        // Ranked by distance + accuracy, which is ranking by distance (one fix, one accuracy for every stage).
        let near = stages.compactMap { stage -> (Int, Metres)? in
            guard let (distance, accuracy) = measure(fix, stage.coordinate) else { return nil }
            return (stage.id, distance + accuracy)
        }.min { $0.1 < $1.1 }
        guard let near, near.1 < nearMetres else { return nil }
        return near.0
    }

    /// Whether the fix puts the rider well away from the point: the whole accuracy circle is beyond `awayMetres`.
    public static func isWellAway(_ fix: LocationFix?, from point: Coordinate?) -> Bool {
        guard let (distance, accuracy) = measure(fix, point) else { return false }
        return distance - accuracy > awayMetres
    }

    /// Distance from the fix to the point and the fix's accuracy, or nil when either cannot place anything: a (0,0),
    /// non-finite or out-of-range place, or an accuracy that is negative (CoreLocation: no position) or not finite.
    private static func measure(_ fix: LocationFix?, _ point: Coordinate?) -> (Metres, Double)? {
        guard let fix, let point, fix.coordinate.isUsablePlace, point.isUsablePlace else { return nil }
        let accuracy = fix.horizontalAccuracy
        guard accuracy.isFinite, accuracy >= 0 else { return nil }
        let distance = fix.distance(from: LocationFix(latitude: point.latitude, longitude: point.longitude))
        guard distance.isFinite else { return nil }
        return (distance, accuracy)
    }
}

extension Coordinate {
    /// Change 214 (R25): a planner's coordinate pair as a place, or nil when either is missing or the pair is (0,0),
    /// non-finite or out of range (a broker answer with no position must not become a station or a direction).
    public static func usablePlace(lat: Double?, lon: Double?) -> Coordinate? {
        guard let lat, let lon else { return nil }
        let place = Coordinate(latitude: lat, longitude: lon)
        return place.isUsablePlace ? place : nil
    }
}
