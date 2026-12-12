import Domain
import Foundation

// PR-A3 (plan A1, A2, A4 "I made it", section 5): the trip's memory and its leg state machine, as a value. The
// session (`TripSession`, main actor) fetches what `needs` asks for, hands the answers to `ingest`, and publishes
// `model(now:)`. Keeping the rules here, synchronous and pure, is what lets every Murphy row, every phase change and
// every degenerate input be tested without a network or a run loop.
//
// Phases move forward only: planned → walking → atStop → boarding → onBoard → approaching → (interchange of the next
// leg → …) → arrived. The one way back is `undo()` after a rider action ("I'm on", "I made it").
// One leg at a time; the next leg is shown as text and its walk starts as `.interchange` (multi-leg slack,
// prefetch and planner options are cycle 2).

/// What one poll brought back. Only the calls `needs` asked for are set.
struct TripObservation: Sendable {
    var now: Date
    var boardArrivals: FetchResult<[Departure]>?
    var nextStationArrivals: FetchResult<[Departure]>?
    var vehicleCalls: FetchResult<[VehicleCall]>?
    var railCalls: FetchResult<[RailCall]>?
    var sequence: FetchResult<LineSequence>?
    var connectionArrivals: FetchResult<[Departure]>?
    /// R45: on board a held (DLR) ride, the arrivals at the stations ahead, by station id.
    var rideArrivals: [String: FetchResult<[Departure]>] = [:]
    /// Change 168: the change station's other code (`LegHandover.alternateBoardID`), asked while the plan's code gives
    /// nothing usable for the leg.
    var altBoardArrivals: FetchResult<[Departure]>?
    /// R254 (Change 204): Darwin's calls for National Rail trains listed on the board of a leg with no run yet, by RID
    /// (`TripEngine.railCandidateAsks`): where each one calls decides which is the rider's, never its name.
    var candidateRailCalls: [String: FetchResult<[RailCall]>] = [:]
    /// R254: termini placed so far, by `TripPlan.placeKey` (read by the session on the main actor).
    var railTermini: [String: Coordinate] = [:]
    /// London's shipped rail network, loaded by Device and handed in with each observation (no global in Application).
    var railNetwork: RailNetwork?

    init(now: Date) { self.now = now }
}

/// R254: a National Rail train on the board whose calls the leg needs (`TripEngine.railCandidateAsks`).
struct RailCandidateAsk: Sendable, Hashable {
    let rid: String
    let upcoming: [String]
}

/// A call the engine wants made on the next poll.
enum TripNeed: Hashable, Sendable {
    case boardArrivals(stationID: String, modes: String?)
    case nextStationArrivals(stationID: String, modes: String?)
    case vehicleCalls(vehicleID: String, line: String)
    case railCalls(rid: String, upcoming: [String], passed: [String] = [])
    case sequence(lineID: String, stationID: String, towards: String?)
    case connectionArrivals(stationID: String, modes: String?)
    /// R45: a station ahead of a held (DLR) train the rider is on.
    case rideArrivals(stationID: String, modes: String?)
    /// Change 168: the change station under its other code (the previous leg's alighting stop).
    case altBoardArrivals(stationID: String, modes: String?)
}

/// The rider's position for one evaluation, already judged by `RiderFixGate`.
struct RiderContext: Sendable {
    var fix: RiderFix?
    var status: LocationStatus
    var quality: FixQuality

    init(fix: RiderFix?, status: LocationStatus, now: Date) {
        self.fix = fix
        self.status = status
        quality = RiderFixGate.assess(fix, status: status, now: now)
    }

    static func none(_ now: Date) -> RiderContext { RiderContext(fix: nil, status: .notDetermined, now: now) }
}

extension FetchResult {
    var isFresh: Bool { if case .fresh = self { true } else { false } }
    var asOf: Date? { if case .fresh(_, let at) = self { at } else { nil } }
}

extension LegPhase {
    /// Before the rider is on the vehicle (the interchange is the next leg's walk).
    var isPreBoard: Bool { [.planned, .walking, .atStop, .boarding, .interchange].contains(self) }
    var isRiding: Bool { self == .onBoard || self == .approaching }
    /// Order for "forward only" (an interchange is the next leg's walk).
    var rank: Int {
        switch self {
        case .planned: 0
        case .walking, .interchange: 1
        case .atStop: 2
        case .boarding: 3
        case .onBoard: 4
        case .approaching: 5
        case .arrived, .ended, .abandoned: 6
        case .unknown: -1
        }
    }
}

struct TripEngine: Sendable {
    // MARK: Rules (each one is a test)

    /// Leave this long before the walk strictly needs (the "leave by" margin).
    static let leaveBuffer: TimeInterval = 60
    /// A usable fix this close to the boarding stop is "at the stop".
    static let atStopRadius: Double = 80
    /// A usable fix this far from the boarding stop when the run leaves: the rider is not on it.
    static let missedRadius: Double = 300
    /// A usable fix this close to the alighting stop ends a held (DLR) ride.
    static let arrivedRadius: Double = 150
    /// "Board now" this close to the departure.
    static let boardingWindowBus: TimeInterval = 45
    static let boardingWindow: TimeInterval = 60
    /// On a tube, DLR or Elizabeth line ride with no usable fix this long: underground, carried on the run.
    static let undergroundAfter: TimeInterval = 60
    /// A leg with no alighting stop ends this long after boarding if nothing else ended it.
    static let maxUnknownLeg: TimeInterval = 3 * 3600
    /// R162 review 4: a carried stop this long past its time is no longer asked for on National Rail boards.
    static let carriedAskGrace: TimeInterval = 120
    /// A DLR row still listed this long after its own time is TfL lagging, not the train waiting.
    static let goneAfterTime: TimeInterval = 180
    /// A ghost stays on screen this long after the prediction vanished.
    static let ghostShown: TimeInterval = 10 * 60
    /// R205 (Change 198): a vehicle whose calls went empty is a ghost ("didn't show") only from this long before its last
    /// estimate. Earlier, TfL has lost it (no data, not gone): it stays the rider's bus, its time carried with its age.
    static let ghostLead: TimeInterval = 60
    /// "Earlier" and "later" are a move of a minute or more (plan principle 2).
    static let moveThreshold: TimeInterval = 60
    /// A usable fix at the boarding stop this long before the run left is evidence the rider got on.
    static let boardEvidenceWindow: TimeInterval = 10 * 60
    /// A held ride with no alighting stop and no line to measure ends this long after boarding.
    static let heldUnknownEnd: TimeInterval = 45 * 60
    /// Margin past the held ride's estimated end of the line.
    static let heldEndMargin: TimeInterval = 5 * 60
    /// "Did you get on?" unanswered this long: the trip ends (it never decides for the rider either way).
    static let askExpiry: TimeInterval = 15 * 60
    /// A held ride with an alighting stop that never arrived on live data ends this long after its planned arrival.
    static let heldOverrun: TimeInterval = 30 * 60
    /// R115: a never-listed alighting stop the run's calls are all beyond ends the last leg this long after its time.
    static let unlistedAlightGrace: TimeInterval = 2 * 60
    /// R53: answers in a row refusing the run's own calls (none ever answered) before the ride is followed station by
    /// station instead (one answer never decides), and how often the run's calls are asked again meanwhile.
    static let refusalsBeforeFallback = 2
    static let runRetry: TimeInterval = 60
    /// R229 (L0): before boarding, a departure this long past with nothing live saying the run is still to come is gone:
    /// the rider is asked whether they got on (or, at the stop, the next run is the plan), never told "Board now" for good.
    static let goneAfterDeparture: TimeInterval = 5 * 60
    /// R171 (plan A4): on board, a usable fix this far off the run's route (or this share of a long stretch between two
    /// stops, whose track bends away from the straight line) is off it.
    static let offRouteMetres: Double = 150
    static let offRouteShare: Double = 0.3
    /// R196: on board, a usable fix this close to the boarding stop once the run has called beyond it is still there.
    static let parkedRadius: Double = 200
    /// Two contradicting fixes in a row, at least this far apart, raise "You don't seem to be on the 486 bus" (one never
    /// decides): off the route, and still at the boarding stop.
    static let offRouteSpan: TimeInterval = 30
    static let parkedSpan: TimeInterval = 60

    // MARK: State

    private(set) var plan: PlannedTrip
    private(set) var legIndex: Int
    /// One per plan leg, in plan order (matched by leg id on resume, never by position).
    private(set) var memories: [LegMemory]
    private(set) var arrivedAt: Date?
    private(set) var closed = false
    var confirmingClose = false
    private(set) var live: LegLive
    private var undoPoint: UndoPoint?
    private(set) var freshness: TripFreshness
    /// The leg whose answer `freshness` describes.
    private var freshnessLeg = 0
    private var lastUsableFix: Date?

    /// What is known about the leg in hand that is not worth a snapshot (rebuilt from the next poll after a resume).
    struct LegLive: Sendable {
        /// `run`: the ghosted run, taken back if it is listed again with the boarding stop ahead (R205).
        struct Ghost: Sendable, Equatable { let time: Date; let next: Date?; let at: Date; var run: RunKey? = nil }
        struct Connection: Sendable, Equatable { let miss: Date; let next: Date; let arrive: Date?; let stop: String?; let replacement: TripPlanLeg }

        var sequence: LineSequence?
        var sequenceAskedAt: Date?
        /// L2 F1: the line's sequence as fetched when it does not name the boarding stop (another branch). Never the leg's
        /// route: the run's calls build that (`CallRoute`), with this for the stops after them.
        var otherBranch: LineSequence?
        /// `sequence` was built from the run's calls (`CallRoute.build`); only ever extended, never replaced.
        var sequenceFromCalls = false
        var row: Departure?
        var rowListedAt: Date?
        var alternatives: [Departure] = []
        var timing: DepartureTiming?
        var absent = 0
        var seenAtNext = false
        var tracker: AnyRunTracker
        /// R76: the direction the rider last saw on this leg, from the snapshot of a resumed trip. The bound is worked out
        /// from the line's sequence, which a trip relaunched offline does not have until it is fetched again; this keeps
        /// the last good answer meanwhile. Yields to anything the data says now (the row's sign, the worked-out bound).
        var carriedDirection: DirectionLabel?
        /// R83: the departure on the snapshot's last model was a live estimate, which a relaunched offline trip can't
        /// say afresh (the boarding row and the run's calls are gone): it keeps showing as the last live one (`.carried`),
        /// never as the timetable. Yields to anything live now.
        var departureWasLive = false
        var reading: RunReading?
        var steady: SteadyTimes
        var ghost: Ghost?
        var cancelled = false
        var curtailedAt: RunReading.Stop?
        var skips = false
        var underground = false
        var since: [TripIssueKind: Date] = [:]
        var connectionAtRisk = false
        var connection: Connection?
        var declined: Set<Date> = []
        var cancelledDeclined = false
        var lastAlightExpected: Date?
        /// When a usable fix last put the rider at the boarding stop (evidence for boarding).
        var nearStopAt: Date?
        /// The run left with no evidence the rider is on it: "Did you get on the 08:13?" (its departure).
        var asked: Date?
        var askDeclined = false
        /// Fresh polls running on which the vehicle had no calls and no row: two make a ghost.
        var vanishedStreak = 0
        /// R205: when an answer last had the run before boarding (its row or its time at the boarding stop), and since when
        /// TfL has lost it while it is not yet due (kept, carried, "Lost track of this bus since …").
        var runSeenAt: Date?
        var lostSince: Date?
        /// When the board showed the run leave the boarding stop (a held ride then starts past it).
        var leftAt: Date?
        /// `leftAt` is from live data (false: the departure the rider was asked about, maybe a planned minute).
        var leftAtLive = true
        /// R53: answers in a row that refused the run's own calls; whether any ever came back (fresh or stale) for this
        /// run; when to ask them again while the ride is followed station by station.
        var runRefusals = 0
        var runAnswered = false
        var runRetryAt: Date?
        /// Change 168: answers in a row on which the plan's boarding code gave nothing usable for a handed-over leg
        /// (refused, or no row on the leg's line): its other code is asked meanwhile.
        var boardUnusable = 0
        /// R171/R196 (L0): on board, the first of the usable fixes in a row that contradict the run (off its route, or still
        /// at the boarding stop after it moved on), how many, the last fix judged (a fix is judged once), and whether the
        /// doubt is raised. Any usable fix that agrees clears them; no fix decides nothing.
        var offRunSince: Date?
        var offRunFixes = 0
        var judgedFix: Date?
        var offRun = false
        /// R185 (L0): the vehicle's calls were already old when they arrived (TfL's time well before the fetch), with
        /// hysteresis as the board's (R160).
        var feedStale = false
        /// R254 (Change 204): the stops National Rail trains call at after this leg's boarding station (identity), by RID,
        /// from the engine's own Darwin answers (the run's and the listed trains'); when each listed train's calls were
        /// last asked (a refused one is asked again after `railCandidateRetry`); the termini placed so far.
        var railCalls: [String: [String]] = [:]
        var railCallsAskedAt: [String: Date] = [:]
        var railTermini: [String: Coordinate] = [:]
    /// London's shipped rail network, loaded by Device and handed in with each observation (no global in Application).
    var railNetwork: RailNetwork?
        /// Review 1 (S1): the same calls with cancelled ones left out, for trains the rider could take instead.
        var railServing: [String: [String]] = [:]
        /// Review 1 (B1): the NEXT leg's trains' calls (after its boarding station), for the missed-connection offer.
        var nextRailServing: [String: [String]] = [:]
        /// The run's own calls have only ever been refused: it can't be followed by them.
        var runUnfollowable: Bool { !runAnswered && runRefusals >= TripEngine.refusalsBeforeFallback }

