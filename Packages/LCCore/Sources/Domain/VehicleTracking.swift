import Foundation

// Vehicle tracking along the real route (Change 17, field test 2026-10-10).
//
// The field test showed the Route tracker drawing straight lines between
// stops and placing the bus by the clock alone, about one stop behind the
// rider. Everything here works in metres along the route ("chainage"):
// the road shape comes from the broker (TfL's line strings), every stop has
// a chainage on it, and the vehicle's position is a chainage that is then
// drawn on the road. Rider GPS, when the rider is on board, sets it.

// MARK: - Route path

/// Metres between two places on the WGS-84 ellipsoid, as a pure function (Change 260). `LocationFix.distance` is not
/// repeatable while other threads call it (K14: up to 1 mm, enough to keep or drop a vertex at the 0.5 m `dedupe` edge and so
/// give two builds of one route two different lines), and a route's geometry must come out the same every time it is built.
/// Vincenty's inverse formula; agrees with `LocationFix.distance` to ~5e-5 of the distance. Where it does not converge
/// (near-antipodal points, never a route) the haversine on the mean sphere stands in.
enum Geodesic {
    static func metres(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        // The pair in a fixed order, so a to b and b to a are the same number to the last bit.
        if (lat2, lon2) < (lat1, lon1) { return metres(lat2, lon2, lat1, lon1) }
        let a = 6_378_137.0, f = 1 / 298.257223563, b = (1 - f) * a
        let rad = Double.pi / 180
        let u1 = atan((1 - f) * tan(lat1 * rad)), u2 = atan((1 - f) * tan(lat2 * rad))
        let l = (lon2 - lon1) * rad
        let sinU1 = sin(u1), cosU1 = cos(u1), sinU2 = sin(u2), cosU2 = cos(u2)
        var lambda = l
        var sinSigma = 0.0, cosSigma = 0.0, sigma = 0.0, cosSqAlpha = 0.0, cos2SigmaM = 0.0
        var converged = false
        for _ in 0..<60 {
            let sinL = sin(lambda), cosL = cos(lambda)
            let x = cosU2 * sinL, y = cosU1 * sinU2 - sinU1 * cosU2 * cosL
            sinSigma = (x * x + y * y).squareRoot()
            if sinSigma == 0 { return 0 }
            cosSigma = sinU1 * sinU2 + cosU1 * cosU2 * cosL
            sigma = atan2(sinSigma, cosSigma)
            let sinAlpha = cosU1 * cosU2 * sinL / sinSigma
            cosSqAlpha = 1 - sinAlpha * sinAlpha
            cos2SigmaM = cosSqAlpha != 0 ? cosSigma - 2 * sinU1 * sinU2 / cosSqAlpha : 0
            let c = f / 16 * cosSqAlpha * (4 + f * (4 - 3 * cosSqAlpha))
            let previous = lambda
            lambda = l + (1 - c) * f * sinAlpha * (sigma + c * sinSigma * (cos2SigmaM + c * cosSigma * (-1 + 2 * cos2SigmaM * cos2SigmaM)))
            if abs(lambda - previous) < 1e-12 { converged = true; break }
        }
        guard converged else { return haversine(lat1, lon1, lat2, lon2) }
        let uSq = cosSqAlpha * (a * a - b * b) / (b * b)
        let bigA = 1 + uSq / 16384 * (4096 + uSq * (-768 + uSq * (320 - 175 * uSq)))
        let bigB = uSq / 1024 * (256 + uSq * (-128 + uSq * (74 - 47 * uSq)))
        let deltaSigma = bigB * sinSigma * (cos2SigmaM + bigB / 4 * (cosSigma * (-1 + 2 * cos2SigmaM * cos2SigmaM)
            - bigB / 6 * cos2SigmaM * (-3 + 4 * sinSigma * sinSigma) * (-3 + 4 * cos2SigmaM * cos2SigmaM)))
        let d = b * bigA * (sigma - deltaSigma)
        return d.isFinite ? d : haversine(lat1, lon1, lat2, lon2)
    }

    static func haversine(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        let rad = Double.pi / 180
        let dLat = (lat2 - lat1) * rad, dLon = (lon2 - lon1) * rad
        let h = sin(dLat / 2) * sin(dLat / 2) + cos(lat1 * rad) * cos(lat2 * rad) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * 6_371_008.8 * asin(min(1, h.squareRoot()))
    }
}

/// A polyline with cumulative distances, for placing things along it.
public struct RoutePath: Sendable {
    public let coordinates: [Coordinate]
    /// Metres from the start to each coordinate.
    public let cumulative: [Double]

    public var length: Double { cumulative.last ?? 0 }
    public var isUsable: Bool { coordinates.count > 1 && length > 0 }

    /// Points that are not places (NaN, infinity, off the globe, the (0, 0) a missing value decodes to) are
    /// dropped: one of them made the whole path NaN, or a 5,707 km chord to the Gulf of Guinea (R16).
    public init(_ coordinates: [Coordinate]) {
        let places = coordinates.filter(\.isUsablePlace)
        self.coordinates = places
        var cum: [Double] = places.isEmpty ? [] : [0]
        for i in places.indices.dropFirst() {
            cum.append(cum[i - 1] + RoutePath.metres(places[i - 1], places[i]))
        }
        cumulative = cum
    }

