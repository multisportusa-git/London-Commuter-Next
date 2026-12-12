import Foundation

// The on-board journey's train (Change 57, JB's Southeastern ride Charlton
// to London St Pancras, 2026-10-11).
//
// The Commute trip screen (JourneyView) never got Change 50's tracking. It
// placed the train by the clock alone, between the times at the calls on
// either side, recomputed every 5 seconds: the train moved in 5-second
// leaps, froze when a call's time passed before Darwin recorded it, then
// jumped; at a station it was drawn on the station's own coordinate, off
// the line it had been gliding along, so it snapped sideways onto the stop.
// The line itself was the planner's straight chords between stations.
//
// Now each transit leg has one line (`RouteGeometry.build(line:stops:)`:
// rounded rail curves, or a TfL line's own track) and every call sits on it
// at a chainage. The rules here turn the call times (Darwin's for National
// Rail, TfL's per-stop predictions otherwise, else the planner's) into a
// `MotionTarget`, and `MotionDriver` moves the drawn train toward it every
// display frame, exactly as the route tracker does. The list, headline and
// stop states are then worked out from where the train is drawn, so they
// agree with the marker.

/// Where the train is on the journey, from the call times and (when the
/// screen keeps one) the smoothly moving drawn position.
public struct TrainProgress: Sendable {
    public struct Call: Sendable {
        public let name: String
        public let time: Date
        /// false for calls whose time is interpolated.
        public let exact: Bool
        /// When the train actually called here (live data), if it has.
        public var actual: Date?
        /// When it leaves (Darwin's actual, expected or timetabled
        /// departure), when known; else it stands for a dwell after `time`.
        public var departure: Date?
        /// Live data says it has left (Darwin's actual departure, or a stop
        /// TfL no longer predicts).
        public var left: Bool
        public var coordinate: Coordinate?
        /// Metres along the leg's line.
        public var chainage: Double

        public init(name: String, time: Date, exact: Bool, actual: Date? = nil, departure: Date? = nil, left: Bool = false,
                    coordinate: Coordinate? = nil, chainage: Double = 0) {
            self.name = name
            self.time = time
            self.exact = exact
            self.actual = actual
            self.departure = departure
            self.left = left
            self.coordinate = coordinate
            self.chainage = chainage
        }
    }

    public struct Leg: Sendable {
        public let legIndex: Int
        public let calls: [Call]
        /// The times come from live data for this train (Darwin, or TfL's
        /// predictions): a call without an actual time has not been called
        /// at yet, so the train is held there until its time goes stale.
        public let isLive: Bool
        /// What the rider is on ("train", "bus", "tram"...; `VehicleWord`), for the headline (R392).
        public let vehicle: String

        public init(legIndex: Int, calls: [Call], isLive: Bool = false, vehicle: String = "train") {
            self.legIndex = legIndex
            self.calls = calls
            self.isLive = isLive
            self.vehicle = vehicle
        }
    }

    public struct Position: Sendable, Equatable {
        public let legIndex: Int
        /// Metres along the leg's line.
        public let chainage: Double
        /// The stretch between the two calls either side of the train
        /// (both the same call when it is at one).
        public let segmentStart: Double
        public let segmentEnd: Double
    }

    public enum CallState: Sendable { case passed, here, next, ahead }

    /// Seconds a train stands at an intermediate call.
    public static let dwell: TimeInterval = 25
    /// The train shows at your platform this long before it leaves...
    public static let boardingLead: TimeInterval = 90
    /// ...and at the final stop this long after it gets in.
    public static let arrivalLinger: TimeInterval = 120
    /// A call still without an actual time this long after its time is
    /// Darwin (or TfL) lagging, not the train held: it carries on to the
    /// following call and no further (the route tracker's rule, Change 50,
    /// with more room: Darwin's records land 20-80 s after the event).
    public static let staleGrace: TimeInterval = 45
    /// Within this of a call's chainage counts as at it.
    public static let atStopMetres = 3.0
    /// Trains: 40 m/s (144 km/h) is plenty for London's suburban lines.
    public static let maxSpeed = 40.0

    public let legs: [Leg]
    public let now: Date
    public let liveLocation: String?
    /// Where the train is drawn on the active leg (MotionDriver); nil
    /// means the evidence itself.
    public let drawn: Double?

    public init(legs: [Leg], now: Date, liveLocation: String?, drawn: Double? = nil) {
        self.legs = legs
        self.now = now
        self.liveLocation = liveLocation
        self.drawn = drawn
    }

