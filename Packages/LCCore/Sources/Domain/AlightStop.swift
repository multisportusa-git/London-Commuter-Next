import Foundation

// Change 163 (R108, R124; JB's rides 15 Oct: 422 Charlton Park Road Q -> Wyndcliff Road 09:51, 54 Wyndcliff Road BS ->
// Charlton Park Road C 10:45). "I'm on this bus" never knew where the rider gets off: the tracker marked only the
// boarding stop, gave no warning before the stop, kept saying "On board" after JB stepped off, and on the 54 ticked his
// stop as passed ("Next stop · Cemetery Lane") while he stood at it. The rules below say where the rider gets off when
// the app already knows it (a trip leg, the one-off trip, the commute, the planned journey), and when they are there.

/// Where a known destination for this leg comes from, in the order it is trusted.
public enum AlightSource: Int, Sendable, Comparable, CaseIterable {
    /// An explicit trip leg (the plan itself names the alighting stop).
    case tripLeg
    /// The Commute tab's "This trip only" route (Change 158's one-off).
    case oneOffTrip
    /// The saved commute's leg (morning / evening route).
    case commuteLeg
    /// The planned journey the board row belongs to (the Journey Planner's leg, or the trip's own destination).
    case plannedJourney

    public static func < (a: AlightSource, b: AlightSource) -> Bool { a.rawValue < b.rawValue }
}

/// One leg the app knows of that may be this ride: boards at `from` (nil: not known), rides `line` (nil or blank: any
/// line), gets off at `to`.
public struct AlightCandidate: Sendable, Equatable {
    public var source: AlightSource
    public var line: String?
    public var from: Station?
    public var to: Station

    public init(source: AlightSource, line: String?, from: Station?, to: Station) {
        self.source = source
        self.line = line
        self.from = from
        self.to = to
    }
}

extension AlightCandidate {
    /// Each ride of a planned journey: its line, where it boards, where it gets off (the broker's stop ids when sent).
    public static func legs(of journey: JourneyRoute, source: AlightSource = .plannedJourney) -> [AlightCandidate] {
        journey.legs.filter { !$0.isWalking }.compactMap { leg in
            guard let to = leg.to, !TripPlan.placeKey(to).isEmpty else { return nil }
            let line = leg.lineName?.isEmpty == false ? leg.lineName : leg.label
            let from = leg.from.map { Station(id: leg.fromId ?? "", name: $0, lat: leg.fromLat, lon: leg.fromLon) }
            return AlightCandidate(source: source, line: line, from: from,
                                   to: Station(id: leg.toId ?? "", name: to, lat: leg.toLat, lon: leg.toLon))
        }
    }
}

/// Picks the alighting stop from what the app knows, never by a wild guess: the first source (in `AlightSource` order)
/// whose leg is this ride and whose stop the run calls at after boarding. Two different stops at the same trust: nil.
public enum AlightResolver {
    /// A leg boards here when its stop is the same stop, has the same name, or is within this (the other side of the road).
    public static let sameStopMetres: Double = 400
    /// Two stops of one name on a run: the one within this of the leg's own place, else none.
    public static let nameTieMetres: Double = 300

    /// Whether a leg that boards at `from` is boarding here: nil when the leg doesn't say where it boards.
    static func boards(_ from: Station?, at boarding: Station) -> Bool? {
        guard let from else { return nil }
        if !from.id.isEmpty, from.id == boarding.id { return true }
        let a = TripPlan.placeKey(from.name), b = TripPlan.placeKey(boarding.name)
        if !a.isEmpty, a == b { return true }
        if let p = from.coordinate, let q = boarding.coordinate, p.isUsablePlace, q.isUsablePlace,
           metres(p, q) <= sameStopMetres { return true }
        return false
    }