    /// Metres between two places; 0 when either is not a usable place (so a bad point adds nothing to a path
    /// and is never NaN).
    public static func metres(_ a: Coordinate, _ b: Coordinate) -> Double {
        guard a.isUsablePlace, b.isUsablePlace else { return 0 }
        let d = Geodesic.metres(a.latitude, a.longitude, b.latitude, b.longitude)
        return d.isFinite ? d : 0
    }

    /// The point `chainage` metres along the path (clamped to its ends).
    /// Nil for NaN (there is no such place); infinity clamps to an end.
    public func point(at chainage: Double) -> Coordinate? {
        guard !chainage.isNaN else { return nil }
        guard isUsable else { return coordinates.first }
        let d = min(max(chainage, 0), length)
        var lo = 0, hi = cumulative.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if cumulative[mid] <= d { lo = mid } else { hi = mid }
        }
        let span = cumulative[hi] - cumulative[lo]
        let t = span > 0 ? (d - cumulative[lo]) / span : 0
        let a = coordinates[lo], b = coordinates[hi]
        return Coordinate(latitude: a.latitude + (b.latitude - a.latitude) * t,
                                      longitude: a.longitude + (b.longitude - a.longitude) * t)
    }

    /// The part of the path between two chainages, including both ends.
    public func slice(from start: Double, to end: Double) -> [Coordinate] {
        guard isUsable, end > start, let first = point(at: start), let last = point(at: end) else { return [] }
        var out = [first]
        for (i, c) in cumulative.enumerated() where c > start && c < end { out.append(coordinates[i]) }
        out.append(last)
        return out
    }

    /// Compass bearing of the path at a chainage.
    public func bearing(at chainage: Double) -> Double? {
        guard isUsable, chainage.isFinite, let a = point(at: max(0, chainage - 15)), let b = point(at: min(length, chainage + 15)),
              a.latitude != b.latitude || a.longitude != b.longitude else { return nil }
        return Heading.bearing(a, b)
    }

    /// Nearest point on the path to a coordinate: its chainage and how far
    /// off the path the coordinate is, in metres.
    public func project(_ c: Coordinate) -> (chainage: Double, offset: Double)? {
        guard isUsable, c.isUsablePlace else { return nil }
        let lat0 = c.latitude * .pi / 180
        func xy(_ p: Coordinate) -> (Double, Double) {
            (p.longitude * .pi / 180 * 6_371_000 * cos(lat0), p.latitude * .pi / 180 * 6_371_000)
        }
        let q = xy(c)
        var best = (chainage: 0.0, offset: Double.infinity)
        for i in 0..<(coordinates.count - 1) {
            let a = xy(coordinates[i]), b = xy(coordinates[i + 1])
            let dx = b.0 - a.0, dy = b.1 - a.1
            let l2 = dx * dx + dy * dy
            let t = l2 > 0 ? max(0, min(1, ((q.0 - a.0) * dx + (q.1 - a.1) * dy) / l2)) : 0
            let px = a.0 + t * dx, py = a.1 + t * dy
            let d = hypot(q.0 - px, q.1 - py)
            if d < best.offset {
                best = (cumulative[i] + t * (cumulative[i + 1] - cumulative[i]), d)
            }
        }
        return best
    }
}

// MARK: - Rider fix

/// The rider's GPS as an input to the tracker.
public struct RiderFix: Sendable {
    public let coordinate: Coordinate
    public let accuracy: Double
    public let speed: Double
    public let timestamp: Date

    public init(_ location: LocationFix) {
        coordinate = location.coordinate
        accuracy = location.horizontalAccuracy
        speed = location.speed.isFinite ? max(0, location.speed) : 0
        speedKnown = location.speed.isFinite && location.speed >= 0
        timestamp = location.timestamp
    }

    /// iOS reports -1 when it has no speed (common on poor fixes): then
    /// `speed` is 0 but the rider may well be moving.
    public let speedKnown: Bool

    /// Good enough to place a bus with.

    /// The same, against a given clock (Change 175, R148: nothing that takes a `now` may read the wall clock).
    public func isUsable(at now: Date) -> Bool {
        coordinate.isUsablePlace && accuracy > 0 && accuracy <= 60 && timestamp.isFiniteInstant && now.timeIntervalSince(timestamp) < 30
    }
}

/// Where the vehicle's shown position comes from (shown to the rider).
public enum TrackSource: String, Sendable {
    case live = "Live · TfL"
    case estimated = "Estimated"
    case gps = "From your GPS"
}

// MARK: - On-board detection