        init(leg: TripPlanLeg, run: RunKey?) {
            tracker = AnyRunTracker(TrackerKind.of(leg, run: run), mode: leg.mode)
            steady = SteadyTimes(precision: leg.mode == .bus || leg.mode == .replacementBus ? .seconds : .minutes, policy: .rider)
        }
    }

    struct UndoPoint: Sendable {
        let plan: PlannedTrip
        let legIndex: Int
        let memories: [LegMemory]
        let live: LegLive
    }

    // MARK: Start, resume

    init(_ request: TripStartRequest, now: Date) {
        plan = request.plan
        legIndex = 0
        memories = request.plan.legs.map { LegMemory(legID: $0.id, phase: .planned, run: $0.run) }
        let first = request.plan.legs.first
        live = first.map { LegLive(leg: $0, run: $0.run) } ?? LegLive(leg: Self.emptyLeg, run: nil)
        freshness = TripFreshness(kind: .loading, isNationalRail: first?.mode == .nationalRail)
        if request.alreadyOnBoard, !memories.isEmpty {
            memories[0].phase = .onBoard
            memories[0].userConfirmedBoarded = true
            memories[0].boardedAt = now
            memories[0].departure = first?.plannedDeparture
            // R86: an on-board start from the bus tracker or a board row (`legacyImOnThis`, `legacyTrack`) carries that row's
            // live prediction as its departure: while the run's own calls give no boarding time, it is shown as carried
            // (estimated), never as the timetable.
            // Not National Rail: its board rows carry the real timetable time as the planned departure, never a live one.
            if first?.plannedDeparture != nil, first?.mode != .nationalRail,
               request.plan.origin == .legacyImOnThis || request.plan.origin == .legacyTrack {
                live.departureWasLive = true
            }
        } else if !memories.isEmpty, first?.mode == .walking {
            memories[0].phase = .walking
        } else if !memories.isEmpty, first?.walkSeconds.map({ $0 <= 0 }) == true {
            // A walk of zero: already at the stop. A walk of nil is unknown, never "at the stop".
            memories[0].phase = .atStop
        }
    }

    init(resuming snap: TripSnapshot) {
        plan = snap.plan
        legIndex = snap.legIndex
        memories = snap.plan.legs.map { snap.memory(for: $0.id) ?? LegMemory(legID: $0.id, phase: .planned, run: $0.run) }
        arrivedAt = snap.arrivedAt
        let leg = snap.plan.legs.indices.contains(snap.legIndex) ? snap.plan.legs[snap.legIndex] : Self.emptyLeg
        let run = memories.indices.contains(snap.legIndex) ? memories[snap.legIndex].run : nil
        live = LegLive(leg: leg, run: run)
        // R76: the direction shown when the app was killed stays until the data says it afresh (a signed or worked-out one
        // is data, not a guess; only this leg's, only when the plan itself has none).
        if let last = snap.lastNow, last.legIndex == snap.legIndex, last.leg.id == leg.id, leg.direction?.isEmpty ?? true,
           let shown = last.leg.direction, !shown.isEmpty {
            live.carriedDirection = shown
        }
        if let last = snap.lastNow, last.legIndex == snap.legIndex, last.leg.id == leg.id,
           let basis = last.vehicle?.departs?.basis, basis == .live || basis == .carried {
            live.departureWasLive = true
        }
        freshnessLeg = snap.legIndex
        closed = memories.indices.contains(snap.legIndex) && memories[snap.legIndex].phase == .abandoned
        let nr = leg.mode == .nationalRail
        if let last = snap.lastNow {
            freshness = TripFreshness(kind: .stale, asOf: last.freshness.asOf ?? last.generatedAt, reasonCode: "resumed", isNationalRail: nr)
        } else {
            freshness = TripFreshness(kind: .loading, isNationalRail: nr)
        }
        // R46: on board, the stops the rider last saw are kept (carried, not live) until a fresh answer replaces them; an
        // offline answer after a relaunch (nothing cached) used to drop them all.
        if let last = snap.lastNow, last.phase.isRiding, last.legIndex == snap.legIndex, let stops = last.progress?.stops, !stops.isEmpty,
           memories.indices.contains(snap.legIndex), memories[snap.legIndex].phase.isRiding {
            var reading = RunReading()
            reading.stops = stops.map(\.carried)
            reading.basis = .carried
            live.reading = reading
            live.tracker.seed(stops, asOf: freshness.asOf)
        }
    }

    static let emptyLeg = TripPlanLeg(id: "", mode: .unknown, line: nil, board: StopRef(id: "", name: ""), alight: nil)

    /// A snapshot past its ghost expiry (or closed, or ended) is discarded at launch, never resumed.
    static func isExpired(_ snap: TripSnapshot, now: Date) -> Bool {
        guard snap.plan.legs.indices.contains(snap.legIndex) else { return true }
        let phase = snap.memory(for: snap.plan.legs[snap.legIndex].id)?.phase ?? .unknown
        if phase == .abandoned || phase == .ended { return true }
        if let a = snap.arrivedAt { return now > a.addingTimeInterval(TripSnapshot.ghostExpiry) }
        if phase == .arrived { return true }
        let cap = snap.savedAt.addingTimeInterval(maxUnknownLeg + TripSnapshot.ghostExpiry)
        if now > cap { return true }
        let expected = [snap.lastNow?.tripArrival?.best, snap.plan.legs.last?.plannedArrival].compactMap { $0 }.max()
        guard let expected else { return false }
        return now > max(expected, snap.savedAt).addingTimeInterval(TripSnapshot.ghostExpiry)
    }

    func snapshot(now: Date, lastNow: NowModel?) -> TripSnapshot {
        var legs = memories
        if legs.indices.contains(legIndex) { legs[legIndex].issues = currentIssues(now: now).map(\.kind) }
        return TripSnapshot(savedAt: now, plan: plan, legIndex: legIndex, legs: legs, lastNow: lastNow, arrivedAt: arrivedAt)
    }

    // MARK: Reading the state

    var hasLeg: Bool { plan.legs.indices.contains(legIndex) }
    var leg: TripPlanLeg {
        guard hasLeg else { return Self.emptyLeg }
        var l = plan.legs[legIndex]
        l.run = memory.run ?? l.run
        return l
    }
    var memory: LegMemory {
        memories.indices.contains(legIndex) ? memories[legIndex] : LegMemory(legID: "", phase: .unknown)
    }
    var phase: LegPhase { closed ? .abandoned : memory.phase }
    var isFinished: Bool { closed || memory.phase.isFinished || !hasLeg }
    var canUndo: Bool { undoPoint != nil }
    var nextLeg: TripPlanLeg? { plan.legs.indices.contains(legIndex + 1) ? plan.legs[legIndex + 1] : nil }

    // Change 168: the leg before this one (by plan order; its memory by the same index, as `memories` is plan order).
    var previousLeg: TripPlanLeg? { plan.legs.indices.contains(legIndex - 1) ? plan.legs[legIndex - 1] : nil }
    var previousMemory: LegMemory? { memories.indices.contains(legIndex - 1) ? memories[legIndex - 1] : nil }
    /// When the rider can be at this leg's boarding point: the previous leg's end plus this leg's walk (nil on leg 0,
    /// or when the previous leg's end is not known).
    var interchangeReadyAt: Date? {
        legIndex > 0 ? LegHandover.readyAt(previous: previousMemory, walk: leg.walkSeconds) : nil
    }

    private mutating func edit(_ change: (inout LegMemory) -> Void) {
        guard memories.indices.contains(legIndex) else { return }
        change(&memories[legIndex])
    }

    static func modes(_ leg: TripPlanLeg) -> String? {
        switch leg.mode {
        case .unknown, .walking: nil
        case .nationalRail: nil
        default: leg.mode.rawValue
        }
    }

    /// The run's own kind, except on board when its calls have only ever been refused (R53): then the ride is followed
    /// station by station from the arrivals ahead (the held path), never left blank, but only when the line gives a
    /// route to follow (review: National Rail has no line sequence; held with no route would end the ride on the held
    /// ride's 45-minute estimate).
    var trackerKind: TrackerKind {
        let own = ownTrackerKind
        guard own != .held, memory.phase.isRiding, live.runUnfollowable,
              HeldRunTracker.route(context(memory.boardedAt ?? .distantPast)) != nil else { return own }
        return .held
    }

    /// The kind the run itself is followed by (its key and mode), whatever the fallback: the ride's bounds come from it.
    var ownTrackerKind: TrackerKind { TrackerKind.of(leg, run: memory.run) }

    /// R53: on board, followed station by station because the run's own calls were only ever refused.
    var fellBack: Bool { trackerKind == .held && ownTrackerKind != .held }

    /// The station after the boarding stop, the way the leg goes (where a held DLR train is seen next).
    var nextStationID: String? {
        guard let seq = live.sequence, let b = seq.stations.firstIndex(where: { $0.id == leg.board.id }) else { return nil }
        var dir = 1
        if let alight = leg.alight, let a = seq.stations.firstIndex(where: { $0.id == alight.id }) { dir = a >= b ? 1 : -1 }
        let n = b + dir
        return seq.stations.indices.contains(n) ? seq.stations[n].id : nil
    }

    /// R62 (Change 138): with no sign word and no heading from the data (TfL signs no DLR platform), the 8-point bound
    /// worked out from the boarding stop to where the run goes on the line (the alighting stop, else its destination,
    /// else the end of the line its way), from the stations' coordinates. Never a sign word: the italic bound and the
    /// needle only (CLAUDE.md). nil when the line gives no route, a coordinate is missing or unreadable, or the two
    /// points are too close to say.
    var workedOutDirection: DirectionLabel? {
        // R70: with no alighting stop and a destination the line doesn't name ("Blackheath Village Or North Greenwich"),
        // the route is unresolved; on board, where the run's own calls go is the end of the ride, but only when the
        // calls themselves say which way it goes (`directionKnown`): with fewer than two indexed calls the tracker guesses
        // a way, and a guess is never shown as worked out (nor allowed to replace the direction the rider last saw).
        let callsEnd = memory.phase.isRiding && live.reading?.directionKnown == true ? live.reading?.stops.last?.id : nil
        // L2 C: a way that is only the bus sequence's own order (`preBoardBusWay`) never replaces the direction the rider
        // saw before a relaunch (R76): that one stays until the data says the way.
        if live.carriedDirection != nil, wayIsOnlyTheBusSequence { return nil }
        guard let seq = live.sequence,
              let endID = HeldRunTracker.route(context(memory.boardedAt ?? .distantPast))?.last?.id ?? callsEnd,
              endID != leg.board.id else { return nil }
        func point(_ lat: Double?, _ lon: Double?) -> Coordinate? {
            guard let lat, let lon, lat.isFinite, lon.isFinite, abs(lat) <= 90, abs(lon) <= 180, lat != 0 || lon != 0 else { return nil }
            return Coordinate(latitude: lat, longitude: lon)
        }
        let station = { (id: String) in seq.stations.first { $0.id == id } }
        guard let a = point(leg.board.latitude, leg.board.longitude) ?? station(leg.board.id).flatMap({ point($0.lat, $0.lon) }),
              let b = station(endID).flatMap({ point($0.lat, $0.lon) }) else { return nil }
        // Equirectangular metres: enough to refuse two points too close to give a direction.
        let dy = (b.latitude - a.latitude) * 111_320
        let dx = (b.longitude - a.longitude) * 111_320 * cos(a.latitude * .pi / 180)
        guard (dx * dx + dy * dy).squareRoot() >= Self.workedOutMinMetres else { return nil }
        let bearing = Heading.bearing(a, b)
        guard let heading = CompassPoint8.from(bearing: bearing) else { return nil }
        return DirectionLabel(sign: nil, heading: heading, basis: .endpoints, bearing: bearing)
    }