    /// 0 the ride's own line, 1 a leg that names no line, 2 another line (only for a leg that boards here). nil: not this ride.
    static func tier(_ c: AlightCandidate, line: String, boarding: Station) -> Int? {
        let boardsHere = boards(c.from, at: boarding)
        if boardsHere == false { return nil }
        let wanted = c.line.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
        if wanted.isEmpty { return 1 }
        if TripPlan.lineKey(wanted) == TripPlan.lineKey(line) { return 0 }
        // Another line: still the rider's destination when the leg boards here (a one-off typed as the 380, ridden on
        // the 422 that calls there too), never when the leg doesn't say where it boards.
        return boardsHere == true ? 2 : nil
    }

    /// The run's stop for `place` among `indices`: by id, else by name (one, or the nearest to `place` within
    /// `nameTieMetres`). nil when it isn't there, or it can't be told apart.
    public static func match(_ place: Station, in stops: [LineStation], among indices: [Int]) -> Int? {
        let valid = indices.filter { stops.indices.contains($0) }
        if !place.id.isEmpty, let i = valid.first(where: { stops[$0].id == place.id }) { return i }
        let key = TripPlan.placeKey(place.name)
        guard !key.isEmpty else { return nil }
        let named = valid.filter { TripPlan.placeKey(stops[$0].name) == key }
        if named.count == 1 { return named[0] }
        guard named.count > 1, let p = place.coordinate, p.isUsablePlace else { return nil }
        let near = named.compactMap { i in stops[i].coordinate.flatMap { $0.isUsablePlace ? (i, metres(p, $0)) : nil } }
            .filter { $0.1 <= nameTieMetres }
        guard let best = near.min(by: { $0.1 < $1.1 }) else { return nil }
        // Two of them about as close: can't tell which.
        if near.contains(where: { $0.0 != best.0 && $0.1 - best.1 < 50 }) { return nil }
        return best.0
    }

    /// The index in `stops` (the run's stops in the order it calls, boarding at `boardIndex`) where the rider gets off;
    /// nil when nothing known applies, or two applicable legs disagree. `through`: the run's last stop when it ends
    /// before the end of the line (a short-working, `endIndex(towards:)`): a stop beyond it is never reached.
    public static func resolveIndex(_ candidates: [AlightCandidate], line: String, boarding: Station,
                                    stops: [LineStation], boardIndex: Int, through end: Int? = nil) -> Int? {
        let last = min(end ?? stops.count - 1, stops.count - 1)
        guard stops.indices.contains(boardIndex), boardIndex < last else { return nil }
        let after = Array((boardIndex + 1)...last)
        for group in groups(candidates, line: line, boarding: boarding) {
            let found = Set(group.compactMap { match($0.to, in: stops, among: after) })
            if found.count == 1 { return found.first }
            if found.count > 1 { return nil }
        }
        return nil
    }

    /// R49 (review, Change 163): the run's front display (`destination`) as one of its stops after boarding: a
    /// short-working (the 422 to Victoria Way) ends there, not at the end of the line. nil when the display names no stop
    /// after boarding (then the line's end is the run's).
    public static func endIndex(towards destination: String, in stops: [LineStation], after boardIndex: Int) -> Int? {
        let key = TripPlan.placeKey(destination)
        guard !key.isEmpty, boardIndex >= 0, boardIndex + 1 < stops.count else { return nil }
        return ((boardIndex + 1)..<stops.count).first { TripPlan.placeKey(stops[$0].name) == key }
    }

    /// Before the run's stops are known (a trip started from a board row): the first applicable leg on this very line
    /// whose stop has an id, when every one of them agrees. The trip checks it against the run's stops once the line
    /// is fetched (`TripEngine`), and drops it if the run doesn't call there.
    public static func resolveUnchecked(_ candidates: [AlightCandidate], line: String, boarding: Station) -> Station? {
        let onLine = candidates.filter { tier($0, line: line, boarding: boarding) == 0 && !$0.to.id.isEmpty }
        guard let first = onLine.map(\.source).min() else { return nil }
        let picked = onLine.filter { $0.source == first }
        guard let stop = picked.first?.to,
              picked.allSatisfy({ $0.to.id == stop.id || TripPlan.placeKey($0.to.name) == TripPlan.placeKey(stop.name) })
        else { return nil }
        return stop
    }