/// Decides when the rider is on the tracked vehicle: automatically, when
/// their GPS moves along the route with the vehicle for a while, or by the
/// rider's own confirmation, which always wins (JB, 2026-10-10: "user should
/// also have the option of manual confirmation").
public struct OnBoardDetector: Equatable, Sendable {
    public enum Mode: Equatable, Sendable { case notOnBoard, auto, confirmed, declined }
    /// Why the tracker thinks you are not on this vehicle after all (Change
    /// 95, F2). Field test 2026-10-13: JB was "on" a 486 3 km away, a 486
    /// going the other way, and a westbound Jubilee while riding east.
    public enum Doubt: Equatable, Sendable { case farFromVehicle(metres: Int), goingTheOtherWay }
    public private(set) var mode: Mode = .notOnBoard
    public private(set) var doubt: Doubt?
    private var streakStart: Date?
    private var streakStartChainage: Double?
    private var farSince: Date?
    /// The furthest along the route the rider has been while on board, and
    /// when: falling well back from it means travelling the other way.
    private var furthest: Double?
    /// When the rider first fell 100 m back from `furthest`, and how many
    /// fixes have agreed since: one jittery fix is not a direction.
    private var behindSince: Date?
    private var behindFixes = 0
    private var lastReversed: Bool?
    private var doubtQuietUntil: Date?

    public var isOnBoard: Bool { mode == .auto || mode == .confirmed }

    /// Within this of the vehicle you can say you are on it; TfL's
    /// estimated (not live) positions get more room.
    public static func confirmLimit(isLive: Bool) -> Double { isLive ? 300 : 700 }
    /// Apart for 45 s by more than this while on board: not this vehicle.
    public static func doubtLimit(isLive: Bool) -> Double { isLive ? 400 : 900 }

    /// How far the vehicle is from you when you tap "I'm on this", if that
    /// is too far to be true. nil when it is close, or can't be checked.
    /// Off the route altogether (more than `offRoute` from its line) you
    /// can't be on it either: found on the phone 2026-10-13, 320 m from the
    /// 486's road, the first version let that through. Rail lines are drawn
    /// from station chords, so they get more room (`offRoute` 400).
    /// A vehicle due at your stop within two minutes is accepted wherever
    /// it is (it may be round the corner); an old fix (underground) is no
    /// evidence at all (review, Change 96).
    public static func refusal(rider: RiderFix?, onPath: (chainage: Double, offset: Double)?, vehicleChainage: Double?,
                               isLive: Bool, offRoute: Double = 250, dueIn: TimeInterval? = nil, now: Date) -> Double? {
        if let dueIn, dueIn <= 120 { return nil }
        guard let rider, rider.accuracy > 0, rider.accuracy <= 100, now.timeIntervalSince(rider.timestamp) < 30,
              let onPath, onPath.chainage.isFinite, onPath.offset.isFinite,
              let vehicleChainage, vehicleChainage.isFinite else { return nil }
        let offLine = onPath.offset > offRoute
        let gap = abs(vehicleChainage - onPath.chainage) + (offLine ? onPath.offset : 0)
        return gap > confirmLimit(isLive: isLive) || offLine ? gap : nil
    }

    public init() {}

    public mutating func confirm() { mode = .confirmed; clearDoubt() }
    public mutating func decline() { mode = .declined; streakStart = nil; clearDoubt() }
    /// "I am on it": no doubts for ten minutes.
    public mutating func dismissDoubt(now: Date) { clearDoubt(); doubtQuietUntil = now.addingTimeInterval(600) }

    private mutating func clearDoubt() { doubt = nil; farSince = nil; furthest = nil; behindSince = nil; behindFixes = 0 }

    /// Feed every rider fix. `vehicleChainage` is the TfL-based estimate.
    /// `offRouteLimit`: how far off the drawn line ends an automatic on-board
    /// guess. A rail line is drawn through its stations, often 100-300 m off
    /// the track, so rail passes 400 (review, Change 100).
    public mutating func update(rider: RiderFix, onPath: (chainage: Double, offset: Double)?, vehicleChainage: Double?,
                                vehicleIsLive: Bool = true, reversed: Bool = false, offRouteLimit: Double = 120, now: Date) {
        // A place or a vehicle that is not a number can't be judged by, so it is no evidence at all (R16: a
        // chainage of -infinity here trapped the app in `Int(gap)`).
        let onPath = onPath.flatMap { $0.chainage.isFinite && $0.offset.isFinite ? $0 : nil }
        let vehicleChainage = vehicleChainage?.finiteOrNil
        // Rail flips which end chainage is measured from: start again.
        if let was = lastReversed, was != reversed { furthest = nil; behindSince = nil; behindFixes = 0; farSince = nil }
        lastReversed = reversed
        guard mode == .notOnBoard else {
            // Auto on-board ends if the rider clearly leaves the route.
            // Only a good fix can end it: a vague one in a tunnel says nothing.
            if mode == .auto, rider.isUsable(at: now), let onPath, onPath.offset > offRouteLimit {
                mode = .notOnBoard; streakStart = nil; clearDoubt(); return
            }
            if isOnBoard { checkDoubt(rider: rider, onPath: onPath, vehicleChainage: vehicleChainage, isLive: vehicleIsLive, now: now) }
            // A guess that turns out wrong is simply dropped.
            if mode == .auto, doubt != nil { mode = .notOnBoard; streakStart = nil; clearDoubt() }
            return
        }
        guard rider.isUsable(at: now), let onPath, onPath.offset <= 35, rider.speed >= 3 else {
            streakStart = nil; streakStartChainage = nil
            return
        }
        if let vehicleChainage, abs(onPath.chainage - vehicleChainage) > 400 {
            // Moving along the road, but nowhere near this vehicle: a
            // different bus, or a car, or a bike.
            streakStart = nil; streakStartChainage = nil
            return
        }
        if streakStart == nil { streakStart = rider.timestamp; streakStartChainage = onPath.chainage; return }
        if let start = streakStart, let startCh = streakStartChainage,
           rider.timestamp.timeIntervalSince(start) >= 15, onPath.chainage - startCh >= 60 {
            mode = .auto
        }
    }

