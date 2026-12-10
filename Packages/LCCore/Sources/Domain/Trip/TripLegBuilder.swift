import Foundation

// Change 168 (lane 3, part 2): the route the rider follows (the planner's journey, as the legacy `TripStage.stages` and
// `CommuteRoute(journey:)` read it) turned into a multi-leg PlannedTrip, so the handover has legs to hand between.
//
// Rules (each one a test in TripLegBuilderTests):
// - Only rides are legs. Walks fold into the next ride's `walkSeconds` (summed); a walk of unknown length makes that
//   walk unknown (nil), never 0. A walk after the last ride is not a leg. A route with no ride is no trip (nil).
// - Stop codes are the planner's; a missing one is borrowed only from the same station (the walk that ends there, the
//   next ride boarding there), else left empty ("" never names a stop; the engine never asks for it). Never invented.
// - The line keeps the planner's id AND name (boards name "Elizabeth line" or "elizabeth"); an unknown mode is `.unknown`.
// - One line split into two rides at a stop with no walk (the planner's "change" at Canning Town on the same Jubilee
//   train) is one ride, unless it goes back the way it came.
// - Leg ids are "leg-N", unique in the trip, never reused by a replan (a dropped leg's snapshot memory must never attach
//   to a new one).
//
// Lane 1's JourneyContext (Change 166) names the whole trip; it reaches the plan through `TripRouteContext.stamp`, the one
// adapter (JourneyContext already has `stamp(_:)`: once lane 1 is merged, `extension JourneyContext: TripRouteContext {}`).

/// What a trip started from a followed route is stamped with (lane 1's `JourneyContext.stamp`).
public protocol TripRouteContext: Sendable {
    func stamp(_ plan: PlannedTrip) -> PlannedTrip
}

public enum TripLegBuilder {
    /// The ride legs of a planner route, numbered `leg-<firstNumber>` onward.
    public static func legs(from route: JourneyRoute, firstNumber: Int = 1) -> [TripPlanLeg] {
        var out: [TripPlanLeg] = []
        var walk: Double? = 0
        var walked = false
        var walkEndsAt: String?
        var cursor = date(route.departureTime)
        let rides = route.legs.enumerated().filter { !$0.element.isWalking }.map(\.offset)
        for (index, leg) in route.legs.enumerated() {
            let start = date(leg.departureTime) ?? cursor
            let end = date(leg.arrivalTime) ?? start.flatMap { s in leg.durationMinutes.map { s.addingTimeInterval(Double(max(0, $0)) * 60) } }
            cursor = end ?? cursor
            if leg.isWalking {
                walked = true
                let seconds = leg.durationMinutes.map { Double(max(0, $0)) * 60 }
                    ?? start.flatMap { s in end.map { max(0, $0.timeIntervalSince(s)) } }
                walk = walk.flatMap { w in seconds.map { w + $0 } }
                walkEndsAt = clean(leg.toId) ?? walkEndsAt
                continue
            }
            let mode = leg.wireMode ?? .unknown
            let nextRide = rides.first { $0 > index }.map { route.legs[$0] }
            let walkBeforeNext = nextRide != nil && route.legs[(index + 1)...].prefix { $0.isWalking }.contains { $0.isWalking }
            var board = StopRef(id: clean(leg.fromId) ?? "", name: leg.from ?? "", pointKind: mode.boardingPointKind,
                                latitude: leg.fromLat, longitude: leg.fromLon)
            if board.id.isEmpty {
                // Borrowed only from the same station: where the walk just ended, or where the last ride got off.
                if let w = walkEndsAt { board.id = w }
                else if let prev = out.last?.alight, !prev.id.isEmpty, LegHandover.sameStation(prev, board) { board.id = prev.id }
            }
            var alight: StopRef? = (leg.to?.isEmpty == false || clean(leg.toId) != nil)
                ? StopRef(id: clean(leg.toId) ?? "", name: leg.to ?? "", latitude: leg.toLat, longitude: leg.toLon) : nil
            if let a = alight, a.id.isEmpty, let n = nextRide, !walkBeforeNext, let nid = clean(n.fromId),
               LegHandover.sameStation(a, StopRef(id: nid, name: n.from ?? "")) {
                alight?.id = nid
            }
            let walkSeconds: Double?
            if walked { walkSeconds = walk }
            else if let prev = out.last?.alight {
                // No walk between two rides: none needed only at the very same stop code. Two codes of one station (the
                // tube and the bus station at North Greenwich) is a walk of unknown length, never "already there".
                walkSeconds = !prev.id.isEmpty && prev.id == board.id ? 0 : nil
            } else {
                walkSeconds = nil
            }
            let line = lineRef(leg)
            var made = TripPlanLeg(id: "", mode: mode, line: line, board: board, alight: alight,
                                   direction: direction(from: board, to: alight), towards: leg.directions?.first,
                                   plannedDeparture: start, plannedArrival: end, walkSeconds: walkSeconds)
            if !walked, let last = out.last, continues(last, with: made) {
                made = merged(last, made)
                out[out.count - 1] = made
            } else {
                out.append(made)
            }
            walk = 0
            walked = false
            walkEndsAt = nil
        }
        return out.enumerated().map { i, l in
            var l = l
            l.id = "leg-\(firstNumber + i)"
            return l
        }
    }