    private func isFirst(_ leg: Leg) -> Bool { leg.legIndex == legs.first?.legIndex }
    private func isFinal(_ leg: Leg) -> Bool { leg.legIndex == legs.last?.legIndex }

    private func window(_ leg: Leg) -> (Date, Date)? {
        guard let first = leg.calls.first, let last = leg.calls.last else { return nil }
        return (first.time.addingTimeInterval(isFirst(leg) ? -Self.boardingLead : 0),
                last.time.addingTimeInterval(isFinal(leg) ? Self.arrivalLinger : Self.dwell))
    }

    /// The leg the train is on now.
    public var activeLeg: Leg? {
        legs.first { leg in leg.calls.count > 1 && (window(leg).map { now >= $0.0 && now <= $0.1 } ?? false) }
    }

    // MARK: Evidence

    /// Where the times put the train on the active leg, for `MotionDriver`.
    public var target: MotionTarget? {
        guard let leg = activeLeg else { return nil }
        return Self.target(leg, now: now)
    }

    /// The rules, for one leg:
    /// 1. From the clock: standing at a call from its time until it leaves
    ///    (the departure time when known, else after a dwell), then moving
    ///    along the line at the pace that gets it to the next call on time.
    /// 2. A call it has reached (an actual time) or left: never drawn behind it.
    /// 3. Live data: the train is not drawn past the next call it has not
    ///    been recorded reaching - unless that call's time is more than
    ///    `staleGrace` old, when the record is lagging and it may run on to
    ///    the following call (further only past calls that are stale too). (Waiting for Darwin's departure
    ///    record instead held the train on a platform 20-80 s too long in the
    ///    replay; it leaves on the expected departure.)
    static func target(_ leg: Leg, now: Date) -> MotionTarget? {
        let calls = leg.calls
        guard calls.count > 1, now.isFiniteInstant else { return nil }
        let n = calls.count - 1
        let s = calls.map(\.chainage)
        // A call that can't be placed on the line (NaN, infinity) makes every position along it meaningless
        // (R16): no evidence rather than a NaN that sticks the drawn train.
        guard s.allSatisfy(\.isFinite), calls.allSatisfy({ $0.time.isFiniteInstant }) else { return nil }

        // Rule 1.
        var chainage = s[0], speed = 0.0
        for i in 0..<n {
            let arrive = calls[i + 1].time
            let leave = leaveTime(calls, i)
            if now < leave { chainage = s[i]; speed = 0; break }
            if now < arrive {
                let span = arrive.timeIntervalSince(leave)
                let f = span > 0 ? now.timeIntervalSince(leave) / span : 1
                chainage = s[i] + (s[i + 1] - s[i]) * f
                speed = span > 0 ? (s[i + 1] - s[i]) / span : 0
                break
            }
            chainage = s[i + 1]; speed = 0
        }

        // Rule 2.
        if let reached = calls.lastIndex(where: { $0.actual != nil || $0.left }), chainage < s[reached] {
            chainage = s[reached]
            speed = 0
        }

        // Rule 3.
        var upper = s[n]
        if leg.isLive {
            // The first call after the last one on record whose time is
            // not yet stale: a run of stale ones means Darwin isn't
            // reporting this train at all, and the clock carries it on.
            var j = (calls.lastIndex { $0.actual != nil || $0.left } ?? -1) + 1
            // Leaving the first call is due by the clock: it may set off
            // before the record of it lands (review, Change 57).
            if j == 0, now >= leaveTime(calls, 0) { j = 1 }
            while j < n, now.timeIntervalSince(calls[j].time) > Self.staleGrace { j += 1 }
            if j <= n { upper = s[j] }
        }
        if chainage >= upper { chainage = upper; speed = 0 }
        return MotionTarget(chainage: chainage, speed: speed, upper: upper)
    }

    /// When the train leaves call `i`: its departure time when known, else
    /// its time plus a dwell (less when the next call is close in time; none
    /// at the first call, whose time is when it leaves).
    static func leaveTime(_ calls: [Call], _ i: Int) -> Date {
        let call = calls[i]
        if let departure = call.departure { return max(departure, call.time) }
        guard i > 0, i + 1 < calls.count else { return call.time }
        let gap = calls[i + 1].time.timeIntervalSince(call.time)
        return call.time.addingTimeInterval(min(Self.dwell, max(0, gap * 0.3)))
    }

    // MARK: Where it is drawn

    private struct Place {
        let leg: Leg
        let chainage: Double
        /// The last call at or behind the train.
        let reached: Int
        let dwelling: Bool
    }

