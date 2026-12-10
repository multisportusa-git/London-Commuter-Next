import Foundation

// Change 168 (B→C lane 3; Phase B item 2, last clause): the rules for handing a trip over from leg n to leg n+1, as pure
// functions over the cycle 1 trip contract (PlannedTrip legs, LegMemory). TripEngine (CommuterFeatures) applies them;
// keeping them here lets the Watch, the replay sweep and lane 1's JourneyContext read the same rules.
//
// Leg identity is the plan's: `TripPlanLeg.id` within one `PlannedTrip` (matched by id, never by position, as the
// snapshot already does). A JourneyContext (Change 166) names the whole trip and never a leg, so nothing here reads it.
//
// Robustness: every rule is total. A missing or unreadable time gives "unknown" (nil, or the old behaviour), never a
// crash or a guess shown as fact; a clock moved back never lengthens a walk past its own length.

/// Why the app ended a leg (kept in the snapshot so a relaunch, and the replay sweep, know whether arrival was seen).
public enum LegEndReason: String, TolerantWireEnum, CaseIterable {
    /// The run's own data (or, held, the rider's fix) said it reached the alighting stop.
    case arrived
    /// The run reached the end of its line (alighting stop unknown).
    case endOfRun
    /// A time bound ended it with no arrival seen (held overrun, an unknown alighting stop's cap, or no data at all past
    /// the expected arrival plus `LegHandover.unconfirmedArrivalGrace`).
    case unconfirmed
    /// No arrival in the data, but a usable fix put the rider at the next leg's boarding stop.
    case atNextStop
    case unknown
}

public enum LegHandover {
    /// With no live data saying where the run is, a leg is handed over this long after its expected arrival (the last
    /// live estimate, else the plan's): a delay longer than this with no data at all is rarer than a lost signal.
    public static let unconfirmedArrivalGrace: TimeInterval = 15 * 60
    /// A departure this close before the rider can be at the stop still counts as reachable (the board's rounding).
    public static let reachSlack: TimeInterval = 30
    /// Two stops with the same station name further apart than this are not one change station.
    public static let sameStationMetres: Double = 500

    /// When the rider can be at the next leg's boarding point: when they got off the previous leg (else when the app
    /// ended it) plus the walk. nil when either is unknown or unreadable.
    public static func readyAt(previous: LegMemory?, walk: TimeInterval?) -> Date? {
        guard let start = previous?.alightedAt ?? previous?.endedAt, start.isFiniteInstant else { return nil }
        let w = walk.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil } ?? 0
        return start.addingTimeInterval(w)
    }

    /// Seconds of walk still ahead at `now`: between 0 and the walk's own length (a clock moved back never makes it
    /// longer). With no `readyAt`, the whole walk (the rule before Change 168).
    public static func remainingWalk(readyAt: Date?, walk: TimeInterval?, now: Date) -> TimeInterval {
        let w = walk.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil } ?? 0
        guard let readyAt, readyAt.isFiniteInstant, now.isFiniteInstant else { return w }
        return min(w, max(0, readyAt.timeIntervalSince(now)))
    }

    /// Whether a departure at `departure` can be made by a rider at the stop from `readyBy`.
    public static func isReachable(_ departure: Date, readyBy: Date) -> Bool {
        guard departure.isFiniteInstant, readyBy.isFiniteInstant else { return true }
        return departure >= readyBy.addingTimeInterval(-reachSlack)
    }

    /// Whether two stops are one change station under two codes (a hub and its child, a bus stop named for the
    /// station, `940GZZDL…` and `940GZZLU…`): the same station name, and not far apart when both positions are known.
    public static func sameStation(_ a: StopRef, _ b: StopRef) -> Bool {
        let ka = TripPlan.placeKey(a.name), kb = TripPlan.placeKey(b.name)
        guard !ka.isEmpty, ka == kb else { return false }
        if let la = a.latitude, let oa = a.longitude, let lb = b.latitude, let ob = b.longitude {
            let dy = (lb - la) * 111_320
            let dx = (ob - oa) * 111_320 * cos(la * .pi / 180)
            let d = (dx * dx + dy * dy).squareRoot()
            guard d.isFinite, d <= sameStationMetres else { return false }
        }
        return true
    }

    /// The next leg's boarding stop for position checks: its own, or, when it has no position and the previous leg's
    /// alighting stop is the same station under another code, with that stop's position.
    public static func boardStop(next: TripPlanLeg, previousAlight: StopRef?) -> StopRef {
        var board = next.board
        guard board.latitude == nil || board.longitude == nil, let p = previousAlight, p.id != board.id,
              sameStation(p, board), let lat = p.latitude, let lon = p.longitude else { return board }
        board.latitude = lat
        board.longitude = lon
        return board
    }

    /// Another code to ask for the next leg's departures when the plan's gives nothing usable: the previous leg's
    /// alighting stop when it is the same station under another code. nil when there is none.
    public static func alternateBoardID(next: TripPlanLeg, previousAlight: StopRef?) -> String? {
        guard let p = previousAlight, !p.id.isEmpty, p.id != next.board.id, sameStation(p, next.board) else { return nil }
        return p.id
    }

    /// For a riding leg whose data no longer says where the run is: the time it is reckoned to have ended (its
    /// expected arrival) once `now` is past that plus `unconfirmedArrivalGrace`; nil while it is not (or with no
    /// readable expected arrival). A clock moved back is never past it.
    public static func unconfirmedEnd(expectedArrival: Date?, plannedArrival: Date?, now: Date) -> Date? {
        guard now.isFiniteInstant,
              let expected = [expectedArrival, plannedArrival].compactMap({ $0 }).first(where: \.isFiniteInstant) else { return nil }
        return now > expected.addingTimeInterval(unconfirmedArrivalGrace) ? expected : nil
    }
}