    /// L2 C: the leg's way comes from nothing but a bus sequence's own order (before boarding, `preBoardBusWay`).
    var wayIsOnlyTheBusSequence: Bool {
        guard let seq = live.sequence else { return false }
        let ctx = context(memory.boardedAt ?? .distantPast)
        var order: [String: Int] = [:]
        for (i, s) in seq.stations.enumerated() where order[s.id] == nil { order[s.id] = i }
        return VehicleRunTracker.legDirection(leg, sequence: seq, order: order, sign: ctx.sign ?? leg.direction?.sign) == nil
            && VehicleRunTracker.preBoardBusWay(leg, order: order, riding: ctx.riding) != nil
    }

    /// Closer than this, the boarding stop and the end of the ride give no direction worth showing.
    static let workedOutMinMetres: Double = 200

    // MARK: What to fetch

    func needs(now: Date) -> [TripNeed] {
        guard !isFinished else { return [] }
        let leg = leg, m = memory
        var out: [TripNeed] = []
        let modes = Self.modes(leg)
        // Change 168: a stop with no code (a planner leg that named none) is never asked for: "" names no stop.
        let coded = !leg.board.id.isEmpty
        if leg.mode != .walking, coded, let line = leg.line?.id, !line.isEmpty, live.sequence == nil, live.otherBranch == nil,
           leg.mode != .nationalRail, live.sequenceAskedAt.map({ now.timeIntervalSince($0) > 120 || now < $0 }) ?? true {
            out.append(.sequence(lineID: line, stationID: leg.board.id, towards: leg.towards))
        }
        if m.phase.isPreBoard, leg.mode != .walking {
            if coded { out.append(.boardArrivals(stationID: leg.board.id, modes: modes)) }
            // Change 168: a change station under two codes. While the plan's gives nothing usable, the other is asked too;
            // a leg with no code at all (never asked for) asks the other at once.
            if legIndex > 0, !coded || live.boardUnusable >= 1,
               let other = LegHandover.alternateBoardID(next: leg, previousAlight: previousLeg?.alight) {
                out.append(.altBoardArrivals(stationID: other, modes: modes))
            }
            if trackerKind == .held, m.phase == .atStop || m.phase == .boarding, let next = nextStationID {
                out.append(.nextStationArrivals(stationID: next, modes: modes))
            }
        }
        // The run's own calls whenever it is known: with an unknown walk the trip may sit in `.planned` right up to
        // the departure, and only the calls tell that the run has left, vanished or been cut short.
        // R53: chosen by where the run's calls come from (an Overground or Elizabeth RID is TfL's vehicle), and while
        // they have only ever been refused, asked again once a minute only.
        if let run = m.run, let v = run.vehicle, !fellBack || live.runRetryAt.map({ now >= $0 || now < $0.addingTimeInterval(-Self.runRetry) }) ?? true {
            switch TrackerKind.of(leg, run: run) {
            case .vehicle:
                // The broker filters a vehicle's calls by TfL's line NAME ("Elizabeth line"), which a line id
                // ("elizabeth") is not; a RID is unique on its own, so it is asked unfiltered.
                out.append(.vehicleCalls(vehicleID: v, line: run.kind == .darwinRID ? "" : VehicleLineFilter.name(runLine: run.line, leg: leg)))
            case .rail:
                // The broker finds the train on these stops' National Rail boards by station NAME (the ids named none),
                // trying the first three. Review (Change 134): on board, the stops still ahead from the last reading
                // (the boarding stop's board drops a train once it has left), the boarding stop as `passed`, as legacy
                // `JourneyView` does.
                let planned = [leg.board.name] + (leg.alight.map { [$0.name] } ?? [])
                // R162 review 4: a carried stop well past its time is not asked for (its board no longer lists the train),
                // except the first stop not yet passed, whatever its time (review 2 (2): a train held outside a station is
                // still approaching it).
                let notPassed = (live.reading?.stops ?? []).filter { $0.status != .passed && $0.status != .skipped }
                let longPast: (TripProgressStop) -> Bool = { s in
                    s.time?.basis == .carried && (s.time?.best.map { $0 < now.addingTimeInterval(-Self.carriedAskGrace) } ?? false)
                }
                var ahead = notPassed.enumerated().filter { $0.offset == 0 || !longPast($0.element) }.map(\.element.name)
                if let a = leg.alight?.name, !ahead.isEmpty, !ahead.contains(a) { ahead.append(a) }
                let riding = m.phase.isRiding
                var seen = Set<String>()
                let upcoming = (riding && !ahead.isEmpty ? ahead : planned).filter { !$0.isEmpty && seen.insert($0).inserted }
                out.append(.railCalls(rid: v, upcoming: Array(upcoming.prefix(8)), passed: riding ? [leg.board.name] : []))
            case .held: break
            }
        }
        // R45: a held (DLR) ride is followed station by station: the arrivals at the next station and the one after.
        if m.phase.isRiding, trackerKind == .held {
            for id in live.tracker.watch(context(now)) { out.append(.rideArrivals(stationID: id, modes: modes)) }
        }
        if m.phase.isRiding, live.connectionAtRisk, let next = nextLeg, !next.board.id.isEmpty {
            out.append(.connectionArrivals(stationID: next.board.id, modes: Self.modes(next)))
        }
        return out
    }

    // MARK: Taking in a poll

    mutating func ingest(_ o: TripObservation, rider: RiderContext) {
        guard !isFinished else { return }
        var o = o
        // Every non-bus leg places calls on the shipped network (v4 read the global for all of them, not only National Rail).
        live.railNetwork = o.railNetwork
        absorbRailEvidence(o)
        if memory.phase.isPreBoard, legIndex > 0 { useOtherCode(&o) }
        let now = o.now
        let before = (legIndex, memory.phase)
        if let s = o.sequence {
            live.sequenceAskedAt = now
            if let raw = s.value, !raw.stations.isEmpty {
                // L2 B: a hub and its station listed side by side (West Ham `HUBWEH` + `940GZZLUWHM`) are one stop: one row,
                // never both passed and next. The leg's own ids are kept; the vehicles' calls at the other id are renamed to
                // it by `VehicleRunTracker.sameStationIds` (the place is no longer ambiguous).
                var seq = raw.collapsingHubDuplicates(keep: Set([leg.board.id, leg.alight?.id, memory.run?.stopFollowingAt].compactMap { $0 })).sequence
                // L2 F1: a hub board the line lists only under its station's id boards there.
                if let named = CallRoute.aliasingHubBoard(seq, board: leg.board) { seq = named }
                if live.sequenceFromCalls {
                    // The route from the calls stands (the tracker's places are on it).
                    if !CallRoute.names(seq, board: leg.board) { live.otherBranch = seq }
                } else if CallRoute.names(seq, board: leg.board) || !CallRoute.mayBuild(leg) {
                    live.sequence = seq
                    live.otherBranch = nil
                    reconcileAlight(seq)
                } else {
                    // L2 F1: another branch (London Bridge on the Charing Cross branch's sequence) is never the leg's route.
                    live.sequence = nil
                    live.otherBranch = seq
                }
            }
        }
        adoptCallRoute(o)
        if rider.quality == .usable { lastUsableFix = now }
        if memory.phase.isPreBoard, let d = RiderFixGate.distance(from: rider.fix, quality: rider.quality, to: leg.board),
           d <= Self.atStopRadius {
            live.nearStopAt = max(live.nearStopAt ?? .distantPast, rider.fix?.timestamp ?? now)
        }
        noteRunCalls(o, now: now)
        // One phase's rules per poll: a run that leaves on this poll is read on board from the next poll (a
        // tracker never takes the same answer twice).
        if memory.phase.isPreBoard {
            preBoard(o, rider: rider, now: now)
        } else if memory.phase.isRiding {
            riding(o, rider: rider, now: now)
        }
        updateFreshness(o, rider: rider, now: now)
        if before != (legIndex, memory.phase) { undoPoint = nil }
    }

    /// L2 F1: with the line's sequence on another branch, the leg's route from its run's calls (`CallRoute.build`), once
    /// they can say it; after that, only longer (stops a later answer lists beyond its end). Before it, the tracker had no
    /// sequence and so learnt no places on one: nothing it holds is on a sequence that changes under it.
    private mutating func adoptCallRoute(_ o: TripObservation) {
        guard hasLeg, live.otherBranch != nil || live.sequenceFromCalls, ownTrackerKind == .vehicle,
              let calls = o.vehicleCalls?.value, !calls.isEmpty else { return }
        if live.sequenceFromCalls {
            if let seq = live.sequence, let longer = CallRoute.extending(seq, with: calls, bus: CallRoute.isBus(leg), network: live.railNetwork) {
                live.sequence = longer
            }
            return
        }
        guard live.sequence == nil,
              let route = CallRoute.build(line: live.otherBranch, calls: calls, leg: leg, departure: memory.departure ?? leg.plannedDeparture,
                                          riding: memory.phase.isRiding, network: live.railNetwork) else { return }
        live.sequence = route
        live.sequenceFromCalls = true
        reconcileAlight(route)
    }

    /// Review of #504: a route built from one run's calls is that run's alone. When the trip moves to another run (or
    /// forgets it), the route goes with it (the other branch's sequence stays) and is built again from the next run's
    /// calls; the tracker and its reading, whose places were on the old route, start afresh. A route from the line's own
    /// sequence is the line's and stays.
    private mutating func dropCallRoute() {
        guard live.sequenceFromCalls else { return }
        live.sequence = nil
        live.sequenceFromCalls = false
        live.tracker = AnyRunTracker(ownTrackerKind, mode: leg.mode)
        live.reading = nil
    }

    /// R108 (Change 163): the alighting stop a board-row trip was given (`TripBridge`) is a place the app knew (the
    /// one-off trip, the commute, the planned journey), not necessarily this line's own stop id, nor checked against the
    /// way this run goes (a tube station's id is the same both ways). Once the line is fetched it becomes the run's own
    /// stop: by id, else by name (the nearest to the given place when the name is on the line twice), and only AFTER the
    /// boarding stop the way the run goes and no further than its front display (a short-working's end, R49).
    /// The way comes from the run's front display or the sign word alone, never from the stop being checked (review:
    /// the westbound Jubilee was followed backwards to an eastbound commute's stop); a bus's sequence is one-way.
    /// A stop behind the rider, beyond the run's end, or (board-row trips) not on the run at all, is dropped to nil
    /// ("alighting stop unknown"): a stop the tracker can never reach would keep the trip on board. A planned trip whose
    /// stop isn't on this line keeps it (the planner's own stops), as does one whose way nothing else can tell.
    private mutating func reconcileAlight(_ seq: LineSequence) {
        guard hasLeg, let alight = plan.legs[legIndex].alight else { return }
        let leg = plan.legs[legIndex]
        let stations = seq.stations
        let legacy = plan.origin == .legacyTrack || plan.origin == .legacyImOnThis
        guard let board = stations.firstIndex(where: { $0.id == leg.board.id })
                ?? stations.firstIndex(where: { TripPlan.placeKey($0.name) == TripPlan.placeKey(leg.board.name) }) else {
            if legacy { plan.legs[legIndex].alight = nil }
            return
        }
        var unchecked = leg
        unchecked.alight = nil
        unchecked.board.id = stations[board].id
        var order: [String: Int] = [:]
        for (i, s) in stations.enumerated() where order[s.id] == nil { order[s.id] = i }
        var way = leg.mode == .bus ? 1 : VehicleRunTracker.legDirection(unchecked, sequence: seq, order: order, sign: leg.direction?.sign)
        let place = Station(id: alight.id, name: alight.name, lat: alight.latitude, lon: alight.longitude)
        // R151 (Change 176): a loop line lists its end twice (the Circle's Edgware Road, 9 and 36). From Aldgate (18) the
        // front display's name is on both sides, the sign ("Eastbound") says nothing there, and the nearer name (9, back)
        // is a guess that was wrong: the train goes on via Tower Hill. A guess never drops the rider's stop: the way is
        // the side whose run reaches the stop before its own end; on both sides or neither, the way is unknown.
        if leg.mode != .bus, way != nil, VehicleRunTracker.wayIsNearerNameGuess(unchecked, sequence: seq, sign: leg.direction?.sign) {
            let sides = [1, -1].filter { d in
                guard let end = VehicleRunTracker.towardsIndex(unchecked, sequence: seq, dir: d) else { return false }
                return AlightResolver.match(place, in: stations, among: Array(stride(from: board + d, through: end, by: d))) != nil
            }
            way = sides.count == 1 ? sides[0] : nil
        }
        guard let way else {
            if legacy { plan.legs[legIndex].alight = nil }
            return
        }
        let end = VehicleRunTracker.towardsIndex(unchecked, sequence: seq, dir: way) ?? (way > 0 ? stations.count - 1 : 0)
        let among = Array(stride(from: board + way, through: end, by: way))
        let next: StopRef?
        if let i = AlightResolver.match(place, in: stations, among: among) {
            let s = stations[i]
            next = StopRef(id: s.id, name: s.name, point: alight.point, pointKind: alight.pointKind, side: alight.side,
                           latitude: s.lat ?? alight.latitude, longitude: s.lon ?? alight.longitude)
        } else if legacy || stations.contains(where: { $0.id == alight.id }) {
            next = nil
        } else {
            return
        }
        if next != alight { plan.legs[legIndex].alight = next }
    }