    private mutating func checkDoubt(rider: RiderFix, onPath: (chainage: Double, offset: Double)?, vehicleChainage: Double?,
                                     isLive: Bool, now: Date) {
        guard rider.isUsable(at: now), let onPath, onPath.offset <= 150 else { return }
        if let quiet = doubtQuietUntil, rider.timestamp < quiet { return }
        // Moving the other way along the route: at least 100 m back from
        // the furthest point, on 3 fixes or more over 15 s (not one jittery
        // fix after a dwell). Back near the furthest point, the doubt goes.
        let top = max(furthest ?? onPath.chainage, onPath.chainage)
        furthest = top
        if top - onPath.chainage >= 100 {
            if behindSince == nil { behindSince = rider.timestamp; behindFixes = 0 }
            behindFixes += 1
            if let since = behindSince, rider.timestamp.timeIntervalSince(since) >= 15, behindFixes >= 3 {
                doubt = .goingTheOtherWay
                return
            }
        } else if top - onPath.chainage < 30 {
            behindSince = nil; behindFixes = 0
            if doubt == .goingTheOtherWay { doubt = nil }
        }
        if doubt == .goingTheOtherWay { return }
        // An estimate (no live vehicle) drifts too far on a slow ride to
        // prove anything by distance (review, Change 96).
        guard isLive, let vehicleChainage else { return }
        let gap = abs(vehicleChainage - onPath.chainage)
        if gap > OnBoardDetector.doubtLimit(isLive: isLive) {
            if farSince == nil { farSince = rider.timestamp }
            if let since = farSince, rider.timestamp.timeIntervalSince(since) >= 45 { doubt = .farFromVehicle(metres: Int(safe: gap)) }
        } else {
            farSince = nil
            if case .farFromVehicle = doubt { doubt = nil }
        }
    }
}

// MARK: - Route track

/// Where one bus or train is along its route, stop by stop.
///
/// Rules (in order of trust):
/// 1. On board with a usable GPS fix: the vehicle is where the rider is.
/// 2. A stop TfL has stopped predicting for this vehicle has been passed.
/// 3. A stop TfL still predicts has not been reached, even after its
///    predicted time (the bus is late against TfL's figure): the vehicle is
///    held just short of it.
/// 4. Between those, it moves along the road at the pace implied by the
///    predicted times, recomputed every second, so it glides rather than
///    jumping or freezing.
/// Estimated mode (no live vehicle): the time due at your stop, spread
/// along the route at a typical pace, placed with the same rules.
public struct RouteTrack: Sendable {
    public enum StopState { case passed, here, next, ahead }

    public let stops: [LineStation]
    public let monitoredIndex: Int
    /// Time at each stop: TfL's live prediction ahead of the vehicle, the
    /// last prediction before it called for stops behind it, or an estimate.
    public let times: [Date?]
    public let exact: [Bool]
    public let isLive: Bool
    public let now: Date
    public let path: RoutePath
    /// Metres along `path` of each stop.
    public let chainage: [Double]
    /// Metres along `path` of the vehicle; nil when it can't be placed.
    public let vehicleChainage: Double?
    public let source: TrackSource
    /// True when the vehicle runs the sequence backwards (rail): all
    /// chainages are then measured from the other end. A change of this
    /// between moments means positions aren't comparable (Change 50).
    public let reversed: Bool
    /// Where TfL's rules (or the rider's GPS) put the vehicle right now,
    /// for `VehicleMotion` to move the drawn bus toward (Change 50). Nil
    /// when it can't be placed.
    public let target: MotionTarget?
    /// Where each stop is drawn: on the road line at its chainage, so the
    /// bus at a stop sits on the stop's dot (Change 50).
    public let snappedStops: [Coordinate?]
    /// What placed the vehicle (Change 160, R120): the rider's GPS (fresh, or held with no movement), a rail tunnel
    /// carry, or TfL / the estimate. The screen's label says which.
    public let basis: VehicleMapPosition.Basis
    /// The rider is on this vehicle (confirmed or detected): stops are then passed on evidence only (`StopPassRule`).
    public let onBoard: Bool
    /// Seconds since the rider's fix that placed the vehicle (nil when it was not placed by the rider): the label
    /// says it rather than claiming the rider is not moving (Change 160 review).
    public let riderFixAge: TimeInterval?
    /// Change 163 (R108, R124): where the rider gets off, in `stops`, when the app knows it (`AlightResolver`): always
    /// after the boarding stop. nil when unknown or ambiguous.
    public let alightIndex: Int?

    private let reached: Int?
    private let dwelling: Bool
    private let upcoming: Int?