    /// The trip for a followed route; nil when it has nothing to ride. The context (lane 1) stamps it.
    public static func plan(following route: JourneyRoute, context: (any TripRouteContext)?, origin: TripOrigin, id: String,
                            now: Date) -> PlannedTrip? {
        let made = legs(from: route)
        guard !made.isEmpty else { return nil }
        let p = PlannedTrip(id: id, legs: made, origin: origin, createdAt: now)
        return context?.stamp(p) ?? p
    }

    /// The trip replanned mid-way: its first `count` legs (already ridden, or being ridden) kept exactly, the rest from
    /// `route`. The trip's id, origin, creation time (and anything else it carries, such as lane 1's context) stay. nil
    /// when the route has nothing to ride (nothing changes).
    ///
    /// Note: the new route's first walk is "from where the rider is", and the engine counts a walk from when the rider got
    /// off the previous leg (`TripEngine.interchangeReadyAt`), so a walk already underway at the replan is counted twice
    /// (see `TripEngine.replan`, known limit). No caller yet.
    public static func replan(_ trip: PlannedTrip, keeping count: Int, with route: JourneyRoute) -> PlannedTrip? {
        let kept = Array(trip.legs.prefix(max(0, min(count, trip.legs.count))))
        let used = trip.legs.compactMap { number($0.id) }.max() ?? trip.legs.count
        var fresh = legs(from: route, firstNumber: max(used, trip.legs.count) + 1)
        guard !fresh.isEmpty else { return nil }
        if let a = kept.last?.alight, fresh[0].walkSeconds == nil, !a.id.isEmpty, a.id == fresh[0].board.id { fresh[0].walkSeconds = 0 }
        var p = trip
        p.legs = kept + fresh
        return p
    }

    // MARK: Pieces

    static func date(_ s: String?) -> Date? {
        s.flatMap(DepartureFormatting.date(fromISO8601:)).flatMap { $0.isFiniteInstant ? $0 : nil }
    }

    static func clean(_ id: String?) -> String? {
        guard let t = id?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return Placeholder.clean(t)
    }

    static func number(_ id: String) -> Int? {
        guard id.hasPrefix("leg-") else { return nil }
        return Int(id.dropFirst(4))
    }

    /// The planner's line: its id (else a slug of the name) and its name (else the label).
    static func lineRef(_ leg: JourneyLeg) -> LineRef {
        let name = leg.lineName.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 } ?? leg.label
        let slug = name.lowercased().replacingOccurrences(of: " & ", with: "-").split(whereSeparator: { $0 == " " }).joined(separator: "-")
        return LineRef(id: clean(leg.lineId) ?? slug, name: name)
    }

    /// The same stop: one code, or one station under two codes.
    static func sameStop(_ a: StopRef, _ b: StopRef) -> Bool {
        if !a.id.isEmpty, a.id == b.id { return true }
        return LegHandover.sameStation(a, b)
    }

    /// The worked-out direction from the boarding stop to the alighting stop (italic bound; the board's sign wins later).
    static func direction(from a: StopRef, to b: StopRef?) -> DirectionLabel? {
        guard let p = coordinate(a), let q = b.flatMap(coordinate) else { return nil }
        let dy = (q.latitude - p.latitude) * 111_320
        let dx = (q.longitude - p.longitude) * 111_320 * cos(p.latitude * .pi / 180)
        guard (dx * dx + dy * dy).squareRoot() >= 200 else { return nil }
        let bearing = Heading.bearing(p, q)
        guard let heading = CompassPoint8.from(bearing: bearing) else { return nil }
        return DirectionLabel(sign: nil, heading: heading, basis: .endpoints, bearing: bearing)
    }

    static func coordinate(_ s: StopRef) -> Coordinate? {
        guard let lat = s.latitude, let lon = s.longitude, abs(lat) <= 90, abs(lon) <= 180, lat != 0 || lon != 0 else { return nil }
        return Coordinate(latitude: lat, longitude: lon)
    }

    /// `next` carries on `last`'s ride: the same line and mode, boarding where `last` gets off, not back the way it came.
    static func continues(_ last: TripPlanLeg, with next: TripPlanLeg) -> Bool {
        guard last.mode == next.mode, let a = last.line, let b = next.line,
              TripPlan.lineKey(a.id) == TripPlan.lineKey(b.id) || TripPlan.lineKey(a.name) == TripPlan.lineKey(b.name),
              let off = last.alight, sameStop(off, next.board) else { return false }
        if let p = coordinate(last.board), let m = coordinate(off), let q = next.alight.flatMap(coordinate) {
            let k = cos(m.latitude * .pi / 180)
            let first = ((m.latitude - p.latitude), (m.longitude - p.longitude) * k)
            let second = ((q.latitude - m.latitude), (q.longitude - m.longitude) * k)
            if first.0 * second.0 + first.1 * second.1 < 0 { return false }
        }
        return true
    }

    static func merged(_ last: TripPlanLeg, _ next: TripPlanLeg) -> TripPlanLeg {
        var m = last
        m.alight = next.alight
        m.plannedArrival = next.plannedArrival ?? last.plannedArrival
        m.towards = last.towards ?? next.towards
        m.direction = direction(from: last.board, to: next.alight) ?? last.direction
        return m
    }
}

/// Lane 1's JourneyContext (Change 166) is the context a followed route's trip is stamped with.
extension JourneyContext: TripRouteContext {}