    private var place: Place? {
        guard let leg = activeLeg, let evidence = Self.target(leg, now: now) else { return nil }
        let s = leg.calls.map(\.chainage)
        let d = min(max(drawn?.finiteOrNil ?? evidence.chainage, s.first ?? 0), s.last ?? 0)
        let reached = s.lastIndex { $0 <= d + Self.atStopMetres } ?? 0
        let dwelling = abs(d - s[reached]) <= Self.atStopMetres
        return Place(leg: leg, chainage: d, reached: reached, dwelling: dwelling)
    }

    public var position: Position? {
        guard let p = place else { return nil }
        let s = p.leg.calls.map(\.chainage)
        let end = p.dwelling ? s[p.reached] : s[min(p.reached + 1, s.count - 1)]
        return Position(legIndex: p.leg.legIndex, chainage: p.chainage, segmentStart: s[p.reached], segmentEnd: end)
    }

    /// The call the train is at or last left.
    public var vehicle: (legIndex: Int, index: Int)? {
        place.map { ($0.leg.legIndex, $0.reached) }
    }

    /// Moving, on the last stretch, calling at a stop on the way, or at the
    /// stop it departs from / arrives at.
    public var phase: VehiclePhase? {
        guard let p = place else { return nil }
        let last = p.leg.calls.count - 1
        guard p.dwelling else {
            // Next stop is the last one: time to get ready to leave.
            return isFinal(p.leg) && p.reached + 1 == last ? .finalApproach : .moving
        }
        // The end of the journey first: there it has arrived (red), never
        // "departing" (blue) (Change 50, JB 18:36).
        if isFinal(p.leg) && p.reached == last { return .arrived }
        if isFirst(p.leg) && p.reached == 0 { return .departing }
        return .stopped
    }

    public func state(legIndex: Int, call index: Int) -> CallState {
        guard let leg = legs.first(where: { $0.legIndex == legIndex }) else { return .ahead }
        guard let p = place else {
            return (leg.calls.last.map { now > $0.time } ?? false) ? .passed : .ahead
        }
        if p.leg.legIndex != legIndex { return legIndex < p.leg.legIndex ? .passed : .ahead }
        if p.dwelling {
            return index < p.reached ? .passed : (index == p.reached ? .here : .ahead)
        }
        return index <= p.reached ? .passed : (index == p.reached + 1 ? .next : .ahead)
    }

    public var headline: String {
        guard let firstLeg = legs.first, let board = firstLeg.calls.first, let end = legs.last?.calls.last else {
            return "Your \(legs.first?.vehicle ?? "service")"
        }
        if let p = place {
            let calls = p.leg.calls
            let v = p.leg.vehicle
            if now < board.time && isFirst(p.leg) && p.reached == 0 && p.dwelling { return "Your \(v) · at \(board.name)" }
            if p.dwelling {
                return isFinal(p.leg) && p.reached == calls.count - 1 ? "Arrived at \(end.name)" : "Your \(v) · at \(calls[p.reached].name)"
            }
            return "Your \(v) · \(calls[p.reached].name) → \(calls[min(p.reached + 1, calls.count - 1)].name)"
        }
        let v = firstLeg.vehicle
        if now < board.time {
            if let liveLocation, !liveLocation.isEmpty { return "Your \(v) · \(liveLocation.prefix(1).lowercased() + liveLocation.dropFirst())" }
            let mins = Int(safe: board.time.timeIntervalSince(now) / 60)
            return mins < 1 ? "Your \(v) · due at \(board.name)" : "Your \(v) · \(mins) min from \(board.name)"
        }
        if now > end.time { return "Arrived at \(end.name)" }
        // Between legs: the vehicles' common word when they share one ("Changing trains"), else the neutral one.
        let words = Set(legs.map(\.vehicle))
        return words.count == 1 ? "Changing \(VehicleWord.plural(firstLeg.vehicle))" : "Changing vehicles"
    }
}

// MARK: - Journey leg geometry