    /// The bus used to be held 12 m short of a stop TfL still predicts;
    /// TfL keeps predicting a stop for 30-60 s after the bus is there, so
    /// it always looked like it stopped short (JB, 2026-10-11). It is now
    /// held *at* the stop (Change 50).
    public static let holdShortMetres = 0.0
    /// Within this of a stop's chainage counts as at it (was 20 m, which
    /// ticked a stop off while the bus was drawn well before it).
    public static let dwellMetres = 3.0
    /// From the rider's GPS (5-15 m error) or a stop TfL just called at,
    /// "at the stop" allows this much (as before Change 50).
    public static let atStopMetres = 20.0
    /// A stop TfL still lists at a time this far in the past is TfL
    /// lagging, not the bus late. On JB's 486 ride, of stops still listed
    /// 20-40 s after their time, TfL then dropped 8 and pushed 2 later.
    public static let staleGrace = 25.0
    /// Past a stale stop it carries on at this share of the stretch's
    /// pace, so the rare late bus is never drawn far ahead.
    public static let stalePace = 0.7
    /// Rail on board with only vague fixes (a tunnel): the last good fix carries the
    /// vehicle on for this long (Change 100, F5; Change 160: rail only).
    public static let tunnelCarry: TimeInterval = VehicleMapPosition.tunnelCarry
    /// A fix younger than this places the vehicle where it is; an older one with
    /// nothing newer holds it there (Change 160, `VehicleMapPosition`).
    public static let freshFix: TimeInterval = VehicleMapPosition.freshFix