    /// Change 168: a handed-over leg whose boarding code gave nothing usable (refused, or no row on its line) takes the
    /// answer from the change station's other code when that one has the leg's rows; the answer used is the one whose
    /// freshness is shown. An offline answer counts neither way (the other code would be offline too).
    private mutating func useOtherCode(_ o: inout TripObservation) {
        func usable(_ r: FetchResult<[Departure]>?) -> Bool {
            guard let rows = r?.value else { return false }
            return !RunMatcher.candidates(rows, leg: leg, run: memory.run).isEmpty
        }
        if usable(o.boardArrivals) {
            live.boardUnusable = 0
            return
        }
        if let b = o.boardArrivals {
            if case .offline = b {} else { live.boardUnusable += 1 }
        }
        if usable(o.altBoardArrivals) { o.boardArrivals = o.altBoardArrivals }
    }

    /// R53: whether the run's own calls answered. Refused answers count (offline is no answer); any answer, fresh or
    /// from the cache, means the run can be followed by them.
    /// Review (Change 134): a provider that could not be reached (5xx, timeout, rate limit, transport) is no answer
    /// either: a TfL blip after a relaunch must not swap a resumed ride's tracker (and its saved stops) for a guess.
    private mutating func noteRunCalls(_ o: TripObservation, now: Date) {
        func answered<T>(_ r: FetchResult<T>?) -> Bool? {
            switch r {
            case .fresh?, .stale?: true
            case .refused(let why)?: TripFreshness.unreachableReasons.contains(why.code) ? nil : false
            case .offline?, nil: nil
            }
        }
        let result: Bool?
        switch TrackerKind.of(leg, run: memory.run) {
        case .vehicle: result = answered(o.vehicleCalls)
        case .rail: result = answered(o.railCalls)
        case .held: result = nil
        }
        switch result {
        case true?:
            live.runAnswered = true
            live.runRefusals = 0
            live.runRetryAt = nil
        case false?:
            live.runRefusals += 1
            live.runRetryAt = now.addingTimeInterval(Self.runRetry)
        case nil:
            break
        }
    }

    // MARK: National Rail evidence (R254, Change 204)

    /// Listed trains whose calls are asked per poll, and how soon a refused one is asked again.
    static let railCandidateAsksPerPoll = 3
    static let railCandidateRetry: TimeInterval = 60
    /// Trains remembered per leg (a long wait on a busy board), after which the memory starts again.
    static let railCallsKept = 40

    var railEvidence: RunMatcher.RailEvidence {
        RunMatcher.RailEvidence(callsByRID: live.railCalls, termini: live.railTermini, servingByRID: live.railServing)
    }

    /// Review 1 (B1): what is known of the next leg's trains, for the missed-connection offer (cancel-aware calls).
    var nextRailEvidence: RunMatcher.RailEvidence {
        RunMatcher.RailEvidence(callsByRID: live.nextRailServing, termini: live.railTermini, servingByRID: live.nextRailServing)
    }

    /// R254: the National Rail trains on this poll's board whose calls the leg needs before one can be its run (no run
    /// yet, or one held with no RID): the leg's line, a RID, not long gone, calls not yet known and not refused in the
    /// last `railCandidateRetry`; at most `railCandidateAsksPerPoll`, nearest the later of the plan's time and now (after
    /// a late first leg the reachable trains are the later ones). None for any other mode, on board, or with no
    /// alighting stop (nothing for the calls to be checked against).
    /// With a run keyed by its RID, before boarding: the trains listed after it, nearest first, for its alternatives.
    func railCandidateAsks(_ o: TripObservation) -> [RailCandidateAsk] {
        guard !isFinished else { return [] }
        let now = o.now
        // This leg, before it has a run: the trains on its board. Review 1 (B1): on board with the connection at risk, the
        // next leg's trains on its board (`connectionArrivals`), for the missed-connection offer.
        if RunMatcher.isRail(leg), memory.phase.isPreBoard, leg.alight != nil {
            let rows = (o.boardArrivals?.value ?? []) + (o.altBoardArrivals?.value ?? [])
            if memory.run?.isHeld ?? true {
                return asks(for: leg, rows: rows, known: live.railCalls, anchor: max(leg.plannedDeparture ?? now, now), now: now)
            }
            // Review of #403 (finding 1): with a keyed run, the trains after it, so a ghost, a missed or a gone train has a
            // next one known by its calls (`RunMatcher.isRailAlternative` takes none on its direction alone).
            guard let dep = memory.departure ?? leg.plannedDeparture, dep.isFiniteInstant else { return [] }
            let after = max(dep.addingTimeInterval(30), now)
            return asks(for: leg, rows: rows.filter { RunMatcher.time($0).map { $0 > after } ?? false }, known: live.railCalls,
                        anchor: after, now: now)
        }
        if memory.phase.isRiding, live.connectionAtRisk, let next = nextLeg, RunMatcher.isRail(next), next.alight != nil,
           let rows = o.connectionArrivals?.value {
            return asks(for: next, rows: rows, known: live.nextRailServing, anchor: max(next.plannedDeparture ?? now, now), now: now)
        }
        return []
    }

    private func asks(for leg: TripPlanLeg, rows: [Departure], known: [String: [String]], anchor: Date, now: Date) -> [RailCandidateAsk] {
        var seen = Set<String>()
        let picks = RunMatcher.onLine(rows, leg: leg, run: nil).compactMap { r -> (rid: String, at: Date)? in
            guard let rid = RunMatcher.rid(r), let t = RunMatcher.time(r), t >= now.addingTimeInterval(-60),
                  known[rid] == nil, seen.insert(rid).inserted else { return nil }
            if let asked = live.railCallsAskedAt[rid], now >= asked, now < asked.addingTimeInterval(Self.railCandidateRetry) { return nil }
            return (rid, t)
        }
        .sorted { abs($0.at.timeIntervalSince(anchor)) < abs($1.at.timeIntervalSince(anchor)) }
        .prefix(Self.railCandidateAsksPerPoll)
        var stops: [String] = []
        for s in [leg.board.name, leg.alight?.name ?? ""] where !s.isEmpty && !stops.contains(s) { stops.append(s) }
        return picks.map { RailCandidateAsk(rid: $0.rid, upcoming: stops) }
    }

    /// R254: the poll's Darwin answers (the listed trains', the run's own) kept as identity calls by RID; the placed
    /// termini taken as they now are. National Rail legs only.
    private mutating func absorbRailEvidence(_ o: TripObservation) {
        let next = nextLeg.flatMap { RunMatcher.isRail($0) ? $0 : nil }
        guard RunMatcher.isRail(leg) || next != nil else { return }
        live.railTermini = o.railTermini
        if live.railCalls.count > Self.railCallsKept { live.railCalls = [:]; live.railServing = [:] }
        if live.nextRailServing.count > Self.railCallsKept { live.nextRailServing = [:] }
        if live.railCallsAskedAt.count > Self.railCallsKept { live.railCallsAskedAt = [:] }
        func keep(_ rid: String, _ calls: [RailCall]) {
            if RunMatcher.isRail(leg) {
                if let after = RunMatcher.identityCalls(calls, leg: leg) { live.railCalls[rid] = after }
                if let serving = RunMatcher.servingCalls(calls, leg: leg) { live.railServing[rid] = serving }
            }
            if let next, let serving = RunMatcher.servingCalls(calls, leg: next) { live.nextRailServing[rid] = serving }
        }
        for (rid, answer) in o.candidateRailCalls {
            live.railCallsAskedAt[rid] = o.now
            if let calls = answer.value { keep(rid, calls) }
        }
        if RunMatcher.isRail(leg), let run = memory.run, run.kind == .darwinRID, let rid = run.vehicle, let calls = o.railCalls?.value {
            keep(rid, calls)
        }
    }

    /// Change 266: internal so the one output (`TripNowBuilder.shownStops`) reads the leg's route the trackers read.
    func context(_ now: Date) -> RunContext {
        RunContext(now: now, leg: leg, run: memory.run, sequence: live.sequence, departure: memory.departure ?? leg.plannedDeparture,
                   sign: Placeholder.direction(live.row?.direction) ?? leg.direction?.sign, riding: memory.phase.isRiding,
                   leftAt: live.leftAt, leftAtLive: live.leftAtLive)
    }

    // MARK: Before boarding

    private mutating func preBoard(_ o: TripObservation, rider: RiderContext, now: Date) {
        var matchedThisPoll = false
        var freshBoard = false
        reviveGhost(o, rider: rider, now: now)
        if let arrivals = o.boardArrivals, let rows = arrivals.value {
            freshBoard = arrivals.isFresh
            let near = memory.departure ?? leg.plannedDeparture
            let notBefore = now.addingTimeInterval(remainingWalk(now: now, rider: rider) - 30)
            var found = RunMatcher.find(rows, leg: leg, run: memory.run, near: memory.run == nil ? nil : near, notBefore: notBefore,
                                        rail: railEvidence)
            if memory.phase == .interchange { found = reachable(found, rows: rows, now: now, rider: rider) }
            // A held train still listed well past its own time is TfL lagging: it counts as gone.
            let lagging = trackerKind == .held && freshBoard
                && (found.flatMap(RunMatcher.time).map { $0 < now.addingTimeInterval(-Self.goneAfterTime) } ?? false)
            if let row = found, !lagging {
                adopt(row, rows: rows, listedAt: arrivals.asOf, now: now)
                matchedThisPoll = true
                if freshBoard { live.runSeenAt = now }
            } else if freshBoard, memory.run != nil || live.row != nil {
                live.absent += 1
            }
            live.alternatives = RunMatcher.alternatives(rows, leg: leg, run: memory.run, after: memory.departure ?? now, rail: railEvidence)
        }

        // A held train is seen at the next station.
        if trackerKind == .held, let dep = memory.departure, let rows = o.nextStationArrivals?.value {
            let seen = RunMatcher.candidates(rows, leg: leg, run: memory.run).contains { r in
                RunMatcher.time(r).map { $0 >= dep.addingTimeInterval(30) && $0 <= dep.addingTimeInterval(420) } ?? false
            }
            if seen { live.seenAtNext = true }
        }

        // The run's own calls (bus, tube, rail by RID).
        var reading: RunReading?
        switch trackerKind {
        case .vehicle: if let vc = o.vehicleCalls { reading = live.tracker.read(.vehicle(vc), context(now)) }
        case .rail: if let rc = o.railCalls { reading = live.tracker.read(.rail(rc), context(now)) }
        case .held: break
        }
        if let r = reading {
            live.reading = r
            if r.boardingTime != nil, o.vehicleCalls?.isFresh == true || o.railCalls?.isFresh == true { live.runSeenAt = now }
            // R35: with the way unknown (no alighting stop, sign word or towards), the run's calls may be a pass the other way
            // (tube stations share one id both ways): their time at the boarding stop is never the departure.
            if !matchedThisPoll, r.directionKnown, let t = r.boardingTime {
                let shown = live.steady.update(["run": t])["run"] ?? t
                edit { $0.departure = shown; if $0.firstSeen == nil { $0.firstSeen = shown } }; live.departureWasLive = true
            }
            if let p = r.boardingPlatform { notePlatform(p, now: now) }
            if r.cancelled { live.cancelled = true; markSince(.cancelled, now) }
            if leg.alight != nil {
                if let e = r.endsBefore { live.curtailedAt = e; markSince(.curtailed, now) } else if live.curtailedAt != nil, o.vehicleCalls?.isFresh == true || o.railCalls?.isFresh == true { live.curtailedAt = nil }
                if r.skipsAlight { live.skips = true; markSince(.skipsYourStop, now) }
            }
        }

        // Has the run left the boarding stop, or vanished?
        let dep = memory.departure ?? leg.plannedDeparture
        var leftAt: Date?
        var vanished = false
        if let asked = live.asked, now > (live.since[.didYouBoard] ?? asked).addingTimeInterval(Self.askExpiry) {
            // Unanswered for 15 minutes: the app can't know, so the trip ends ("Trip ended"): no pill, no polling,
            // no location. Neither "on board" nor "missed" is claimed.
            live.asked = nil
            live.since[.didYouBoard] = nil
            edit { $0.phase = .ended }
            arrivedAt = now
            return
        }
        if let asked = live.asked {
            // Asked "Did you get on?": the answer comes from the rider, or from a fix at the stop well after it left.
            if let d = RiderFixGate.distance(from: rider.fix, quality: rider.quality, to: leg.board), d <= Self.atStopRadius,
               let fixAt = rider.fix?.timestamp, fixAt > asked.addingTimeInterval(60) {
                live.asked = nil
                live.since[.didYouBoard] = nil
                missed()
                advancePreBoard(now: now, rider: rider)
            }
            return
        }
        if memory.run != nil || live.row != nil {
            switch trackerKind {
            case .vehicle, .rail:
                if trackerKind == .vehicle, o.vehicleCalls?.isFresh == true {
                    live.vanishedStreak = reading?.vanished == true && (live.absent >= 1 || !matchedThisPoll) ? live.vanishedStreak + 1 : 0
                }
                if reading?.leftBoarding == true { leftAt = reading?.leftAt ?? dep ?? now }
                else if trackerKind == .vehicle, live.vanishedStreak >= 2 {
                    // R205 (Change 198): empty answers are no data, not a bus that didn't show. Well before its last
                    // estimate the bus stays the rider's, its time carried with its age ("Lost track of this bus since
                    // 09:44"); from `ghostLead` before it (or with no time at all) it is a ghost, as before.
                    if let d = dep, now < d.addingTimeInterval(-Self.ghostLead) {
                        if live.lostSince == nil { live.lostSince = live.runSeenAt ?? now }
                    } else {
                        vanished = true
                    }
                }
                else if trackerKind == .vehicle, reading?.directionKnown == false, live.absent >= 2, let d = dep,
                        now > d.addingTimeInterval(DepartureTiming.leftGrace) {
                    // Direction unknown: the run's row gone from a fresh board twice, after its time, is "left".
                    leftAt = d
                }
                else if reading == nil, live.absent >= 2, let d = dep {
                    // No calls to ask (refused): gone from a fresh board twice, past its time = left; before = vanished.
                    if now > d.addingTimeInterval(DepartureTiming.leftGrace) { leftAt = d } else if now < d.addingTimeInterval(-30) { vanished = true }
                }
            case .held:
                if let d = dep, live.absent >= 2 {
                    if live.seenAtNext { leftAt = d }
                    else if live.absent >= 3, now > d.addingTimeInterval(120) { leftAt = d }
                    else if now < d.addingTimeInterval(-30) { vanished = true }
                }
            }
        }
        // R205: seen again (or no longer an empty streak): not lost.
        if live.vanishedStreak < 2 || reading?.boardingTime != nil || matchedThisPoll { live.lostSince = nil }
        if let t = leftAt {
            live.lostSince = nil
            runLeft(at: t, now: now, rider: rider)
            return
        }
        if vanished { ghost(now: now) }
        let seenLive = (matchedThisPoll && freshBoard)
            || (reading?.boardingTime != nil && (o.vehicleCalls?.isFresh == true || o.railCalls?.isFresh == true))
        if departureGone(seenLive: seenLive, rider: rider, now: now) { return }
        advancePreBoard(now: now, rider: rider)
    }

