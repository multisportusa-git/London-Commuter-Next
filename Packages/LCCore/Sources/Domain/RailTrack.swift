import Foundation

// Change 100 (F5): rail drawn on the track, from data the app already has.
//
// JB, field test 2026-10-13: the DLR and Jubilee were drawn as straight
// lines between stations, the train well off the real track, and the
// station dots away from where trains stop. TfL's Line/Route/Sequence
// shape for tube and DLR is only the stations (Jubilee: 27 points for 27
// stations). TfL's Journey Planner, which the app already calls, returns
// the track itself: one journey from a branch's first station to its last
// on that line is the whole branch (Jubilee Stratford-Stanmore: 658 points;
// DLR Bank-Woolwich Arsenal: 481), measured 2026-10-14. As buses take the
// road from Apple Maps, rail now takes the track from the planner.

public enum RailTrack {
    /// The app-level mode token the broker's journey call takes for a leg's
    /// or departure's mode ("national-rail" is "rail" there).
    public static func plannerMode(_ mode: String?) -> String? {
        guard let mode, !mode.isEmpty else { return nil }
        return mode == "national-rail" ? "rail" : mode
    }

    /// A planner path no denser than the stops it joins is station-to-
    /// station chords, not track (TfL sometimes sends a 2-point leg: the
    /// Thameslink Woolwich Arsenal-Charlton, 2026-10-14).
    public static func isChords(_ path: [Coordinate], stops: Int) -> Bool {
        path.count <= max(stops, 2) + 2
    }

    /// The planner's track for a whole branch: of `routes` (first station to
    /// last), the first whose rides are all on this line, joined in order,
    /// kept only if the branch's stations lie on it in order. Nil otherwise,
    /// so the caller keeps the line it has.
    /// `sameLine: false` (National Rail): any operator's journey will do,
    /// since they share the rails; the stations still have to lie on it.
    public static func pick(routes: [JourneyRoute], lineId: String?, lineName: String,
                            stations: [Coordinate?], tolerance: Double = 150,
                            sameLine: Bool = true) -> [Coordinate]? {
        let wanted = TripPlan.lineKey(lineName)
        func onLine(_ leg: JourneyLeg) -> Bool {
            if let lineId, let id = leg.lineId, !id.isEmpty, id.caseInsensitiveCompare(lineId) == .orderedSame { return true }
            return TripPlan.lineKey(leg.lineName ?? leg.label) == wanted
        }
        for route in routes {
            let rides = route.legs.filter { !$0.isWalking }
            guard !rides.isEmpty, sameLine ? rides.allSatisfy(onLine) : rides.allSatisfy({ $0.mode != "bus" }) else { continue }
            var joined: [Coordinate] = []
            for leg in rides {
                var piece = leg.coordinates
                if let last = joined.last, let first = piece.first,
                   LocationFix(latitude: last.latitude, longitude: last.longitude)
                       .distance(from: LocationFix(latitude: first.latitude, longitude: first.longitude)) < 1 {
                    piece.removeFirst()
                }
                joined += piece
            }
            if fits(joined, stations: stations, tolerance: tolerance) { return joined }
        }
        return nil
    }

    /// Every station with a place lies within `tolerance` of the track, in
    /// the track's own order (one that doubles back is not this branch).
    static func fits(_ track: [Coordinate], stations: [Coordinate?], tolerance: Double) -> Bool {
        let path = RoutePath(RouteSmoothing.dedupe(track))
        let known = stations.compactMap { $0 }
        guard path.isUsable, known.count >= 2, track.count > known.count else { return false }
        var previous = -Double.infinity
        for station in known {
            guard let p = path.project(station), p.offset <= tolerance, p.chainage >= previous - 50 else { return false }
            previous = p.chainage
        }
        return true
    }
}