    public init(sequence: LineSequence, calls: [VehicleCall]?, lastPredicted: [String: Date], departure: Departure,
         monitoredId: String, monitoredName: String, isBus: Bool, now: Date,
         rider: RiderFix? = nil, onBoard: Bool = false, floor: Double? = nil,
         geometry: RouteGeometry? = nil, displayChainage: Double? = nil,
         riderSince: VehicleMapPosition.SinceFix = .nothing, alight: [AlightCandidate] = [],
         looseRoute: Bool = false) {
        var stations = sequence.stations
        // The broker's index is trusted only when it lies in the list (C3: 99 on a 5-stop route sliced past the
        // end); otherwise the stop is found by id, then by name, below.
        var monitored = stations.indices.contains(sequence.stationIndex) ? sequence.stationIndex
            : (stations.firstIndex { $0.id == monitoredId } ?? -1)
        if monitored < 0 {
            // A hub id (e.g. HUBWWA) is never in a line's own sequence -
            // find the stop by name instead.
            let key = TripPlan.placeKey(monitoredName)
            monitored = stations.firstIndex { TripPlan.placeKey($0.name) == key } ?? -1
        }

        var callTimes: [String: Date] = [:]
        for call in calls ?? [] {
            if let date = DepartureFormatting.date(fromISO8601: call.expectedAt) { callTimes[call.stopId] = date }
        }
        let timed = stations.enumerated().compactMap { index, stop in callTimes[stop.id].map { (index, $0) } }

        // Geometry: one road line and every stop's place on it (Change 50:
        // smoothed, or Apple's road; stops snapped onto it on the phone).
        // A geometry built for another list of stations than this sequence has the wrong number of chainages and
        // indexed past the end of them (C2): it is rebuilt from the sequence.
        let geo = geometry.flatMap { $0.chainage.count == stations.count ? $0 : nil } ?? RouteGeometry.build(sequence: sequence)
        var pathCoords = geo.path.coordinates
        var stopChainage = geo.chainage
        var snappedStops = geo.snapped

        // A rail line's sequence is one branch in one fixed order; the
        // train may be running it the other way. Bus sequences are
        // already per-direction.
        var reversed = false
        if timed.count >= 2, let first = timed.min(by: { $0.1 < $1.1 }), let last = timed.max(by: { $0.1 < $1.1 }) {
            reversed = first.0 > last.0
        } else if !isBus, monitored >= 0 {
            let destination = TripPlan.placeKey(departure.destination)
            if let destIndex = stations.firstIndex(where: { TripPlan.placeKey($0.name) == destination }) {
                reversed = destIndex < monitored
            }
        }
        // The geometry's own path, not a copy measured again: its stop chainages were measured on it, and `LocationFix.distance`
        // is not repeatable while other threads measure too (K14: up to 1 mm, enough to move a sliced end across a vertex).
        let path0 = geo.path
        if reversed {
            stations.reverse()
            stopChainage = stopChainage.reversed().map { $0.map { path0.length - $0 } }
            snappedStops.reverse()
            pathCoords.reverse()
            if monitored >= 0 { monitored = stations.count - 1 - monitored }
        }
        let path = reversed ? RoutePath(pathCoords) : path0
        let chainage = RouteTrack.fillGaps(stopChainage)

        var times = [Date?](repeating: nil, count: stations.count)
        var exact = [Bool](repeating: false, count: stations.count)
        let live = !timed.isEmpty
        var predicted = [Bool](repeating: false, count: stations.count)
        if live {
            for (index, stop) in stations.enumerated() {
                if let date = callTimes[stop.id] {
                    times[index] = date; exact[index] = true; predicted[index] = true
                } else if let last = lastPredicted[stop.id], last <= now {
                    times[index] = last; exact[index] = true
                }
            }
        } else if monitored >= 0, let due = DepartureFormatting.date(fromISO8601: departure.expectedAt) {
            let pace: TimeInterval = isBus ? 80 : 120
            for index in stations.indices {
                times[index] = due.addingTimeInterval(Double(index - monitored) * pace)
                exact[index] = index == monitored
            }
        }

        // The stop the vehicle is heading for next.
        let nextIndex: Int?
        if live {
            nextIndex = predicted.firstIndex(of: true)
        } else {
            nextIndex = times.firstIndex { ($0 ?? .distantPast) > now }
        }

        // Rules 2-4: position from TfL (or the estimate).
        var s: Double?
        var target: MotionTarget?
        if let next = nextIndex, !chainage.isEmpty {
            // An estimate (no live vehicle) never goes past your stop before
            // the time it is due there (Change 100, F5: the DLR "left" London
            // City Airport two minutes before it arrived).
            let estimateUpper = monitored >= 0 && next <= monitored && monitored < chainage.count
                ? chainage[monitored] : (chainage.last ?? 0)
            let sNext = chainage[next]
            let sPrev = next > 0 ? chainage[next - 1] : max(0, sNext - 400)
            if let tNext = times[next] {
                // Pace: this stretch's own time if the previous stop's time is
                // known, else the next stretch's, else a typical speed.
                var speed = isBus ? 5.0 : 12.0
                if next > 0, let tPrev = times[next - 1], tNext > tPrev, sNext > sPrev {
                    speed = (sNext - sPrev) / tNext.timeIntervalSince(tPrev)
                } else if next + 1 < times.count, let t2 = times[next + 1], t2 > tNext, chainage[next + 1] > sNext {
                    speed = (chainage[next + 1] - sNext) / t2.timeIntervalSince(tNext)
                }
                speed = min(max(speed, 1.5), isBus ? 15 : 35)
                let overdue = now.timeIntervalSince(tNext)
                if live, overdue > RouteTrack.staleGrace, next + 1 < chainage.count, chainage[next + 1] > sNext {
                    // TfL still lists this stop, but at a time well in the
                    // past. A late bus gets a fresh, later time on TfL's next
                    // refresh; a time left in the past is TfL lagging, while
                    // the real bus has called and moved on (route 486 ride,
                    // 16:30: "Cemetery Lane due 16:30:04" still listed at
                    // 16:30:17, then "Charlton Park Road due 16:30:16", 500 m
                    // on). So it carries on to the following stop at that
                    // stretch's pace, and waits there: never more than one
                    // stop beyond what TfL lists.
                    let sAfter = chainage[next + 1]
                    var pace = speed
                    if let tAfter = times[next + 1], tAfter > tNext {
                        pace = min(max((sAfter - sNext) / tAfter.timeIntervalSince(tNext), 1.5), isBus ? 15 : 35)
                    }
                    pace *= RouteTrack.stalePace
                    let estimate = sNext + (overdue - RouteTrack.staleGrace) * pace
                    s = min(estimate, sAfter)
                    target = MotionTarget(chainage: s!, speed: estimate >= sAfter ? 0 : pace, upper: sAfter)
                } else {
                    let remaining = max(0, tNext.timeIntervalSince(now)) * speed
                    let estimate = sNext - remaining
                    s = min(max(estimate, sPrev), sNext)
                    // Moving at the stretch's pace until it's due, then waiting
                    // at the stop until TfL drops it (or its time goes stale).
                    let held = estimate >= sNext
                    target = MotionTarget(chainage: s!, speed: held ? 0 : speed, upper: live ? sNext : max(estimateUpper, sNext))
                }
            } else {
                s = sPrev
                target = MotionTarget(chainage: sPrev, speed: 0, upper: live ? sNext : max(estimateUpper, sPrev))
            }
        } else if !chainage.isEmpty, live || times.contains(where: { $0 != nil }) {
            // Nothing left predicted (live), or every estimated time passed:
            // it has reached the end of the route. The estimate used to lose
            // the train here (DLR at Woolwich Arsenal, 13 Oct, Change 100).
            s = chainage.last
            target = MotionTarget(chainage: chainage.last!, speed: 0, upper: chainage.last!)
        }
        // Never move backwards because TfL's next figure got later.
        if let f = floor, let current = s, current < f { s = f }

        // Rule 1: on board, the rider's GPS places the vehicle (Change 160, R120: `VehicleMapPosition`). A rail line
        // is drawn through its stations, often 100-300 m off the real track, so a rider on the train may be further
        // from it than a rider on a bus is from the road (13 Oct DLR: 117-285 m).
        var source: TrackSource = live ? .live : .estimated
        var basis = VehicleMapPosition.Basis.interpolated
        var riderChainage: Double?
        var riderSpeed = 0.0
        var riderFixAge: TimeInterval?
        if let placed = VehicleMapPosition.place(onBoard: onBoard, fix: rider, since: riderSince, path: path, stops: chainage,
                                                 isBus: isBus, now: now, looseRoute: looseRoute) {
            s = placed.chainage
            source = .gps
            basis = placed.basis
            target = placed.target
            riderChainage = placed.riderChainage
            riderSpeed = placed.riderSpeed
            riderFixAge = placed.fixAge
        } else if onBoard, live, let next = nextIndex, chainage.indices.contains(next), let current = s,
                  current > chainage[next] || (target?.upper ?? 0) > chainage[next] {
            // On board with no good fix: TfL's word, never the clock alone. Off board a stop TfL still lists at a
            // stale time is carried past (the stale-time rule above); on board that is not evidence the rider has
            // left it, so the bus goes no further than it until TfL drops it.
            let stop = chainage[next]
            s = min(current, stop)
            let held = current >= stop || (target?.chainage ?? stop) >= stop
            target = MotionTarget(chainage: min(target?.chainage ?? stop, stop), speed: held ? 0 : (target?.speed ?? 0), upper: stop)
        }
        // The drawn position: the smoothed one when the screen keeps one
        // (VehicleMotion), else the evidence itself.
        if let shown = displayChainage, s != nil { s = shown }

        stops = stations
        monitoredIndex = monitored
        self.times = times
        self.exact = exact
        isLive = live
        self.now = now
        self.path = path
        self.chainage = chainage
        vehicleChainage = s
        self.source = source
        self.reversed = reversed
        self.target = target
        self.snappedStops = snappedStops
        self.basis = basis
        self.onBoard = onBoard
        self.riderFixAge = riderFixAge
        let alightIndex = monitored >= 0 && !alight.isEmpty
            ? AlightResolver.resolveIndex(alight, line: departure.line,
                                          boarding: Station(id: monitoredId, name: monitoredName), stops: stations, boardIndex: monitored,
                                          through: AlightResolver.endIndex(towards: departure.destination, in: stations, after: monitored))
            : nil
        self.alightIndex = alightIndex

        // Stop states. On board with the rider's GPS or TfL's live calls: on evidence only (R120, `StopPassRule`):
        // the GPS has left a stop, or (no good fix) TfL no longer predicts it.
        if onBoard, riderChainage != nil || live, !chainage.isEmpty {
            let dropped: Int? = live ? (nextIndex.map { $0 - 1 } ?? chainage.count - 1) : nil
            // Change 163 (R124): the rider's own stop is held while they are at it at a measured walking pace.
            let walking = rider.map { $0.speedKnown && $0.speed.isFinite && $0.speed < RouteTrack.alightWalkSpeed } ?? false
            let progress = StopPassRule.onBoard(stops: chainage, riderChainage: riderChainage, riderSpeed: riderSpeed,
                                                droppedThrough: dropped, vehicle: s, alight: alightIndex, riderWalking: walking)
            reached = progress.reached
            dwelling = progress.dwelling
            upcoming = progress.upcoming
        } else if let s, !chainage.isEmpty {
            var passed = chainage.lastIndex { $0 <= s + RouteTrack.dwellMetres }
            var atStop = false
            if live, source != .gps, let p = passed, let n = nextIndex, p == n, abs(s - chainage[p]) <= RouteTrack.dwellMetres {
                atStop = true                                       // waiting at a stop TfL still predicts
            } else if let p = chainage.indices.min(by: { abs(chainage[$0] - s) < abs(chainage[$1] - s) }),
                      abs(s - chainage[p]) <= RouteTrack.atStopMetres, source == .gps || !(live && nextIndex == p) {
                // Beside a stop by GPS (5-15 m error), or just past one TfL
                // has called at.
                if p == chainage.count - 1 {
                    atStop = true                                   // end of the route
                } else if source == .gps {
                    atStop = (rider?.speed ?? 0) < 2                // stopped beside it
                } else if let t = times[p] {
                    atStop = now.timeIntervalSince(t) < 25          // called there moments ago
                }
                if atStop { passed = p }
            }
            reached = passed
            dwelling = atStop
            let after = (passed ?? -1) + 1
            upcoming = after < chainage.count ? after : nil
        } else {
            reached = nil; upcoming = nil; dwelling = false
        }
    }

