import Foundation

// Leave-by maths (build 10, moved from LeaveByModel in S2): which
// departures to list for a trip, when to walk out of the door for each,
// and which one to aim for. LeaveByModel (app) owns the fetching.

/// The walk to the boarding station.
public struct WalkEstimate: Equatable, Sendable {
    public let seconds: Int
    public let metres: Int
    /// false when Apple Maps couldn't route and this is a straight-line
    /// estimate.
    public let routed: Bool
    /// You are standing at the stop (Change 94, F1): no walk, no buffer,
    /// and whatever is due now is the one to board.
    public let atStop: Bool

    public init(seconds: Int, metres: Int, routed: Bool, atStop: Bool = false) {
        self.seconds = seconds
        self.metres = metres
        self.routed = routed
        self.atStop = atStop
    }

    /// Within this of the stop (or of your GPS accuracy, if that is
    /// worse, up to 300 m) you are at it, not walking to it.
    public static let atStopRadius: Double = 150

    public static func isAtStop(distance: Double, accuracy: Double) -> Bool {
        distance <= max(atStopRadius, min(max(accuracy, 0), 300))
    }

    public var minutes: Int { max(1, Int((Double(seconds) / 60).rounded(.up))) }
    /// Beyond this you are not "walking to the station" - leave-by maths
    /// would be noise.
    public var isWalkable: Bool { seconds <= 45 * 60 }
    public var distanceLabel: String {
        metres >= 1000 ? String(format: "%.1f km", Double(metres) / 1000) : "\(Int((Double(metres) / 10).rounded()) * 10) m"
    }
}

public enum LeaveBy {
    public struct Row: Identifiable, Sendable {
        /// `boardNow` and `wait` only when you are at the stop: due within
        /// two minutes, or later.
        public enum Reach: Sendable { case leave(Date), leaveNow, tooTight, beforeArrival, unknown, boardNow, wait }
        public let departure: Departure
        public let route: JourneyRoute?
        /// The time to show. For a train that is late with no estimate this is the last estimate seen, else the
        /// timetable (so a layout has something to draw): never count down to it, read `timing` (R22).
        public let expected: Date?
        public let reach: Reach
        public let isCancelled: Bool
        /// Has it left, is it late with no estimate (R21, R22). Show and count down by this, never by `expected`.
        public let timing: DepartureTiming

        public init(departure: Departure, route: JourneyRoute?, expected: Date?, reach: Reach, isCancelled: Bool,
                    timing: DepartureTiming = .unknown) {
            self.departure = departure
            self.route = route
            self.expected = expected
            self.reach = reach
            self.isCancelled = isCancelled
            self.timing = timing
        }

        public var id: String { departure.id }
        public var isCatchable: Bool {
            if isCancelled { return false }
            switch reach {
            case .leave, .leaveNow, .unknown, .boardNow, .wait: return true
            case .tooTight, .beforeArrival: return false
            }
        }
        public var isBoardNow: Bool {
            if case .boardNow = reach { return !isCancelled }
            return false
        }
        /// You are at the stop and this one has not left yet.
        public var isAtStopReach: Bool {
            switch reach {
            case .boardNow, .wait: return !isCancelled
            default: return false
            }
        }
    }

