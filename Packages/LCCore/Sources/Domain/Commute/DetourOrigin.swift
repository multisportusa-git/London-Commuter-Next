import Foundation

/// R303: where a one-off trip ("Going somewhere else today?") starts. It was planned from the commute's origin (Charlton)
/// even with the rider standing at Aldgate. The origin is the station nearest a usable fix; with none near enough (or no
/// fix) the caller keeps the commute's own.
public enum DetourOrigin {
    /// A rider further than this from every station is not "at" one.
    public static let maxMetres: Metres = 800

    /// The nearest station-like place to `fix` within `maxMetres`: bus stops and piers are not an origin for the planner,
    /// and a place without a coordinate cannot be placed.
    public static func nearest(to fix: LocationFix, among stations: [Station]) -> Station? {
        guard fix.coordinate.isValid, fix.coordinate.latitude.isFinite, fix.coordinate.longitude.isFinite else { return nil }
        let places = stations.compactMap { s -> (Station, Metres)? in
            guard isStationLike(s), let c = s.coordinate, c.isValid else { return nil }
            let d = fix.distance(from: LocationFix(latitude: c.latitude, longitude: c.longitude))
            return d.isFinite && d <= maxMetres ? (s, d) : nil
        }
        return places.min { $0.1 < $1.1 }?.0
    }

    private static func isStationLike(_ s: Station) -> Bool {
        guard StationSearchCleanup.isBoardStation(s) else { return false }
        if ["490", "400", "930G"].contains(where: { s.id.hasPrefix($0) }) { return false }
        if let modes = s.modes, !modes.isEmpty, modes.allSatisfy({ $0 == "bus" }) { return false }
        return true
    }
}