    /// R229 (L0): a departure the trip can no longer stand behind. A run gone from the data with nothing in its place (a
    /// ghost with no next, once "didn't show" has been said), or a departure `goneAfterDeparture` past with nothing live
    /// saying it is still to come (offline, TfL lost it): "Board now" or "486 in 0 min" for it was shown for good. At the
    /// stop the rider is not on it (the next run is the plan, or the trip ends with none); elsewhere, or with no fix,
    /// nothing says either way and they are asked, as for a run seen leaving ("Did you get on the 08:13?"), which ends
    /// the trip if unanswered. True when the trip ended or the rider was asked (this poll's phase rules are done).
    private mutating func departureGone(seenLive: Bool, rider: RiderContext, now: Date) -> Bool {
        guard !seenLive, live.asked == nil else { return false }
        if let g = live.ghost, now.timeIntervalSince(g.at) < Self.ghostShown, now >= g.at.addingTimeInterval(-60) { return false }
        if live.ghost != nil, memory.departure == nil, memory.run?.isHeld ?? true {
            endUnboarded(now: now)
            return true
        }
        guard let dep = memory.departure ?? leg.plannedDeparture, dep.isFiniteInstant,
              now > dep.addingTimeInterval(Self.goneAfterDeparture) else { return false }
        if let d = RiderFixGate.distance(from: rider.fix, quality: rider.quality, to: leg.board), d <= Self.atStopRadius {
            // Review of #343: only an alternative not itself gone, each used once (the board refused or offline leaves
            // `alternatives` as last computed: the first one, taken again, was "Board now" for a bus long gone).
            let cutoff = now.addingTimeInterval(-Self.goneAfterDeparture)
            if let i = live.alternatives.firstIndex(where: { RunMatcher.time($0).map { $0 > cutoff } ?? false }) {
                let alt = live.alternatives[i]
                live.alternatives.removeFirst(i + 1)
                retarget(to: alt, keepFirstSeen: true)
                return false
            }
            live.alternatives = []
            endUnboarded(now: now)
            return true
        }
        live.asked = dep
        live.askDeclined = false
        live.since[.didYouBoard] = now
        if memory.phase.rank < LegPhase.atStop.rank { edit { $0.phase = .atStop } }
        return true
    }

    /// Nothing left to board and nothing says the rider got on: the trip ends ("Trip ended"), neither on board nor missed
    /// claimed (as an unanswered "Did you get on?").
    private mutating func endUnboarded(now: Date) {
        live.asked = nil
        live.since[.didYouBoard] = nil
        edit { $0.phase = .ended }
        arrivedAt = now
    }

    /// Seconds of walk still ahead (0 at the stop, or with no walk). Change 168: on the way to a change, counted from when
    /// the rider got off the previous leg (`LegHandover.remainingWalk`), not afresh on every poll (the 08:28 was skipped
    /// for the 08:33 by a rider 4 minutes into a 5-minute walk), and never longer than the walk (a clock moved back).
    private func remainingWalk(now: Date, rider: RiderContext) -> TimeInterval {
        switch memory.phase {
        case .atStop, .boarding: return 0
        default:
            if let d = RiderFixGate.distance(from: rider.fix, quality: rider.quality, to: leg.board), d <= Self.atStopRadius { return 0 }
            if memory.phase == .interchange {
                return LegHandover.remainingWalk(readyAt: interchangeReadyAt, walk: leg.walkSeconds, now: now)
            }
            return leg.walkSeconds ?? 0
        }
    }

    /// Change 168 (missed connection at the change): on the way to the next leg, a run that leaves before the rider can
    /// be at the stop is not theirs. The first reachable one on the line becomes the plan (it is reality, not a
    /// proposal: the planned one is gone for this rider), and the planned time stays as the "was" ("Now 08:29, was
    /// 08:24"). A run already matched whose row has gone and whose time is out of reach is dropped the same way (a clock
    /// that jumped forward). A rider at the stop (a usable fix) is never out of reach.
    private mutating func reachable(_ found: Departure?, rows: [Departure], now: Date, rider: RiderContext) -> Departure? {
        let readyBy = now.addingTimeInterval(remainingWalk(now: now, rider: rider))
        let was = memory.departure ?? leg.plannedDeparture
        let time = found.flatMap(RunMatcher.time) ?? (found == nil && memory.run != nil ? memory.departure : nil)
        guard let t = time, !LegHandover.isReachable(t, readyBy: readyBy) else {
            // First match on the way: if the plan's own departure is out of reach, it is the "was".
            if let found, memory.run == nil, memory.firstSeen == nil, let planned = leg.plannedDeparture,
               let ft = RunMatcher.time(found), !LegHandover.isReachable(planned, readyBy: readyBy),
               abs(ft.timeIntervalSince(planned)) >= Self.moveThreshold {
                edit { $0.firstSeen = planned }
            }
            return found
        }
        let next = RunMatcher.find(rows, leg: leg, run: nil, near: nil, notBefore: readyBy.addingTimeInterval(-LegHandover.reachSlack),
                                   rail: railEvidence)
        guard let next else {
            // Nothing reachable listed: the gone run is forgotten (its time is never shown as the rider's).
            if memory.run?.isHeld == false || memory.departure != nil { forgetRun() }
            return nil
        }
        retarget(to: next, keepFirstSeen: true)
        if memory.firstSeen == nil, let was { edit { $0.firstSeen = was } }
        return next
    }

    private mutating func adopt(_ row: Departure, rows: [Departure], listedAt: Date?, now: Date) {
        let leg = leg
        let key = RunMatcher.key(for: row, leg: leg, rows: rows)
        let plannedTerminus = plan.legs[legIndex].run?.stopFollowingAt
        edit { m in
            if var run = m.run, !run.isHeld, key.isSameRun(run) || RunMatcher.isRun(row, run: run, leg: leg, rows: rows) {
                for l in key.alsoLines where !run.alsoLines.contains(where: { RunMatcher.norm($0) == RunMatcher.norm(l) }) && RunMatcher.norm(l) != RunMatcher.norm(run.line) {
                    run.alsoLines.append(l)
                }
                m.run = run
            } else if m.run == nil || (m.run?.isHeld == true && !key.isHeld) {
                var learnt = key
                if learnt.stopFollowingAt == nil { learnt.stopFollowingAt = m.run?.stopFollowingAt ?? plannedTerminus }
                m.run = learnt
            }
        }
        if live.tracker.kind != trackerKind { live.tracker = AnyRunTracker(trackerKind, mode: leg.mode) }
        live.row = row
        live.departureWasLive = true  // a live board row: if it drops, the last estimate is carried, not the timetable
        live.rowListedAt = listedAt
        live.absent = 0
        let expected = DepartureFormatting.date(fromISO8601: row.expectedAt)
        let scheduled = DepartureFormatting.date(fromISO8601: row.scheduledAt)
        let timing = row.timing(now: now, lastExpected: memory.lastExpected, listedAt: listedAt)
        live.timing = timing
        if DepartureTiming.isRealEstimate(expected: expected, scheduled: scheduled, isDelayed: row.statusIsDelayed), let expected {
            edit { $0.lastExpected = expected }
        }
        switch timing {
        case .due(let when), .left(let when):
            let shown = live.steady.update(["run": when])["run"] ?? when
            edit { $0.departure = shown; if $0.firstSeen == nil { $0.firstSeen = shown } }; live.departureWasLive = true
        case .delayed(let last):
            edit { $0.departure = last ?? $0.departure ?? scheduled }
            markSince(.delayed, now)
        case .cancelled, .unknown:
            break
        }
        if let p = Placeholder.platform(row.platform) { notePlatform(p, now: now) }
        if row.statusIsCancelled { live.cancelled = true; markSince(.cancelled, now) } else { live.cancelled = false }
    }

    private mutating func notePlatform(_ p: String, now: Date) {
        let old = memory.platform
        if let old, RunMatcher.norm(old) != RunMatcher.norm(p) {
            edit { $0.wasPlatform = old; $0.platform = p }
            live.since[.platformChange] = now
        } else {
            edit { $0.platform = p }
        }
    }

    private mutating func markSince(_ kind: TripIssueKind, _ now: Date) {
        if live.since[kind] == nil { live.since[kind] = now }
    }

    /// The run left the boarding stop. At the stop (or with no fix saying otherwise): the rider is on it. A usable
    /// fix far from the stop: they are not, and the next run on the same line becomes the plan.
    /// The run left the boarding stop. On board only with evidence (review 14 Oct): a usable fix at the stop shortly
    /// before (or now). A usable fix far away: missed, the next run is the plan. Nothing either way (location off, a
    /// stale or coarse fix, a still phone at home): ask "Did you get on the 08:13?", never assume.
    private mutating func runLeft(at t: Date, now: Date, rider: RiderContext) {
        let distance = RiderFixGate.distance(from: rider.fix, quality: rider.quality, to: leg.board)
        if let d = distance, d > Self.missedRadius {
            missed()
            advancePreBoard(now: now, rider: rider)
        } else if (live.nearStopAt.map { $0 >= t.addingTimeInterval(-Self.boardEvidenceWindow) } ?? false)
                    || (distance.map { $0 <= Self.atStopRadius } ?? false) {
            edit { $0.phase = .onBoard; $0.boardedAt = t }
            live.leftAt = t
            clearPreBoardIssues()
        } else {
            live.asked = memory.departure ?? t
            live.askDeclined = false
            live.since[.didYouBoard] = now
            // "I'm on" is offered from the stop: the question is asked there (no claim the rider is on board).
            if memory.phase.rank < LegPhase.atStop.rank { edit { $0.phase = .atStop } }
        }
    }