    /// The rows to list. `unmatchedFallback` is true when a trip is set but
    /// no departure could be tied to it, so the board shows everything.
    /// `earliest`: on a change station's board while you are still on your
    /// way there, trains leaving before this moment are ones you cannot be on.
    /// `listedAt`: when the board these departures came from was fetched; a train past its time that a fresh fetch
    /// still lists is not "left" (DepartureTiming.resolve).
    /// `memory`: the last real estimate seen for each service, so a train that turns "Delayed" with no
    /// estimate keeps it instead of falling back to the timetable (R22).
    public static func rows(departures all: [Departure], plan: TripPlan, hasDestination: Bool, walk: WalkEstimate?,
                            earliest: Date?, showAll: Bool, now: Date,
                            memory: ExpectedMemory = ExpectedMemory(), listedAt: Date? = nil) -> (rows: [Row], unmatchedFallback: Bool) {
        let hasTrip = hasDestination && !plan.services.isEmpty
        // A hub's board can list the same train once per child stop.
        var seen = Set<String>()
        let departures = all.filter { seen.insert($0.id).inserted }
        var matched: [(Departure, JourneyRoute?)] = departures.map { ($0, hasTrip ? plan.route(for: $0) : nil) }
        if hasTrip, plan.hasDirectionData, !matched.contains(where: { $0.1 != nil }) {
            matched = departures.map { ($0, plan.route(for: $0, lineOnly: true)) }
        }
        let anyMatch = matched.contains { $0.1 != nil }
        let unmatchedFallback = hasTrip && !anyMatch
        let visible = (hasTrip && anyMatch && !showAll) ? matched.filter { $0.1 != nil } : matched
        let walkable = walk.flatMap { $0.isWalkable ? $0 : nil }
        let rows: [Row] = visible.map { departure, route in
            let timing = departure.timing(now: now, lastExpected: memory.lastExpected(for: departure), listedAt: listedAt)
            var expected = DepartureFormatting.date(fromISO8601: departure.expectedAt)
            var reach = Row.Reach.unknown
            if case .delayed(let last) = timing {
                // Late with no estimate: it is still coming, at a time nobody knows, so the clock can't judge it
                // (not "too tight" by a timetable time that has gone) and it stays catchable (R22).
                expected = last ?? expected
            } else if let earliest, let expected, expected < earliest {
                reach = .beforeArrival
            } else if earliest == nil, let walkable, walkable.atStop, let expected {
                // At the stop the vehicle in front of you is the one to
                // board, even a minute after its time: TfL's "due" is a
                // prediction, and it may still be at the stop.
                let wait = expected.timeIntervalSince(now)
                // R33: the same 90 s as `DepartureTiming`, spelled once. A train past it is "too tight" here, and the
                // at-the-stop trim below drops a run of them to the last (a deliberate noise cut, pinned by
                // LegacyBoardSafetyTests), even where a fresh board still lists them.
                reach = wait < -DepartureTiming.leftGrace ? .tooTight : (wait <= 120 ? .boardNow : .wait)
            } else if earliest == nil, let walkable, let expected {
                let leaveBy = expected.addingTimeInterval(-Double(walkable.seconds) - 60)
                let slack = leaveBy.timeIntervalSince(now)
                reach = slack < 0 ? .tooTight : (slack < 60 ? .leaveNow : .leave(leaveBy))
            }
            // Its time has passed beyond the grace: gone, whatever the walk or the age of the board (R21). With no
            // walk time every row is `.unknown`, which counts as catchable, so a stale board offered trains
            // from 25 minutes ago.
            if timing.hasLeft {
                if case .beforeArrival = reach {} else { reach = .tooTight }
            }
            let cancelled = departure.statusIsCancelled
            return Row(departure: departure, route: route, expected: expected, reach: reach, isCancelled: cancelled, timing: timing)
        }
        guard !showAll else { return (rows, unmatchedFallback) }
        if earliest != nil {
            // A change station's board while you are still on your way there (unchanged): trains before you arrive
            // are noise; keep only the last one ahead of the first you can be on.
            guard let firstCatchable = rows.firstIndex(where: { $0.isCatchable }) else {
                // Nothing you can be on is listed yet (a change you have not reached): the last few are enough to
                // show the pattern.
                return (Array(rows.suffix(3)), unmatchedFallback)
            }
            guard firstCatchable > 1 else { return (rows, unmatchedFallback) }
            return (Array(rows[(firstCatchable - 1)...]), unmatchedFallback)
        }
        // Own station board (E13): a train the walk can't make is still on the board, so it is listed ("Too tight"),
        // muted and in time order; nothing is dropped for reachability. Only trains that have really gone (their
        // time passed, or at the stop more than 90 s ago) are trimmed to the last one, so a stale board or the
        // at-the-stop case never lists a long run of "Left". The hero (`best`) reads only the catchable rows, so it
        // is the same as before.
        let atStop = walkable?.atStop == true
        func isGone(_ row: Row) -> Bool {
            if row.timing.hasLeft { return true }
            // A cancelled train has no `left` timing, but a cancelled row whose time is long past is as gone as any.
            if row.isCancelled, let when = row.expected, when < now.addingTimeInterval(-DepartureTiming.leftGrace) { return true }
            if atStop, case .tooTight = row.reach, !row.isCancelled { return true }
            return false
        }
        guard let lastGone = rows.lastIndex(where: isGone) else { return (rows, unmatchedFallback) }
        let kept = rows.enumerated().filter { !isGone($0.element) || $0.offset == lastGone }.map(\.element)
        return (kept, unmatchedFallback)
    }