    /// Candidates that apply, grouped by trust: source, then line tier.
    static func groups(_ candidates: [AlightCandidate], line: String, boarding: Station) -> [[AlightCandidate]] {
        var byKey: [Int: [AlightCandidate]] = [:]
        for c in candidates {
            guard let t = tier(c, line: line, boarding: boarding) else { continue }
            byKey[c.source.rawValue * 10 + t, default: []].append(c)
        }
        return byKey.keys.sorted().compactMap { byKey[$0] }
    }

    /// Equirectangular metres: plenty at a few hundred metres.
    static func metres(_ a: Coordinate, _ b: Coordinate) -> Double {
        let dy = (b.latitude - a.latitude) * 111_320
        let dx = (b.longitude - a.longitude) * 111_320 * cos(a.latitude * .pi / 180)
        return (dx * dx + dy * dy).squareRoot()
    }
}

// MARK: - The legacy tracker (LineTimelineView): the stop, the warning, the end

/// What the bus tracker says about the rider's stop. Pure: the screen draws it; the evidence rules live here.
public struct AlightWatch: Equatable, Sendable {
    public enum Status: Equatable, Sendable {
        case none
        /// The alighting stop is the next stop: "Get off next stop · X".
        case approaching
        /// At the alighting stop: "You get off here".
        case atStop
        /// Evidence that the rider got off there: "You got off at X", with "End trip".
        case gotOff
    }

    /// Off-road evidence counts only from just before the stop to a short walk past it.
    public static let windowBefore: Double = 60
    public static let windowAfter: Double = 300
    /// TfL has the vehicle this far beyond the stop...
    public static let vehicleGoneMetres: Double = 150
    /// ...while the rider is still within this of it (along the road).
    public static let stayedMetres: Double = 80
    /// Evidence must hold this long, by the phone's uptime (a wall-clock change can't confirm it)...
    public static let confirmSeconds: TimeInterval = 20
    /// ...over at least this many fixes: one stray fix, or two either side of a gap, is not getting off.
    public static let confirmFixes = 3
    /// A fix older or vaguer than these is no evidence.
    public static let maxFixAge: TimeInterval = 30
    public static let maxFixAccuracy: Double = 50

    /// Review (Change 163): off the bus's drawn road only beyond the distance at which the tracker itself still places the
    /// bus at the rider (`VehicleMapPosition.offRouteLimit`, max(60, 3× accuracy) on a bus): a road drawn a little off the real one
    /// is not the rider off the bus. Bus only: a rail line is drawn through its stations, 100-300 m off the real track, so
    /// off the drawing says nothing there (a rail rider's "got off" comes from TfL's "left behind" rule alone).
    public static func offPathMetres(accuracy: Double) -> Double { VehicleMapPosition.offRouteLimit(isBus: true, accuracy: accuracy) }

    public private(set) var gotOff = false
    /// The rider said "I'm still on": the watch claims nothing more on this ride (they end the trip themselves).
    public private(set) var riderSaidStillOn = false
    private var evidence = Evidence()

    /// Evidence held without a break: since when (uptime) and over how many fixes.
    struct Evidence: Equatable, Sendable {
        var since: TimeInterval?
        var fixes = 0

        mutating func note(_ holds: Bool, at uptime: TimeInterval) {
            guard holds, uptime.isFinite else { self = Evidence(); return }
            since = since ?? uptime
            fixes += 1
        }

        func confirmed(at uptime: TimeInterval) -> Bool {
            guard let since else { return false }
            let held = uptime - since
            return held.isFinite && held >= AlightWatch.confirmSeconds && fixes >= AlightWatch.confirmFixes
        }
    }