    private mutating func clearPreBoardIssues() {
        for k in [TripIssueKind.platformChange, .earlier, .later, .ghost, .delayed, .cancelled] { live.since[k] = nil }
        live.ghost = nil
        live.cancelled = false
        live.asked = nil
        live.since[.didYouBoard] = nil
        edit { $0.wasPlatform = nil }
    }

    /// Gone without the rider: the next on the same line (the "was" time stays, so "Now 08:21, was 08:13" says so).
    private mutating func missed() {
        if let alt = live.alternatives.first { retarget(to: alt, keepFirstSeen: true) } else { forgetRun() }
    }

    /// Defect V (JB 26 Oct): the rider asked for the next approaching vehicle on the same line (the coming one showed past the
    /// stop). The next listed run becomes the trip's; with none listed nothing changes. True when the trip moved to it.
    /// Tests only: the runs listed after this one (the board's answer sets them in the app).
    mutating func listAlternativesForTests(_ rows: [Departure]) { live.alternatives = rows }

    @discardableResult
    mutating func takeNextApproaching(now: Date) -> Bool {
        // Before boarding only; and only a run not itself gone (a stale list's first entry was "Board now" for a bus long gone).
        guard !isFinished, memory.phase.isPreBoard else { return false }
        // Still to come: one due minutes ago is itself past the stop (it would bring the pop-up straight back).
        let cutoff = now.addingTimeInterval(-30)
        guard let i = live.alternatives.firstIndex(where: { RunMatcher.time($0).map { $0 > cutoff } ?? false }) else { return false }
        let alt = live.alternatives[i]
        live.alternatives.removeFirst(i + 1)
        retarget(to: alt, keepFirstSeen: true)
        return true
    }

    private mutating func ghost(now: Date) {
        let was = memory.departure ?? leg.plannedDeparture ?? now
        let next = live.alternatives.first
        live.ghost = LegLive.Ghost(time: was, next: next.flatMap(RunMatcher.time), at: now, run: memory.run)
        live.since[.ghost] = now
        if let next { retarget(to: next, keepFirstSeen: false) } else { forgetRun() }
    }

    /// R205 (Change 198): a ghost whose own vehicle is listed again at the boarding stop (so the stop is still ahead of
    /// it), at a time the rider can make, is the rider's bus again, even late, after its old time: TfL had lost it, it
    /// hadn't gone. Decided by that fresh listing, never by the old estimate. Only while the ghost is on screen.
    private mutating func reviveGhost(_ o: TripObservation, rider: RiderContext, now: Date) {
        guard let g = live.ghost, let lost = g.run, !lost.isHeld, now.timeIntervalSince(g.at) < Self.ghostShown,
              let arrivals = o.boardArrivals, arrivals.isFresh, let rows = arrivals.value else { return }
        let notBefore = now.addingTimeInterval(remainingWalk(now: now, rider: rider) - 30)
        guard let back = rows.first(where: { r in
            !r.statusIsCancelled && RunMatcher.isRun(r, run: lost, leg: leg, rows: rows)
                && (RunMatcher.time(r).map { $0 >= notBefore } ?? false)
        }) else { return }
        retarget(to: back, keepFirstSeen: false)
        live.ghost = nil
        live.since[.ghost] = nil
    }

    private mutating func forgetRun() {
        let held = trackerKind == .held
        let leg = leg
        edit { m in
            m.run = held ? RunKey.held(mode: leg.mode, line: leg.line?.id, boardingStopID: leg.board.id) : nil
            m.departure = nil
            m.lastExpected = nil
        }
        live.row = nil
        live.departureWasLive = false
        live.absent = 0
        live.seenAtNext = false
        live.lostSince = nil
        live.runSeenAt = nil
        live.steady = SteadyTimes(precision: live.steady.precision, policy: .rider)
        dropCallRoute()
    }

    private mutating func retarget(to row: Departure, keepFirstSeen: Bool) {
        var key = RunMatcher.key(for: row, leg: leg, rows: [])
        key.stopFollowingAt = memory.run?.stopFollowingAt ?? plan.legs[legIndex].run?.stopFollowingAt
        let t = RunMatcher.time(row)
        edit { m in
            m.run = key
            m.departure = t
            m.lastExpected = nil
            if !keepFirstSeen { m.firstSeen = t }
        }
        live.row = row
        live.departureWasLive = true
        live.absent = 0
        live.vanishedStreak = 0
        live.lostSince = nil
        live.runSeenAt = nil
        live.seenAtNext = false
        live.cancelled = row.statusIsCancelled
        live.curtailedAt = nil
        live.skips = false
        live.steady = SteadyTimes(precision: live.steady.precision, policy: .rider)
        if let t { live.steady.update(["run": t]) }
        live.tracker = AnyRunTracker(TrackerKind.of(leg, run: key), mode: leg.mode)
        live.reading = nil
        live.runRefusals = 0
        live.runAnswered = false
        live.runRetryAt = nil
        dropCallRoute()
    }

    /// Moves forward as far as the time and the rider's position allow (a resumed trip, or a long gap between polls,
    /// may pass more than one phase at once).
    private mutating func advancePreBoard(now: Date, rider: RiderContext) {
        for _ in 0..<4 {
            let before = memory.phase
            advanceOnce(now: now, rider: rider)
            if memory.phase == before { return }
        }
    }

    private mutating func advanceOnce(now: Date, rider: RiderContext) {
        let dep = memory.departure ?? leg.plannedDeparture
        let distance = RiderFixGate.distance(from: rider.fix, quality: rider.quality, to: leg.board)
        let near = distance.map { $0 <= Self.atStopRadius } ?? false
        // nil: the walk is unknown (a legacy start from a board row). Only a fix then says the rider is at the stop.
        let walk = leg.walkSeconds
        switch memory.phase {
        case .planned:
            if near || walk.map({ $0 <= 0 }) == true { setPhase(.atStop) }
            else if let walk {
                if let dep { if now >= dep.addingTimeInterval(-walk - Self.leaveBuffer) { setPhase(.walking) } } else { setPhase(.walking) }
            }
        case .walking, .interchange:
            // Change 168: on the way to a change, never "at the stop" by the clock before the walk from the previous leg
            // can be done ("Board now" for a train the rider is still 3 minutes from).
            let walked = memory.phase != .interchange || remainingWalk(now: now, rider: rider) <= 0
            if near { setPhase(.atStop) }
            else if distance == nil, walk != nil, walked, let dep, now >= dep.addingTimeInterval(-Self.leaveBuffer) { setPhase(.atStop) }
            else if distance == nil, walk.map({ $0 <= 0 }) == true { setPhase(.atStop) }
        default:
            break
        }
        if memory.phase == .atStop, let dep {
            if case .delayed? = live.timing { return }
            let window = leg.mode == .bus || leg.mode == .replacementBus ? Self.boardingWindowBus : Self.boardingWindow
            let atPlatform = live.row?.currentLocation.map { $0.lowercased().hasPrefix("at platform") } ?? false
            if dep.timeIntervalSince(now) <= window || atPlatform { setPhase(.boarding) }
        }
    }

    private mutating func setPhase(_ p: LegPhase) {
        guard p.rank > memory.phase.rank || (memory.phase == .interchange && p.rank > 1) else { return }
        edit { $0.phase = p }
    }

    // MARK: On board

    private mutating func riding(_ o: TripObservation, rider: RiderContext, now: Date) {
        // R53: the run's calls refused (held from here) or back again (its own tracker).
        if live.tracker.kind != trackerKind { live.tracker = AnyRunTracker(trackerKind, mode: leg.mode) }
        var reading: RunReading?
        switch trackerKind {
        case .vehicle: if let vc = o.vehicleCalls { reading = live.tracker.read(.vehicle(vc), context(now)) }
        case .rail: if let rc = o.railCalls { reading = live.tracker.read(.rail(rc), context(now)) }
        case .held: reading = live.tracker.read(.arrivals(o.rideArrivals), context(now))
        }
        // L0 (review of Change 251: the broker answers a rail-calls 404 as a refusal): an answer with nothing in it (refused,
        // or offline with nothing held) keeps the run's last good calls, the stops not yet passed and the arrival carried
        // (drawn as not live: they are not this answer's), never dropped.
        let empty: Bool = switch trackerKind {
        case .vehicle: o.vehicleCalls.map { $0.value == nil } ?? false
        case .rail: o.railCalls.map { $0.value == nil } ?? false
        case .held: false
        }
        if let r = reading { live.reading = empty ? r.kept : r }
        let r = live.reading ?? RunReading()
        judgeRider(rider, reading: r, now: now)
        // R45/R48: one departure time. On board, the boarding stop's own live time (the train seen leaving it) is the
        // departure everywhere (the vehicle slot and the boarding row); a plan's or an old board row's minute never
        // stands beside it.
        if let b = r.stops.first(where: \.isBoarding)?.time, b.basis == .live, let t = b.expected, t.isFiniteInstant {
            edit { $0.departure = t }
        }
        if let t = r.alightTime { live.lastAlightExpected = t }

        // Underground: no usable fix for a while on a line that runs in tunnels (only when location is allowed).
        if [.tube, .dlr, .elizabethLine].contains(leg.mode), rider.status == .authorized || rider.status == .reducedAccuracy {
            if rider.quality == .usable {
                live.underground = false
                live.since[.noGPSUnderground] = nil
            } else if now.timeIntervalSince(max(lastUsableFix ?? .distantPast, memory.boardedAt ?? now)) >= Self.undergroundAfter {
                live.underground = true
                markSince(.noGPSUnderground, now)
            }
        }

        guard let alight = leg.alight else {
            // Alighting stop unknown (rule 8): never "approaching", never curtailed or "skips your stop"; the leg ends
            // when the run has called at its last stop, after a held ride's estimated end of the line, or after
            // `maxUnknownLeg`.
            let start = memory.boardedAt ?? now
            // A held ride with no line to follow ends on its estimate; with one, the tracker ends it (live, or on time
            // alone at the end of the line).
            // Review (Change 125): also when the line answers but no route can be built from it (the boarding stop not on
            // it, a hub id; no destination or sign word on it): only the boarding stop could be shown.
            let routed = HeldRunTracker.route(context(now)) != nil
            // Review (Change 134): the run's own kind, never the R53 fallback's (which needs a route anyway).
            let bound = ownTrackerKind == .held && !routed ? heldRideEnd(from: heldStart(start))
                : start.addingTimeInterval(Self.maxUnknownLeg)
            if r.endOfRun || r.unconfirmedEnd || now > bound { endLeg(now: now, reason: r.endOfRun ? .endOfRun : .unconfirmed) }
            return
        }
        // R223 (Change 199): on board too, a short end the run's fresh calls no longer give is cleared (it stayed all ride).
        if let e = r.endsBefore { live.curtailedAt = e; markSince(.curtailed, now) }
        else if live.curtailedAt != nil, o.vehicleCalls?.isFresh == true || o.railCalls?.isFresh == true {
            live.curtailedAt = nil
            live.since[.curtailed] = nil
        }
        if r.skipsAlight { live.skips = true; markSince(.skipsYourStop, now) }

        var reached = r.alightReached
        var reachedAt = r.reachedAt
        if trackerKind == .held, let d = RiderFixGate.distance(from: rider.fix, quality: rider.quality, to: alight), d <= Self.arrivedRadius {
            reached = true
            reachedAt = reachedAt ?? now
        }
        if reached {
            arrive(at: reachedAt ?? now, now: now)
            return
        }
        // Re-review (Change 125): a held ride whose live data never lets it arrive (a prediction stuck "in a minute")
        // ends 30 min after its planned arrival (else its estimated end of the line), with no arrival claimed.
        // Change 127: an unreadable planned arrival (NaN, ±infinity) is no planned arrival, as in `heldStart`; and one
        // before the ride's own start (epoch 0, a bad plan) never ends the leg early: the bound counts from the later.
        let start = heldStart(memory.boardedAt ?? now)
        let plannedArrival = leg.plannedArrival.flatMap { $0.isFiniteInstant ? max($0, start) : nil }
        if ownTrackerKind == .held, now > (plannedArrival ?? heldRideEnd(from: start)).addingTimeInterval(Self.heldOverrun) {
            endLeg(now: now, reason: .unconfirmed)
            return
        }
        // R115: the last leg of a tram, followed by its own calls, whose alighting stop TfL never listed (both tram caches
        // left it out): once fresh answers list only stops beyond it, and the latest of its last known time, the planned
        // one and the tram's time at the first stop listed beyond it is `unlistedAlightGrace` gone, the leg ends with no
        // arrival claimed ("Trip ended"), never on board for good.
        // Review of #350: (B2) "every call beyond" already holds between the stop before and the rider's; the tram has
        // surely passed the rider's stop only once it is due at the stop after it, so a late tram is never ended a stop
        // short. (R222 scope) Trams only: a bus stop never listed is a diversion ("doesn't stop at", R222), which keeps its
        // alert; the Underground passes a never-listed stop on its own rule (R156).
        if nextLeg == nil, trackerKind == .vehicle, leg.mode == .tram, let since = r.beyondUnlistedSince {
            let due = [live.lastAlightExpected, leg.plannedArrival, r.beyondUnlistedFirstCall].compactMap { $0 }
                .filter(\.isFiniteInstant).max() ?? since
            if now >= due.addingTimeInterval(Self.unlistedAlightGrace) {
                endLeg(now: now, reason: .unconfirmed)
                return
            }
        }
        if handOverUnconfirmed(o, reading: r, alight: alight, rider: rider, now: now) { return }
        if r.alightNext { setPhase(.approaching) }
        checkConnection(o, now: now)
    }