    /// R267 (Change 213): the Leave-by board's departures in time order. The legacy board sorted the `expectedAt`
    /// STRING, but a hub board mixes TfL rows in UTC ("...T08:40:00Z") with National Rail rows in London time
    /// ("...T09:05:00+01:00" = 08:05Z), so the train in 5 minutes was listed (and, with no destination, picked as the
    /// hero) after the DLR in 40. Sort by the parsed instant: the estimate, else the timetable (a "Delayed" train with
    /// no estimate, or a cancelled one, has `expectedAt` "" and keeps its timetabled place, as the broker and
    /// `DepartureTiming.resolve` place it; review 1 I1). Only a row with neither time readable goes last (never first,
    /// never dropped). Equal instants tie on destination, then platform, then input order (not the broker's order).
    public static func ordered(_ departures: [Departure]) -> [Departure] {
        func instant(_ iso: String) -> Date? { DepartureFormatting.date(fromISO8601: iso).flatMap { $0.isFiniteInstant ? $0 : nil } }
        let keyed = departures.enumerated().map { item in
            let at = instant(item.element.expectedAt) ?? instant(item.element.scheduledAt)
            return (index: item.offset, at: at, departure: item.element)
        }
        return keyed.sorted { a, b in
            switch (a.at, b.at) {
            case let (x?, y?) where x != y: return x < y
            case (.some, nil): return true
            case (nil, .some): return false
            default:
                return (a.departure.destination, a.departure.platform, a.index)
                    < (b.departure.destination, b.departure.platform, b.index)
            }
        }.map(\.departure)
    }

    /// The most rows the board shows, without the cap pushing a catchable train off the list: the leading rows you
    /// can't catch (a long walk at a busy station) don't count against `limit`, so the first `limit` rows from the
    /// first catchable on are always there (E13).
    public static func capped(_ rows: [Row], limit: Int) -> [Row] {
        let limit = max(limit, 0)
        guard let firstCatchable = rows.firstIndex(where: { $0.isCatchable }) else { return Array(rows.prefix(limit)) }
        return Array(rows.prefix(firstCatchable + limit))
    }

    /// The train to aim for: of those you can still catch, the one that
    /// gets you there first - not simply the next to leave.
    public static func best(in rows: [Row], requireRoute: Bool, hasDestination: Bool, plan: TripPlan) -> Row? {
        let candidates = rows.filter { $0.isCatchable && (!requireRoute || $0.route != nil) }
        guard let first = candidates.first else { return nil }
        guard hasDestination else { return first }
        var best = first
        var bestArrival = first.route.flatMap { plan.arrival(for: first.departure, route: $0)?.date }
        for row in candidates.dropFirst().prefix(12) {
            guard let route = row.route, let arrival = plan.arrival(for: row.departure, route: route)?.date else { continue }
            if bestArrival == nil || arrival < bestArrival!.addingTimeInterval(-60) {
                best = row
                bestArrival = arrival
            }
        }
        return best
    }

    /// The row the hero aims for (R88, Change 150). For a trip only a row tied to the plan's ride (`route`) can be the
    /// thing to leave for. The view used to drop that rule when `rows` found nothing matching the plan (it lists every
    /// departure then), so while the plan's first-ride bus had no prediction yet, any catchable bus on the board
    /// (the 486, which never reaches the change) became "LEAVE BY 05:29". Those rows stay listed as information; the
    /// hero falls to `fallback` (`.planned`: "NEXT ON YOUR PLAN"). A station board (no destination) is unchanged.
    public static func heroRow(in rows: [Row], hasDestination: Bool, plan: TripPlan) -> Row? {
        best(in: rows, requireRoute: hasDestination, hasDestination: hasDestination, plan: plan)
    }