    public init() {}

    /// Approaching / at the stop from the drawn track; only while the rider is on board and the stop is known.
    public static func status(_ track: RouteTrack, onBoard: Bool) -> Status {
        guard onBoard, let a = track.alightIndex else { return .none }
        switch track.state(a) {
        case .next: return .approaching
        case .here: return .atStop
        case .passed, .ahead: return .none
        }
    }

    public func status(_ track: RouteTrack, onBoard: Bool) -> Status {
        gotOff ? .gotOff : Self.status(track, onBoard: onBoard)
    }

    /// One fix. `shown`: the drawn track (the rider's GPS places the vehicle on board); `tfl`: TfL's figures alone;
    /// `isBus`: the mode (the off-road rule is for a bus only); `uptime`: the phone's uptime, for how long evidence held.
    /// Got off only on evidence from a rider at walking pace (a measured speed, never an unknown one), held
    /// `confirmSeconds` over `confirmFixes` fixes: on a bus the GPS leaves the road by the stop, or TfL's vehicle has
    /// gone on well past the stop while the rider stays at it. Sticky until the rider says "I'm still on" (`stillOn`).
    public mutating func update(shown: RouteTrack, tfl: RouteTrack?, rider: RiderFix?, onBoard: Bool, isBus: Bool, now: Date,
                                uptime: TimeInterval) {
        guard !gotOff, !riderSaidStillOn else { return }
        guard onBoard, let a = shown.alightIndex, shown.chainage.indices.contains(a), let rider,
              rider.coordinate.isUsablePlace, rider.accuracy > 0, rider.accuracy <= Self.maxFixAccuracy,
              rider.timestamp.isFiniteInstant, abs(now.timeIntervalSince(rider.timestamp)) < Self.maxFixAge,
              rider.speedKnown, rider.speed < RouteTrack.alightWalkSpeed,
              let p = shown.path.project(rider.coordinate), p.chainage.isFinite, p.offset.isFinite else {
            evidence = Evidence()
            return
        }
        let stop = shown.chainage[a]
        let inWindow = p.chainage >= stop - Self.windowBefore && p.chainage <= stop + Self.windowAfter
        let offPath = isBus && inWindow && p.offset > Self.offPathMetres(accuracy: rider.accuracy)
        var leftBehind = false
        if let tfl, tfl.isLive, let ta = tfl.alightIndex, tfl.chainage.indices.contains(ta), let v = tfl.vehicleChainage {
            leftBehind = v > tfl.chainage[ta] + Self.vehicleGoneMetres && abs(p.chainage - stop) <= Self.stayedMetres
        }
        evidence.note(offPath || leftBehind, at: uptime)
        if evidence.confirmed(at: uptime) { gotOff = true }
    }

    /// "I'm still on": the claim was wrong. It is undone, and nothing more is claimed on this ride.
    public mutating func stillOn() {
        gotOff = false
        riderSaidStillOn = true
        evidence = Evidence()
    }

    /// The line under a stop's name in the tracker's list.
    public enum StopNote: Equatable, Sendable {
        case vehicleHere, vehicleHereGetOff, nextOnItsWay, nextGetOff, yourStop, getOffHere
    }

    /// Boarding stop "Your stop", alighting stop "You get off here"; at or next to the alighting stop on board, the
    /// get-off words instead of "on its way".
    public static func note(_ state: RouteTrack.StopState, isBoarding: Bool, isAlight: Bool, onBoard: Bool) -> StopNote? {
        switch state {
        case .here: return isAlight && onBoard ? .vehicleHereGetOff : .vehicleHere
        case .next: return isAlight && onBoard ? .nextGetOff : .nextOnItsWay
        case .passed, .ahead:
            if isAlight { return state == .passed ? nil : .getOffHere }
            return isBoarding ? .yourStop : nil
        }
    }
}