extension RouteGeometry {
    /// One journey leg's line (Change 57) and where each call sits on it.
    ///
    /// `line` is the best shape there is for the leg: a TfL line's own track
    /// when the app has it, else the Journey Planner's path. When that path
    /// is no more than the calls joined by straight chords (National Rail:
    /// the broker has station coordinates only, from TfL and the NaPTAN rail
    /// table, and no track shape), each corner at a station is rounded into a
    /// rail-like curve, so the train runs along a curve, not a polygon. Calls
    /// are then snapped onto the line, so a train at a call is on its dot.
    public static func build(line: [Coordinate], stops: [Coordinate?], trackShape: Bool = false) -> RouteGeometry {
        let known = stops.compactMap { $0 }
        let raw = RouteSmoothing.dedupe(line.count > 1 ? line : known)
        // A path barely denser than its calls is a chain of chords.
        let chords = !trackShape && raw.count <= max(known.count, 2) + 2
        let coords: [Coordinate]
        if raw.count > 2 {
            coords = RouteSmoothing.rounded(raw, spacing: chords ? 8 : 3, maxCut: chords ? Self.railCornerCut : 20)
        } else {
            coords = raw
        }
        let path = RoutePath(coords)
        let chainage = snap(stops, to: path)
        let snapped = chainage.map { $0.flatMap { path.point(at: $0) } }
        return RouteGeometry(path: path, chainage: chainage, snapped: snapped,
                             source: trackShape ? .tflLine : (chords ? .railCurves : .smoothed))
    }

    /// Longest straight run, each side of a station, a chord corner is
    /// rounded over: rail curves are wide (a 30-degree bend then passes
    /// about 30 m inside the station's own point).
    public static let railCornerCut = 250.0

    /// The part of a TfL line's track between two stations, for a journey
    /// leg on that line (Change 57). Nil unless both stations are close to
    /// the track and the piece is a plausible length against the calls.
    public static func trackPiece(_ track: [Coordinate], from a: Coordinate, to b: Coordinate,
                                  calls: [Coordinate]) -> [Coordinate]? {
        var path = RoutePath(RouteSmoothing.dedupe(track))
        guard path.isUsable, var pa = path.project(a), var pb = path.project(b) else { return nil }
        if pb.chainage < pa.chainage {
            path = RoutePath(path.coordinates.reversed())
            guard let ra = path.project(a), let rb = path.project(b) else { return nil }
            pa = ra; pb = rb
        }
        guard pa.offset <= 200, pb.offset <= 200, pb.chainage > pa.chainage else { return nil }
        let piece = path.slice(from: pa.chainage, to: pb.chainage)
        let length = RoutePath(piece).length
        let chordLength = RoutePath(calls).length
        guard piece.count > 1, chordLength <= 0 || (length >= chordLength * 0.9 && length <= chordLength * 2.5) else { return nil }
        return piece
    }
}

extension RailCall {
    /// When it leaves: actual, then expected, then timetabled departure.
    public var bestDeparture: Date? {
        [actualDeparture, expectedDeparture, scheduledDeparture]
            .compactMap { $0 }.lazy.compactMap(DepartureFormatting.date(fromISO8601:)).first
    }

    /// When it gets in: actual, then expected, then timetabled arrival
    /// (the departure, at the first call, which has no arrival).
    public var bestArrival: Date? {
        [actualArrival, expectedArrival, scheduledArrival]
            .compactMap { $0 }.lazy.compactMap(DepartureFormatting.date(fromISO8601:)).first ?? bestDeparture
    }
}

extension TrainProgress {
    /// The least distance between two calls' chainages.
    public static let minCallGap = 2 * atStopMetres + 1

    /// Each call's chainage on `geometry` (gaps spaced between neighbours,
    /// never going backwards), for building `Call`s.
    public static func callChainage(_ geometry: RouteGeometry) -> [Double] {
        let values = geometry.chainage
        guard values.contains(where: { $0 != nil }) else {
            let n = max(values.count - 1, 1)
            return values.indices.map { geometry.path.length * Double($0) / Double(n) }
        }
        let known = values.enumerated().compactMap { i, v in v.map { (i, $0) } }
        var out: [Double] = []
        for i in values.indices {
            var v: Double
            if let value = values[i] {
                v = value
            } else {
                let before = known.last { $0.0 < i }, after = known.first { $0.0 > i }
                switch (before, after) {
                case let (b?, a?): v = b.1 + (a.1 - b.1) * Double(i - b.0) / Double(a.0 - b.0)
                case let (b?, nil): v = b.1
                case let (nil, a?): v = a.1
                default: v = 0
                }
            }
            out.append(max(v, out.last ?? 0))
        }
        // The ends of the leg are the ends of its line.
        if let first = out.first, first > 0, values.first.flatMap({ $0 }) == nil { out[0] = 0 }
        // Strictly increasing, clear of each other's "at the stop" range: two
        // calls on one chainage made the earlier one "passed" at once and, at
        // the end, "arrived" a stop early (review, Change 57).
        for i in out.indices.dropFirst() where out[i] < out[i - 1] + minCallGap { out[i] = out[i - 1] + minCallGap }
        return out
    }
}