    /// Whether the board should move to the planner's boarding stop: nothing on this board serves the trip and the plan
    /// boards elsewhere. Review 1 (B2): never when the leg starts at this very station (by place key), or when this board
    /// lists the leg's line. On the refresh that loads the plan no rail row matches yet (no calls, no termini), and
    /// following the leg's NaPTAN id (910GCHARLTN) left a legacy board with "No departures", stuck.
    public static func followsPlannerBoardingStop(departures: [Departure], plan: TripPlan, leg: JourneyLeg, station: Station) -> Bool {
        // Review 2 (N1): the two stay rules are for National Rail legs only. A bus stop named after a station ("Charlton
        // Station", place key "charlton") is another stop, and a stop listing the same bus route the other way (Nadine
        // Street L, a 486 to Bexleyheath) is not the planner's stop (M): those still follow, as before.
        if leg.mode?.lowercased() == "national-rail" {
            if let from = leg.from, !TripPlan.placeKey(from).isEmpty, TripPlan.placeKey(from) == TripPlan.placeKey(station.name) {
                return false
            }
            let line = TripPlan.lineKey(leg.lineName?.isEmpty == false ? leg.lineName! : leg.label)
            if !line.isEmpty, departures.contains(where: { TripPlan.lineKey($0.line) == line }) { return false }
        }
        return !departures.contains { plan.route(for: $0) != nil || plan.route(for: $0, lineOnly: true) != nil }
    }

    /// What the hero says when `best` finds nothing to aim for (R68, Change 141).
    public enum Fallback: Sendable {
        /// The trip's own departure is live on the board but can't be aimed for: the walk can't make it, or it is
        /// cancelled. Shown as it is, never as "nothing to catch".
        case onBoard(Row)
        /// The plan's first ride is not on the live board: the planner's line and its planned time (nil when every
        /// planned time has passed).
        case planned(line: String, at: Date?)
        /// Change 299 (M0-X-D5-1, review F1): as `planned`, but the board does list trains on the plan's line whose sign
        /// cannot be judged against the leg (`TripPlan.signUnjudged`): one of them may be the plan's train, so the hero
        /// says it cannot tell, never a silent "not on the board" and never a guessed train with Track.
        case unjudged(line: String, at: Date?)
        /// Nothing live and no plan to point at.
        case nothing
        /// The trip's planner failed on its newest try, so nothing ties the board to the trip (R26, Change 187): said
        /// as it is, never as "nothing to catch". `lastPlanAt` is when the last good plan came in, if one ever did.
        case cantPlan(lastPlanAt: Date?)
    }

    /// The words for a `.onBoard` hero (review of Change 141). The state leads the label and the spoken text; `big` is
    /// the time, drawn muted when `actionable` is false, so it never reads as the time to act on.
    public struct FallbackCopy: Equatable, Sendable {
        public let label: String
        public let big: String
        public let detail: String
        public let note: String
        public let actionable: Bool
        /// The direction as the rest of the app says it: the sign as signed, else the worked-out heading. The words
        /// come from CommuterCopy (`DirectionLabel.argument`), which Core cannot import, so the view renders them.
        public let direction: DirectionLabel?
        let spokenHead: String
        let spokenTail: String

        /// VoiceOver, state first; `direction` is the spoken direction label, placed after the destination.
        public func spoken(direction: String?) -> String {
            spokenHead + (direction.map { $0.isEmpty ? "" : ", \($0)" } ?? "") + spokenTail
        }
    }