    /// R171/R196 (L0): whether the rider's position says they are not on the run (plan A4: wrong vehicle by distance off
    /// the planned route beyond where routes split, two fixes; never by bearing). Off the run's route by `offRouteMetres`
    /// (two fixes `offRouteSpan` apart), or still at the boarding stop after the run has called beyond it (two fixes
    /// `parkedSpan` apart: R196, 8 min "on board" a train that had left). Only a usable fix is evidence, each judged once;
    /// one that agrees clears the doubt. A doubt is raised, nothing is switched or ended.
    /// Review of #343: a fix that cannot be judged (the reading carried from a refused or offline poll, no line to measure
    /// against) decides nothing: the doubt and its count are left as they were, and the fix is not used up.
    private mutating func judgeRider(_ rider: RiderContext, reading r: RunReading, now: Date) {
        guard rider.quality == .usable, let fix = rider.fix else { return }
        let at = fix.timestamp
        if let judged = live.judgedFix, at <= judged { return }
        let parkedCheck = parkedAtBoarding(fix, reading: r)
        let offCheck = offRoute(fix, reading: r)
        let parked = parkedCheck == true
        guard parked || offCheck == true else {
            // At the boarding stop with a carried reading: being on the route there says nothing either.
            guard parkedCheck == false else { return }
            live.judgedFix = at
            live.offRunSince = nil
            live.offRunFixes = 0
            live.offRun = false
            live.since[.wrongVehicle] = nil
            return
        }
        live.judgedFix = at
        let since = live.offRunSince ?? at
        live.offRunSince = since
        live.offRunFixes += 1
        if live.offRunFixes >= 2, at.timeIntervalSince(since) >= (parked ? Self.parkedSpan : Self.offRouteSpan) {
            live.offRun = true
            markSince(.wrongVehicle, now)
        }
    }

    /// R196: a fix at the boarding stop while the run's own fresh data has it called beyond it (two stops for a bus or
    /// tram, whose stops can be a few hundred metres apart; one for a train). nil: at the stop, but the reading is carried
    /// from an earlier answer (refused, offline), so it cannot be judged.
    /// Review of #343: only a stop seen passed on live evidence counts; a held run's stop passed on the estimate alone (R63)
    /// is no evidence the train left (a DLR train held at the station is not "not on it").
    private func parkedAtBoarding(_ fix: RiderFix, reading r: RunReading) -> Bool? {
        guard let d = RiderFixGate.distance(from: fix, quality: .usable, to: leg.board), d <= Self.parkedRadius else { return false }
        guard r.basis != .carried else { return nil }
        let need = [.bus, .replacementBus, .tram].contains(leg.mode) ? 2 : 1
        return r.stops.filter { $0.status == .passed && !$0.isBoarding && $0.time?.basis == .live }.count >= need
    }

    /// R171: a fix off the route through the run's own stops (their positions on the line), by more than `offRouteMetres`
    /// or `offRouteShare` of the stretch it is nearest. Nothing to measure (no line, fewer than two placed stops): nil,
    /// never off and never on.
    private func offRoute(_ fix: RiderFix, reading r: RunReading) -> Bool? {
        guard let seq = live.sequence else { return nil }
        var place: [String: Coordinate] = [:]
        for s in seq.stations where place[s.id] == nil {
            guard let lat = s.lat, let lon = s.lon, lat.isFinite, lon.isFinite, abs(lat) <= 90, abs(lon) <= 180,
                  lat != 0 || lon != 0 else { continue }
            place[s.id] = Coordinate(latitude: lat, longitude: lon)
        }
        let route = r.stops.compactMap { place[$0.id] }
        guard route.count >= 2, fix.coordinate.isUsablePlace else { return nil }
        let p = fix.coordinate
        // Equirectangular metres about the fix: enough at a few kilometres.
        let k = cos(p.latitude * .pi / 180)
        func xy(_ c: Coordinate) -> (x: Double, y: Double) {
            ((c.longitude - p.longitude) * 111_320 * k, (c.latitude - p.latitude) * 111_320)
        }
        for i in 1..<route.count {
            let a = xy(route[i - 1]), b = xy(route[i])
            let dx = b.x - a.x, dy = b.y - a.y
            let len2 = dx * dx + dy * dy
            let t = len2 > 0 ? max(0, min(1, -(a.x * dx + a.y * dy) / len2)) : 0
            let cx = a.x + t * dx, cy = a.y + t * dy
            let d = (cx * cx + cy * cy).squareRoot()
            guard d.isFinite else { return nil }
            if d <= max(Self.offRouteMetres, Self.offRouteShare * len2.squareRoot()) { return false }
        }
        return true
    }

    /// Where a held ride's own bound counts from: the planned departure (else boarding), never a live departure that a
    /// stuck prediction keeps moving later.
    func heldStart(_ fallback: Date) -> Date {
        [leg.plannedDeparture, memory.boardedAt].compactMap { $0 }.filter(\.isFiniteInstant).min() ?? fallback
    }

    /// A held ride (no vehicle id) with no alighting stop: the estimated end of the line in the direction it goes
    /// (stops × a typical stretch, plus a margin), or `heldUnknownEnd` with no line to measure.
    func heldRideEnd(from start: Date) -> Date {
        guard let seq = live.sequence, let b = seq.stations.firstIndex(where: { $0.id == leg.board.id }) else {
            return start.addingTimeInterval(Self.heldUnknownEnd)
        }
        let towards = leg.towards.map(TripPlan.placeKey)
        let stops: Int
        if let towards, let t = seq.stations.firstIndex(where: { TripPlan.placeKey($0.name) == towards }), t != b {
            stops = abs(t - b)
        } else {
            stops = max(b, seq.stations.count - 1 - b)
        }
        return start.addingTimeInterval(Double(max(1, stops)) * HeldRunTracker.perStop + Self.heldEndMargin)
    }

    private mutating func arrive(at t: Date, now: Date) {
        edit { $0.alightedAt = t; $0.phase = .arrived; $0.ended = .arrived; $0.endedAt = t }
        handOver(now: now, at: t)
    }

    private mutating func endLeg(now: Date, reason: LegEndReason) {
        let last = nextLeg == nil
        // Review (Change 168): an arrival time is claimed only when the run's end is seen (`.arrived`, `.endOfRun`); a time
        // bound (`.unconfirmed`) leaves `alightedAt` nil, as `LegMemory` says (it also kept `readyAt` late after a held
        // overrun: the walk is counted from `endedAt`, which is then only the bound's moment).
        let seen = reason == .arrived || reason == .endOfRun
        edit { $0.alightedAt = seen ? now : nil; $0.phase = last ? .ended : .arrived; $0.ended = reason; $0.endedAt = now }
        handOver(now: now, at: now)
    }

    /// Change 168: a leg with a next leg whose data does not say where the run is this poll (no signal underground, the
    /// run lost or refused) is handed over without an arrival being claimed (`alightedAt` stays nil): at once when a
    /// usable fix puts the rider at the next leg's boarding stop, else `LegHandover.unconfirmedArrivalGrace` after its
    /// expected arrival. Live data on the run always wins (a late bus is never handed over early). The last leg is left
    /// to the trip's own expiry (no next leg to hand to).
    private mutating func handOverUnconfirmed(_ o: TripObservation, reading r: RunReading, alight: StopRef, rider: RiderContext,
                                              now: Date) -> Bool {
        guard let next = nextLeg else { return false }
        let liveNow: Bool = switch trackerKind {
        case .vehicle: o.vehicleCalls?.isFresh == true && r.lostSince == nil
        // R162 review 2: a partial answer (the stops shown carried) is not live data on the run.
        case .rail: o.railCalls?.isFresh == true && r.partialSince == nil
        case .held: r.liveMatch
        }
        guard !liveNow else { return false }
        let board = LegHandover.boardStop(next: next, previousAlight: alight)
        if let d = RiderFixGate.distance(from: rider.fix, quality: rider.quality, to: board), d <= Self.atStopRadius {
            endUnconfirmed(.atNextStop, at: rider.fix?.timestamp ?? now, now: now)
            return true
        }
        // A held ride has its own bound (`heldOverrun`).
        if ownTrackerKind != .held,
           let end = LegHandover.unconfirmedEnd(expectedArrival: live.lastAlightExpected, plannedArrival: leg.plannedArrival, now: now) {
            endUnconfirmed(.unconfirmed, at: end, now: now)
            return true
        }
        return false
    }

    private mutating func endUnconfirmed(_ reason: LegEndReason, at t: Date, now: Date) {
        // A fix's time from a clock that moved is never after now.
        let at = min(t, now)
        edit { $0.phase = .arrived; $0.ended = reason; $0.endedAt = at }
        handOver(now: now, at: at)
    }

    private mutating func handOver(now: Date, at t: Date) {
        if nextLeg != nil {
            legIndex += 1
            // Change 168: one change station under two codes: the next leg's boarding stop takes the alighting stop's
            // position when the plan gave it none (so a fix there counts as at the stop).
            if let prev = previousLeg?.alight {
                plan.legs[legIndex].board = LegHandover.boardStop(next: plan.legs[legIndex], previousAlight: prev)
            }
            edit { $0.phase = .interchange }
            live = LegLive(leg: leg, run: memory.run)
            confirmingClose = false
        } else {
            arrivedAt = t
        }
    }

    /// Missed connection (proposal only, cycle 1): this leg's arrival plus the walk is after the next leg's planned
    /// departure; the next one on the same line from the change station is offered, never switched to.
    private mutating func checkConnection(_ o: TripObservation, now: Date) {
        guard let next = nextLeg, let nextDep = next.plannedDeparture,
              let arrival = live.lastAlightExpected ?? leg.plannedArrival else {
            live.connectionAtRisk = false; live.connection = nil; return
        }
        let ready = arrival.addingTimeInterval(next.walkSeconds ?? 0)
        guard ready > nextDep.addingTimeInterval(30) else {
            live.connectionAtRisk = false; live.connection = nil; return
        }
        live.connectionAtRisk = true
        guard let rows = o.connectionArrivals?.value else { return }
        // R254 review 1 (B1): a National Rail next leg's train is offered only by the rail rule (`isLegsTrain` on its
        // cancel-aware calls, else its time and placed end), never by its name; with no evidence there is no offer (the
        // at-risk line stays, naming no train).
        let rail = RunMatcher.isRail(next) ? nextRailEvidence : nil
        let pool = rail != nil ? RunMatcher.onLine(rows, leg: next, run: nil) : RunMatcher.candidates(rows, leg: next, run: nil)
        guard let alt = pool
            .filter({ r in RunMatcher.time(r).map { $0 >= ready && !live.declined.contains($0) } ?? false && !r.statusIsCancelled })
            .filter({ r in rail.map { RunMatcher.isLegsTrain(r, leg: next, rail: $0) } ?? true })
            .min(by: { (RunMatcher.time($0) ?? .distantFuture) < (RunMatcher.time($1) ?? .distantFuture) }),
            let t = RunMatcher.time(alt) else { live.connection = nil; return }
        let shift = t.timeIntervalSince(nextDep)
        var replacement = next
        replacement.plannedDeparture = t
        replacement.plannedArrival = next.plannedArrival?.addingTimeInterval(shift)
        replacement.run = RunMatcher.key(for: alt, leg: next, rows: rows)
        let final = plan.legs.last
        let arrive = (final?.id == next.id ? replacement.plannedArrival : final?.plannedArrival?.addingTimeInterval(shift))
        live.connection = LegLive.Connection(miss: nextDep, next: t, arrive: arrive, stop: final?.alight?.name, replacement: replacement)
        markSince(.missedConnection, now)
    }