    /// Change 163: past the alighting stop by up to this, slower than `alightWalkSpeed`, the rider is still at it.
    public static let alightHoldMetres = 80.0
    public static let alightWalkSpeed = 2.5

    /// The worked-out bound for this ride: from the boarding stop to where the rider gets off when known, else to the
    /// end of the line (R128: a U-shaped route's end points the other way from the rider's stop).
    public var workedOutBound: CardinalDirection? {
        let from = stops.indices.contains(monitoredIndex) ? stops[monitoredIndex] : stops.first
        let to = alightIndex.flatMap { stops.indices.contains($0) ? stops[$0] : nil } ?? stops.last
        guard let a = from?.coordinate, let b = to?.coordinate, a.isUsablePlace, b.isUsablePlace else { return nil }
        return CardinalDirection.between(a, b)
    }

    /// Fills stops without a chainage by spacing them between neighbours.
    private static func fillGaps(_ values: [Double?]) -> [Double] {
        guard values.contains(where: { $0 != nil }) else { return [] }
        var out = values
        let known = values.enumerated().compactMap { i, v in v.map { (i, $0) } }
        for i in out.indices where out[i] == nil {
            let before = known.last { $0.0 < i }, after = known.first { $0.0 > i }
            switch (before, after) {
            case let (b?, a?): out[i] = b.1 + (a.1 - b.1) * Double(i - b.0) / Double(a.0 - b.0)
            case let (b?, nil): out[i] = b.1
            case let (nil, a?): out[i] = a.1
            default: out[i] = 0
            }
        }
        // Monotonic, in case of a projection loop.
        var result: [Double] = []
        for v in out.compactMap({ $0 }) { result.append(max(v, result.last ?? 0)) }
        return result
    }