    public static func fallbackCopy(_ row: Row, hasTrip: Bool, walkMinutes: Int?) -> FallbackCopy {
        let time = row.expected.map { DepartureFormatting.clockTime(from: $0) }
        let line = row.departure.line
        let state: String
        let note: String
        if row.isCancelled {
            (state, note) = ("Cancelled", "Cancelled on the live board")
        } else if row.timing.isDelayedWithoutEstimate {
            (state, note) = ("Delayed", "Late, no estimate yet")
        } else if case .tooTight = row.reach {
            (state, note) = ("Too tight", walkMinutes.map { "Too tight from here · \($0) min walk" } ?? "Too tight from here")
        } else {
            (state, note) = ("On the board", "On the live board")
        }
        let whose = hasTrip ? "your plan's \(line)"
            : (row.departure.mode.lowercased() == "bus" ? "next bus" : "next train")
        let place = StationSearchCleanup.displayName(row.departure.destination)
        let walk = (walkMinutes != nil && !row.isCancelled && !row.timing.isDelayedWithoutEstimate) ? ", \(walkMinutes!) min walk" : ""
        // The sign as signed; with no sign, the heading worked out from the plan's ride (boarding stop to where it
        // takes you). `DirectionLabel` itself shows only one of them (signage takes precedence).
        var heading: CompassPoint8?
        if let leg = row.route?.legs.first(where: { !$0.isWalking }) {
            let ends: (Coordinate, Coordinate)?
            if let a = leg.fromLat, let b = leg.fromLon, let c = leg.toLat, let d = leg.toLon, a != 0, c != 0 {
                ends = (Coordinate(latitude: a, longitude: b), Coordinate(latitude: c, longitude: d))
            } else if let first = leg.coordinates.first, let last = leg.coordinates.last, leg.coordinates.count > 1 {
                ends = (first, last)
            } else {
                ends = nil
            }
            if let ends, ends.0.latitude != ends.1.latitude || ends.0.longitude != ends.1.longitude {
                heading = CompassPoint8.from(bearing: Heading.bearing(ends.0, ends.1))
            }
        }
        let label = DirectionLabel(sign: row.departure.direction.isEmpty ? nil : row.departure.direction, heading: heading,
                                   basis: heading == nil ? .unknown : .endpoints)
        // No time to show (late with no estimate): the word, never a bare "--:--", and never in the act-on colour.
        return FallbackCopy(label: "\(state) · \(whose)".uppercased(), big: time ?? state.uppercased(),
                            detail: "\(line) to \(row.departure.destinationWithDirection)", note: note,
                            actionable: row.isCatchable && time != nil && !row.timing.isDelayedWithoutEstimate,
                            direction: label.isEmpty ? nil : label,
                            spokenHead: "\(state): \(whose), \(line) to \(place)",
                            spokenTail: ", \(time.map { "at \($0)" } ?? "no time")\(walk).")
    }

    /// Whether the "can't plan" hero may call the board live (R26, Change 187): only while the board's own data is
    /// live, the app's green dot (at most 10 s old, as `Freshness`), and its last refresh did not fail. Never over stale data.
    public static func boardIsLive(updated: Date?, refreshFailed: Bool, now: Date) -> Bool {
        guard !refreshFailed, let updated else { return false }
        let age = now.timeIntervalSince(updated)
        // The hero ticks every second, so a refresh that lands between ticks reads up to ~1 s in the future: still live
        // (as the pill, which counts any negative age as live). A stamp further ahead is not proof.
        return age >= -2 && age <= 10
    }

    /// Call when `best` is nil. The hero's last branch said "No live departures towards Charlton" whenever nothing was
    /// catchable, so a plan's 486 that the walk couldn't make (it was on the board, Too tight) read as no bus at all.
    /// For a trip only rows matched to the plan count (`route`, which matches the first ride's line and direction);
    /// an unmatched row is another service and is never offered, and with no plan (planner failed) nothing is.
    /// Rows that have gone are skipped.

    public static func fallback(rows: [Row], plan: TripPlan, hasDestination: Bool, now: Date,
                                planFailedAt: Date? = nil, planFetchedAt: Date? = nil) -> Fallback {
        // R26 (Change 187): the newest plan request failed (and no later one has answered). Where the answer would be
        // "nothing to catch", nothing ties the board to the trip only because the planner failed: say that instead.
        let planFailed = planFailedAt.map { failed in planFetchedAt.map { failed > $0 } ?? true } ?? false
        // The last answer is named only within the hour: after a night's sleep "17:45" would read as today's (review).
        let lastAnswer = planFetchedAt.flatMap { now.timeIntervalSince($0) <= 3600 ? $0 : nil }
        let nothing: Fallback = hasDestination && planFailed ? .cantPlan(lastPlanAt: lastAnswer) : .nothing
        if hasDestination, plan.services.isEmpty { return nothing }
        let hasTrip = hasDestination
        let goneBefore = now.addingTimeInterval(-DepartureTiming.leftGrace)
        if let row = rows.first(where: { row in
            // The strict plan match (line and direction): `rows` may tie a train to the plan by line only, which can
            // be the other direction, and that is never "your plan's" train (review).
            if hasTrip, row.route == nil || plan.route(for: row.departure) == nil { return false }
            if row.timing.hasLeft { return false }
            if row.timing.isDelayedWithoutEstimate { return true }
            guard let when = row.expected else { return false }
            return when >= goneBefore
        }) {
            return .onBoard(row)
        }
        guard hasTrip else { return .nothing }
        // The plan's next ride, by the planner's own time: the first route whose ride has not yet gone.
        func line(_ route: JourneyRoute) -> String? {
            guard let leg = route.legs.first(where: { !$0.isWalking }) else { return nil }
            let name = leg.lineName?.isEmpty == false ? leg.lineName! : leg.label
            return name.isEmpty ? nil : name
        }
        // Change 299 (review F1): nothing on the board is tied to the plan, but a train still to come on the plan's line
        // could not be judged by its sign: say so rather than imply the plan's train is not there.
        let unjudged = rows.allSatisfy { $0.route == nil }
            && rows.contains { !$0.timing.hasLeft && !$0.isCancelled && plan.signUnjudged($0.departure) }
        // Still to come, by the clock: "not on the live board yet" never comes with a time already past (review).
        if let next = plan.routes.first(where: { ($0.plannedBoarding.map { $0 >= now } ?? false) && line($0) != nil }),
           let name = line(next) {
            return unjudged ? .unjudged(line: name, at: next.plannedBoarding) : .planned(line: name, at: next.plannedBoarding)
        }
        // Every planned time has passed (a stale plan): name the line, never a past time as if it were to come.
        if let name = plan.routes.lazy.compactMap(line).first { return unjudged ? .unjudged(line: name, at: nil) : .planned(line: name, at: nil) }
        return nothing
    }
}