    // MARK: Freshness

    private mutating func updateFreshness(_ o: TripObservation, rider: RiderContext, now: Date) {
        let nr = leg.mode == .nationalRail
        var f: TripFreshness?
        if memory.phase.isRiding || memory.phase == .arrived {
            switch trackerKind {
            case .vehicle:
                f = o.vehicleCalls?.tripFreshness(now: now, isNationalRail: nr)
                // R185 (L0): the data is from TfL's own time, not the fetch; already old when it arrived, it is stale (the
                // feed stopped updating while the fetches still answered), live again only once clearly fresh (R160's rule).
                if case .fresh(let calls, let fetched)? = o.vehicleCalls, var g = f, let data = Self.dataAsOf(calls, fetchedAt: fetched) {
                    let age = fetched.timeIntervalSince(data)
                    live.feedStale = live.feedStale ? age > BoardData.liveAgainAtFetch : age > BoardData.staleAtFetchAfter
                    g = live.feedStale ? TripFreshness(kind: .stale, asOf: data, reasonCode: TripFreshness.feedStaleReason, isNationalRail: nr)
                        : TripFreshness(kind: g.kind, asOf: data, reasonCode: g.reasonCode, isNationalRail: nr)
                    f = g
                }
                // R49: the answer was fresh but the run had gone from it (terminated short, dropped by TfL): what is
                // shown is the last good answer, never "Live".
                if let lost = live.reading?.lostSince, var g = f {
                    if g.kind == .live { g = TripFreshness(kind: .stale, asOf: lost, reasonCode: TripFreshness.lostTrackReason, isNationalRail: nr) }
                    else if let a = g.asOf, a > lost { g.asOf = lost }
                    f = g
                }
            // The rail path is National Rail's (Darwin): a failure there names National Rail (R53).
            case .rail:
                f = o.railCalls?.tripFreshness(now: now, isNationalRail: true)
                // R162 review 1: a partial answer is fresh but what is shown is carried from the last full one: stale, as
                // of then, never "Live".
                if let since = live.reading?.partialSince, var g = f {
                    if g.kind == .live { g = TripFreshness(kind: .stale, asOf: since, isNationalRail: true) }
                    else if let a = g.asOf, a > since { g.asOf = since }
                    f = g
                }
            // R45: a held ride is live while its train is matched in a fresh answer at the stations ahead; otherwise
            // the answers' own state (stale, offline, refused), or "Estimated" with nothing asked (it used to say
            // "Timetable" for every held ride, live or not).
            case .held:
                f = heldFreshness(o, nr: nr)
                // R53: a run whose own calls were refused, with nothing live at the stations ahead either: say it can't
                // be followed (not merely "Estimated", and never "Couldn't reach TfL").
                if fellBack, f?.kind == .stale,
                   f?.reasonCode == TripFreshness.estimatedReason {
                    f = TripFreshness(kind: .stale, reasonCode: TripFreshness.cannotFollowReason, isNationalRail: nr)
                }
            }
            if f?.kind == .live, trackerKind == .rail, let stops = live.reading?.stops, !stops.isEmpty,
               stops.allSatisfy({ $0.time?.basis == .timetable || $0.time == nil }) {
                f = TripFreshness(kind: .timetable, asOf: f?.asOf, isNationalRail: nr)
            }
        } else {
            f = o.boardArrivals?.tripFreshness(now: now, isNationalRail: nr) ?? o.railCalls?.tripFreshness(now: now, isNationalRail: true)
            // R205 (Change 198): the board is fresh but TfL has lost the rider's bus: what is shown for it is the last good
            // answer, as of when it was last seen ("Lost track of this bus since 09:44"), never "Live".
            if let lost = live.lostSince, var g = f {
                if g.kind == .live { g = TripFreshness(kind: .stale, asOf: lost, reasonCode: TripFreshness.lostTrackReason, isNationalRail: nr) }
                else if let a = g.asOf, a > lost { g.asOf = lost }
                f = g
            }
        }
        guard var fresh = f else { return }
        // R46: offline with nothing cached (a relaunch): what is shown is still the last good answer, as of its own time
        // ("Offline · last updated 18:06", never "nothing loaded yet" over the stops kept from the snapshot).
        // Only this leg's own last answer (after a handover the previous leg's time is not this leg's data).
        if fresh.kind == .offline, fresh.asOf == nil, freshness.kind != .loading, freshnessLeg == legIndex, let prior = freshness.asOf {
            fresh.asOf = prior
        }
        // Review (Change 125): offline with a usable fix stays "Offline · last updated HH:MM". The fix is the phone's, not
        // the vehicle's, and nothing on board is drawn from it in cycle 1; "Offline · from your GPS" would claim it was.
        freshness = fresh
        freshnessLeg = legIndex
    }

    /// R185: when a vehicle's calls are from: TfL's oldest prediction time in them, never after the fetch; nil when none
    /// is given or readable (a time more than a day before the fetch is a placeholder, as on the board).
    static func dataAsOf(_ calls: [VehicleCall], fetchedAt: Date) -> Date? {
        let times = calls.compactMap { $0.timestamp.flatMap(DepartureFormatting.date(fromISO8601:)) }
            .filter { $0.isFiniteInstant && fetchedAt.timeIntervalSince($0) <= BoardData.unreadableBefore }
        return times.min().map { min($0, fetchedAt) }
    }

    private func heldFreshness(_ o: TripObservation, nr: Bool) -> TripFreshness {
        let answers = Array(o.rideArrivals.values)
        if live.reading?.liveMatch == true, let at = answers.compactMap(\.asOf).max() {
            return TripFreshness(kind: .live, asOf: at, isNationalRail: nr)
        }
        func first(_ test: (FetchResult<[Departure]>) -> Bool) -> FetchResult<[Departure]>? { answers.first(where: test) }
        if let a = first({ if case .stale = $0 { true } else { false } }) { return a.tripFreshness(now: o.now, isNationalRail: nr) }
        if let a = first({ if case .offline = $0 { true } else { false } }) { return a.tripFreshness(now: o.now, isNationalRail: nr) }
        if !answers.isEmpty, answers.allSatisfy({ if case .refused = $0 { true } else { false } }), let a = answers.first {
            return a.tripFreshness(now: o.now, isNationalRail: nr)
        }
        return TripFreshness(kind: .stale, reasonCode: TripFreshness.estimatedReason, isNationalRail: nr)
    }

    // MARK: Rider actions

    /// Change 168: the rest of the trip replanned (a new planner route from where the rider is). Legs already ridden are
    /// kept with their memory, and so is the leg in hand once boarded; a leg in hand not yet boarded (walking to it, at
    /// its stop, on the way to the change) is replaced by the new route's first ride, which the rider now walks to
    /// (from getting off the last leg, `interchangeReadyAt`). New legs get ids never used in this trip. False (nothing
    /// changes) when the trip is over or the route has nothing to ride.
    ///
    /// KNOWN LIMIT (Change 168 review; no caller yet): the route's first walk is "from where the rider is", but
    /// `interchangeReadyAt` adds it to when the rider got off the last leg, so a walk already underway is counted twice
    /// (a catchable train can read as missed). Counting it from `now` needs a replan base time carried with the leg (a
    /// `LegMemory` field, a snapshot contract change) or an inflated `walkSeconds`, which the board text also shows, so
    /// it is not done here. The first caller must settle it (cycle 3 replan trigger).
    mutating func replan(with route: JourneyRoute, now: Date) -> Bool {
        guard !isFinished, hasLeg else { return false }
        let riding = memory.phase.isRiding
        let keep = legIndex + (riding ? 1 : 0)
        guard let p = TripLegBuilder.replan(plan, keeping: keep, with: route), p.legs.indices.contains(legIndex) else { return false }
        let prior = memory.phase
        plan = p
        memories = Array(memories.prefix(keep)) + p.legs.dropFirst(keep).map { LegMemory(legID: $0.id, phase: .planned, run: $0.run) }
        if riding {
            // What was offered for the old next leg no longer applies.
            live.connection = nil
            live.connectionAtRisk = false
            live.declined = []
            live.since[.missedConnection] = nil
        } else {
            let fresh = plan.legs[legIndex]
            let phase: LegPhase = legIndex > 0 ? .interchange
                : fresh.mode == .walking || prior == .walking ? .walking
                : fresh.walkSeconds.map({ $0 <= 0 }) == true ? .atStop : .planned
            edit { $0.phase = phase }
            live = LegLive(leg: leg, run: memory.run)
        }
        undoPoint = nil
        return true
    }

    mutating func confirmBoarded(now: Date) {
        guard !isFinished, memory.phase.isPreBoard else { return }
        undoPoint = UndoPoint(plan: plan, legIndex: legIndex, memories: memories, live: live)
        let boarded = live.asked ?? now
        // Answering "Did you get on the 08:13?": that run has already left the stop.
        if let asked = live.asked {
            live.leftAt = asked
            live.leftAtLive = false
        }
        edit { $0.phase = .onBoard; $0.userConfirmedBoarded = true; $0.boardedAt = boarded; if $0.departure == nil { $0.departure = boarded } }
        clearPreBoardIssues()
        if live.tracker.kind != trackerKind { live.tracker = AnyRunTracker(trackerKind, mode: leg.mode) }
    }

    mutating func madeIt() {
        guard let c = live.connection else { return }
        undoPoint = UndoPoint(plan: plan, legIndex: legIndex, memories: memories, live: live)
        live.declined.insert(c.next)
        live.connection = nil
        live.since[.missedConnection] = nil
    }

    mutating func undo() {
        guard let u = undoPoint else { return }
        plan = u.plan
        legIndex = u.legIndex
        memories = u.memories
        live = u.live
        undoPoint = nil
    }

    mutating func acceptProposal(now: Date) {
        if let c = live.connection, let i = plan.legs.firstIndex(where: { $0.id == c.replacement.id }) {
            plan.legs[i] = c.replacement
            if memories.indices.contains(i) {
                memories[i] = LegMemory(legID: c.replacement.id, phase: memories[i].phase, run: c.replacement.run,
                                        departure: c.replacement.plannedDeparture, firstSeen: c.replacement.plannedDeparture)
            }
            live.connection = nil
            live.since[.missedConnection] = nil
            undoPoint = nil
            return
        }
        if live.asked != nil, memory.phase.isPreBoard, let alt = live.alternatives.first {
            // "Not on it": the next departure is the plan, waiting at the stop (a rider action, so the phase may
            // step back from boarding).
            retarget(to: alt, keepFirstSeen: false)
            live.asked = nil
            live.since[.didYouBoard] = nil
            edit { $0.phase = .atStop }
            undoPoint = nil
            return
        }
        if live.cancelled, memory.phase.isPreBoard, let alt = live.alternatives.first {
            retarget(to: alt, keepFirstSeen: false)
            live.since[.cancelled] = nil
            undoPoint = nil
        }
    }

    mutating func declineProposal() {
        if let c = live.connection { live.declined.insert(c.next); live.connection = nil; return }
        if live.asked != nil { live.askDeclined = true; return }
        if live.cancelled { live.cancelledDeclined = true }
    }

    mutating func close(now: Date) {
        guard !isFinished else { return }
        closed = true
        confirmingClose = false
        edit { $0.phase = .abandoned }
        undoPoint = nil
        arrivedAt = arrivedAt ?? now
    }

    /// How hard the GPS should work now (battery).
    func locationPolicy(now: Date, rider: RiderContext? = nil) -> LocationPolicy {
        var near = false
        if let fix = rider?.fix, rider?.status == .authorized || rider?.status == .reducedAccuracy,
           fix.coordinate.isUsablePlace, let lat = leg.board.latitude, let lon = leg.board.longitude {
            let d = RoutePath.metres(fix.coordinate, Coordinate(latitude: lat, longitude: lon))
            near = d.isFinite && d <= LocationPolicy.nearBoardMetres
        }
        let isRail = leg.mode == .nationalRail || leg.mode == .tube || leg.mode == .elizabethLine || leg.mode == .dlr || leg.mode == .overground
        return LocationPolicy.for(phase: phase, departure: memory.departure ?? leg.plannedDeparture, now: now, isHighSpeedRail: isRail, nearBoard: near)
    }

    /// Arrived or ended long enough ago: the trip is over for every surface.
    func isPastExpiry(now: Date) -> Bool {
        guard let a = arrivedAt, memory.phase.isFinished || closed else { return false }
        return now > a.addingTimeInterval(TripSnapshot.ghostExpiry)
    }
}