    public func state(_ index: Int) -> StopState {
        if dwelling, let reached {
            return index < reached ? .passed : (index == reached ? .here : .ahead)
        }
        if let upcoming {
            return index < upcoming ? .passed : (index == upcoming ? .next : .ahead)
        }
        return index <= (reached ?? -1) ? .passed : .ahead
    }

    /// The stretch of road the vehicle is on, when between stops.
    public var segment: [Coordinate]? {
        guard !dwelling, let reached, let upcoming, chainage.indices.contains(upcoming) else { return nil }
        let piece = path.slice(from: chainage[reached], to: chainage[upcoming])
        return piece.count > 1 ? piece : nil
    }

    public var vehicleCoordinate: Coordinate? {
        vehicleChainage.flatMap { path.point(at: $0) }
    }

    /// The list scrolls to, and the map frames, the vehicle through to
    /// your stop.
    public var focusIndex: Int? { dwelling ? reached : (reached ?? upcoming) }

    public var focusCoordinates: [Coordinate] {
        guard let from = focusIndex else { return [] }
        let to = monitoredIndex >= 0 ? monitoredIndex : from
        let range = min(from, to)...max(from, to)
        var points = stops[range].compactMap(\.coordinate)
        if let vehicle = vehicleCoordinate { points.append(vehicle) }
        return points
    }

    /// Moving, calling at a stop on the way, or at your stop (where you
    /// board: departing) / the end of the line (arriving).
    public var phase: VehiclePhase? {
        guard vehicleCoordinate != nil else { return nil }
        guard dwelling, let reached else {
            return upcoming == stops.count - 1 ? .finalApproach : .moving
        }
        // The end of the line first: a bus there has arrived (red), even
        // when it is also the stop you're watching (JB 18:36: the halo at
        // the last stop was blue, "departing").
        if reached == stops.count - 1 { return .arrived }
        if reached == monitoredIndex { return .departing }
        return .stopped
    }

    /// Direction of travel along the road.
    public var bearing: Double? {
        vehicleChainage.flatMap { path.bearing(at: $0) }
    }

    /// The last-stretch strobe: points along the road from the vehicle to
    /// the end of the line.
    public var finalApproachPoints: [(coordinate: Coordinate, bearing: Double)] {
        guard phase == .finalApproach, let s = vehicleChainage, let end = chainage.last, end > s else { return [] }
        return (1...4).compactMap { i in
            let c = s + (end - s) * Double(i) / 5
            guard let point = path.point(at: c), let bearing = path.bearing(at: c) else { return nil }
            return (point, bearing)
        }
    }

    /// The road already covered, from the start of the route to the vehicle.
    public var passedPath: [Coordinate] {
        guard let s = vehicleChainage, let start = chainage.first, s > start else { return [] }
        return path.slice(from: start, to: s)
    }

    /// The road from the first stop to the last.
    public var routeLine: [Coordinate] {
        guard let start = chainage.first, let end = chainage.last, end > start else { return stops.compactMap(\.coordinate) }
        let line = path.slice(from: start, to: end)
        return line.count > 1 ? line : stops.compactMap(\.coordinate)
    }

    /// Where the drawn position comes from, said plainly (Change 160, R120: "position from your GPS" only when it is).
    public func sourceLine(noun: String) -> String {
        let n = noun.lowercased()
        switch basis {
        case .riderGPS: return "On board · position from your GPS"
        case .riderHeld: return "On board · last GPS fix \(Self.ageText(riderFixAge)) ago"
        case .tunnelCarry: return "On board · GPS lost · carried on from your fix \(Self.ageText(riderFixAge)) ago"
        case .interpolated:
            if onBoard {
                return isLive ? "On board · no GPS fix · TfL prediction for this \(n)" : "On board · no GPS fix · estimated from the time due"
            }
            return isLive ? "Live · TfL prediction for this \(n) at every stop" : "Estimated from the time due at your stop"
        }
    }

    /// "40 s", "2 min": a fix's age, whole seconds under a minute.
    static func ageText(_ age: TimeInterval?) -> String {
        guard let age, age.isFinite else { return "0 s" }
        let seconds = Int(min(max(0, age), 86_400))
        return seconds < 60 ? "\(seconds) s" : "\(seconds / 60) min"
    }

    public func headline(noun: String) -> String {
        if dwelling, let reached { return "\(noun) · at \(lcDisplayName(stops[reached].name))" }
        if let upcoming {
            if let reached { return "\(noun) · \(lcDisplayName(stops[reached].name)) → \(lcDisplayName(stops[upcoming].name))" }
            return "\(noun) · approaching \(lcDisplayName(stops[upcoming].name))"
        }
        return noun
    }
}