/// Change 202 (R285): whether a legacy-screen fix may place the rider for Leave-by (the walk, "At the stop", BOARD NOW).
/// The new trip has its own gate (RiderFixGate); this one is for the legacy LocationManager.
public enum LeaveByFix {
    /// Why the fix is not used.
    public enum Problem: Equatable, Sendable { case off, approximate, unavailable }
    /// Location permission as Leave-by needs it (the app maps `CLAuthorizationStatus`, whose cases differ by platform).
    public enum Permission: Equatable, Sendable {
        /// Denied or restricted.
        case off
        /// Not asked yet.
        case notAsked
        case allowed
    }

    /// Older than this (either way: a clock moved back stamps fixes in the future) gives no walk. The legacy manager
    /// takes one fix per screen poll (8 s) and stops, so a rider standing still keeps a fix this old at worst.
    public static let walkMaxAge: TimeInterval = 120
    /// "At the stop" / BOARD NOW needs a fix this fresh (plan decision 3).
    public static let atStopMaxAge: TimeInterval = 30
    /// Worse than this is no position. The legacy LocationManager asks iOS for 100 m fixes (a 65 m wifi fix at home
    /// must still give the walk), and at that limit the "At the stop" radius stays 150 m: a poor fix no longer widens
    /// it towards 300 m (R285). The new trip keeps RiderFixGate's 50 m for its own decisions.
    public static let maxAccuracy: Double = 100

    public static func problem(_ location: LocationFix?, permission: Permission, precise: Bool, now: Date) -> Problem? {
        switch permission {
        case .off: return .off
        case .notAsked: return .unavailable
        case .allowed: break
        }
        guard precise else { return .approximate }
        guard let location, location.coordinate.isUsablePlace else { return .unavailable }
        let accuracy = location.horizontalAccuracy
        guard accuracy.isFinite, accuracy > 0, accuracy <= maxAccuracy else { return .unavailable }
        guard location.timestamp.isFiniteInstant, now.isFiniteInstant else { return .unavailable }
        let age = now.timeIntervalSince(location.timestamp)
        guard age <= walkMaxAge, age >= -walkMaxAge else { return .unavailable }
        return nil
    }

    /// Whether a trusted fix is fresh enough to say "At the stop" (BOARD NOW). Older, the walk is still shown.
    public static func mayPlaceAtStop(_ location: LocationFix?, now: Date) -> Bool {
        guard let location, location.timestamp.isFiniteInstant, now.isFiniteInstant else { return false }
        let age = now.timeIntervalSince(location.timestamp)
        return age <= atStopMaxAge && age >= -atStopMaxAge
    }

    public static func trusted(_ location: LocationFix?, permission: Permission, precise: Bool, now: Date) -> LocationFix? {
        problem(location, permission: permission, precise: precise, now: now) == nil ? location : nil
    }

    /// The words after a row's time ("in 6 min · location off").
    public static func note(_ problem: Problem) -> String {
        switch problem {
        case .off: return "location off"
        case .approximate: return "location approximate"
        case .unavailable: return "location unavailable"
        }
    }
}
