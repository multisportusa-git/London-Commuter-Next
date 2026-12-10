import Domain
import Foundation

// PR-A3 (plan A2): one run, stop by stop, from whatever evidence its mode has.
// - Bus and tube (`VehicleRunTracker`): the vehicle's calls (`vehicleCalls`), wrapped round today's `RouteTrack`
//   (dwell at stops; the evidence the map will draw by). Calls go through `PredictionSmoother(.motion)` for the
//   tracker's evidence and `PredictionSmoother(.rider)` for the times the rider reads (R12, SteadyPolicy).
// - National Rail (`RailRunTracker`): the train's Darwin calls by RID (`railCalls`), with actual times (R15: never the
//   timetable when the row carries the RID). Overground and Elizabeth line runs are keyed by the same RID but followed
//   by TfL's calls for it (`VehicleRunTracker`; TfL's vehicleId is the RID; R53).
// - DLR (`HeldRunTracker`): no vehicle id, so no calls; on board the train is followed station by station from each
//   station's arrivals (R45), estimated between them from the plan's ride time, and each time says which it is. The
//   broker's chained runs replace it in cycle 2 (D5).
// Only a fresh answer may prove that something has gone (passed, vanished, curtailed); a stale or offline answer
// keeps the last reading.

/// What one fetch tells about the run.
struct RunReading: Sendable, Equatable {
    struct Stop: Sendable, Equatable { let id: String; let name: String }

    var stops: [TripProgressStop] = []
    var precision: TimePrecision = .wholeMinutes
    var basis: TripTimeBasis = .live
    /// Rider-facing time at the boarding stop while it is still ahead.
    var boardingTime: Date?
    /// The platform the data names at the boarding stop.
    var boardingPlatform: String?
    /// Rider-facing time at the alighting stop.
    var alightTime: Date?
    /// The alighting stop has a time but no estimate ("Delayed", Darwin).
    var alightDelayedNoEstimate = false
    /// Fresh evidence the run has left the boarding stop, and when.
    var leftBoarding = false
    var leftAt: Date?
    /// Fresh evidence the vehicle has no calls left at all.
    var vanished = false
    /// The alighting stop is the next call.
    var alightNext = false
    /// The alighting stop has been reached (or passed).
    var alightReached = false
    var reachedAt: Date?
    /// The run now ends before the alighting stop, at this stop (two fresh answers agree).
    var endsBefore: Stop?
    /// The run no longer calls at the alighting stop but goes on beyond it.
    var skipsAlight = false
    /// The whole run is cancelled.
    var cancelled = false
    /// Alighting stop unknown: the run has called at its last stop.
    var endOfRun = false
    /// Where the tracker's evidence places the vehicle (RouteTrack), for the map (cycle 2) and the harness check.
    var evidence: MotionTarget?
    /// The run's direction along the line is known; when false, "left" comes from the board row, never the calls.
    var directionKnown = true
    /// R49: a fresh answer had no calls left for a run that had them (TfL dropped it: terminated short, or lost
    /// mid-route). The stops shown are the last good ones (carried); this is when they were fetched. nil while the run
    /// has calls.
    var lostSince: Date?
    /// R162 (Change 181): a fresh answer named only some of the stops the last one did (a boards-only National Rail answer
    /// with the stops the train has left): the stops and arrival shown are carried from the last full answer, fetched
    /// at this time. nil while answers are full.
    var partialSince: Date?
    /// R162 review B1: answers have stayed partial past the last stop's time plus `VehicleRunTracker.lostRunEnd` on a
    /// leg with no alighting stop: the leg ends unconfirmed (no arrival claimed), never runs to `maxUnknownLeg`.
    var unconfirmedEnd = false
    /// R45: a held (DLR) ride matched its train in a fresh answer this time (its times are live, not estimated).
    var liveMatch = false
    /// R115: since when fresh answers (two in a row, then every one) have listed only stops beyond the alighting stop, which
    /// TfL never listed on this ride (both tram caches left it out): the run is past it with no arrival seen. nil otherwise.
    var beyondUnlistedSince: Date?
    /// R115 review of #350 (B2): with `beyondUnlistedSince`, the run's last time at the first stop it listed beyond the
    /// alighting stop. "Every call beyond" is already true between the stop before and the rider's, so the run has surely
    /// passed the rider's stop only once it is due at the stop after it. nil otherwise.
    var beyondUnlistedFirstCall: Date?
}

/// The evidence a tracker reads.
enum RunEvidence: Sendable {
    case vehicle(FetchResult<[VehicleCall]>)
    case rail(FetchResult<[RailCall]>)
    /// R45: station arrivals by station id (a held DLR train, followed station by station on board).
    case arrivals([String: FetchResult<[Departure]>])
    case none
}

/// What the tracker needs to know about the leg.
struct RunContext: Sendable {
    let now: Date
    let leg: TripPlanLeg
    let run: RunKey?
    let sequence: LineSequence?
    /// The run's time at the boarding stop (the held DLR train's departure).
    let departure: Date?
    /// The sign word at the boarding stop ("Westbound"): the boarding row's, else the plan's.
    var sign: String? = nil
    /// The rider is on board (a direction may then be learnt from the run's own calls).
    var riding: Bool = false
    /// When the run is known to have left the boarding stop (the board showed it go before the rider was on board).
    var leftAt: Date? = nil
    /// `leftAt` came from live data (the board row); false for a planned or remembered minute.
    var leftAtLive: Bool = true
}

protocol RunTracker: Sendable {
    mutating func read(_ evidence: RunEvidence, _ context: RunContext) -> RunReading
}

enum TrackerKind: Sendable, Equatable {
    case vehicle, rail, held

    static func of(_ leg: TripPlanLeg, run: RunKey?) -> TrackerKind {
        guard let run, run.vehicle != nil else { return .held }
        switch run.kind {
        // R53: the key is the RID for Overground, Elizabeth line and National Rail alike, but only National Rail is
        // followed on Darwin (the broker's rail path finds the train on National Rail boards). On a TfL-run line the
        // RID is TfL's own vehicleId: TfL's calls for that vehicle follow it.
        case .darwinRID: return run.mode == .nationalRail || leg.mode == .nationalRail ? .rail : .vehicle
        case .busRegistration, .tubeTrainNumber: return .vehicle
        // R90 (Change 151): a tram's fleet number is TfL's vehicleId (`Vehicle/{id}/Arrivals` answers for it: every stop
        // ahead of that tram in one call), so it is followed like a bus. It used to fall to the DLR's station-board
        // matching, which passes a stop on an estimate three minutes late wherever a board gave no match. River trips
        // stay held: TfL's vehicle feed is not proven for a trip id (data spike open question 1).
        case .tramFleetNumber: return .vehicle
        default: return .held
        }
    }
}

enum AnyRunTracker: Sendable {
    case vehicle(VehicleRunTracker)
    case rail(RailRunTracker)
    case held(HeldRunTracker)

    init(_ kind: TrackerKind, mode: WireMode) {
        switch kind {
        case .vehicle: self = .vehicle(VehicleRunTracker(mode: mode))
        case .rail: self = .rail(RailRunTracker())
        case .held: self = .held(HeldRunTracker())
        }
    }

    var kind: TrackerKind {
        switch self {
        case .vehicle: .vehicle
        case .rail: .rail
        case .held: .held
        }
    }

    mutating func read(_ evidence: RunEvidence, _ context: RunContext) -> RunReading {
        switch self {
        case .vehicle(var t): let r = t.read(evidence, context); self = .vehicle(t); return r
        case .rail(var t): let r = t.read(evidence, context); self = .rail(t); return r
        case .held(var t): let r = t.read(evidence, context); self = .held(t); return r
        }
    }

    /// ADR-033: what the map needs to rebuild the run's `RouteTrack` at any moment: the smoothed calls of the last answer
    /// that had any, and every stop's last prediction. A vehicle's own calls give them, and (Defect V, V6) a National Rail train's
    /// Darwin calls not yet called at; a held ride is placed by the estimate (and the rider's GPS) alone.
    var mapEvidence: (calls: [VehicleCall], lastPredicted: [String: Date], callsAsOf: Date?, called: VehicleCall?) {
        switch self {
        case .vehicle(let t): return (t.mapCalls, t.lastPredicted, t.lastCallsAt, nil)
        case .rail(let t): return (t.mapCalls, t.lastPredicted, t.lastCallsAt, t.mapCalled)
        case .held: return ([], [:], nil, nil)
        }
    }

    /// R45: the stations whose arrivals a held ride needs on the next poll (none for the other trackers).
    func watch(_ context: RunContext) -> [String] {
        if case .held(let t) = self { return t.watch(context) }
        return []
    }

    /// R46: a resumed trip starts from what the rider last saw (the snapshot's stops, fetched at `asOf`), so an answer
    /// with nothing in it (offline after a relaunch, an empty cache) keeps them instead of dropping them.
    mutating func seed(_ stops: [TripProgressStop], asOf: Date?) {
        guard !stops.isEmpty else { return }
        switch self {
        case .vehicle(var t): t.seed(stops, asOf: asOf); self = .vehicle(t)
        case .rail(var t): t.seed(stops, asOf: asOf); self = .rail(t)
        case .held(var t): t.seed(stops); self = .held(t)
        }
    }
}

extension RunReading {
    /// L0: the same reading kept from an earlier answer (this one had nothing in it): the stops not yet passed and the
    /// arrival carried, never drawn as live. A passed stop keeps its time as it was (R48).
    var kept: RunReading {
        var k = self
        k.stops = stops.map { $0.status == .passed ? $0 : $0.carried }
        if k.basis == .live { k.basis = .carried }
        return k
    }
}

extension TripProgressStop {
    /// The same stop, its time marked as carried (kept from an earlier answer: drawn as not live).
    var carried: TripProgressStop {
        var s = self
        if s.time?.basis == .live { s.time?.basis = .carried }
        return s
    }
}

// MARK: Bus and tube

struct VehicleRunTracker: RunTracker {
    /// A call list that ends before the alighting stop counts as a short-working only inside this horizon (TfL lists a
    /// tube train's next ~13 stops; a far end missing is the horizon, not a curtailment).
    static let curtailHorizon: TimeInterval = 20 * 60
    /// R49: a run with no alighting stop whose calls vanished (two fresh empty answers in a row) is over this long after
    /// the last call it listed was due, wherever that was: nothing more can be known about it, and staying "on board"
    /// for the leg's 3-hour bound shows a frozen trip. No arrival is claimed ("Trip ended").
    static let lostRunEnd: TimeInterval = 10 * 60
    /// R90 (Change 151): a tram's stop missing from its calls (with later stops listed) counts as passed only when its last
    /// prediction is within this of now, and it was listed before. TfL drops a stop about a minute and a half (84 s) before the predicted time (06:15:49
    /// for 06:17:13 on 15 Oct), and one of its two answer caches leaves stops out much earlier.
    static let tramDropHorizon: TimeInterval = 90
    /// R203 (Change 197): an answer beyond the rider's stop counts towards passing it only when it lists one of this many
    /// stops after it, or the stop is due within `absentSoon`.
    static let absentNeighbour = 2
    static let absentSoon: TimeInterval = 180
    /// R203: an answer's first call due this soon is the train's real next stop (a tube stretch is 1-4 min; the glitch's
    /// one call was 13 min away).
    static let absentNextDue: TimeInterval = 5 * 60
    /// R310 (Change 207): fresh answers in a row that must end at the same stop, without TfL listing the rider's stop
    /// anywhere, before the run counts as short-worked: two when the run's own destination (its front display) does not
    /// say otherwise, four (about a minute) when it says the run goes to or beyond the rider's stop. TfL drops a terminus
    /// for up to three answers (g030, 14 Oct 18:42: Paddington, both of its ids, on a train to Paddington; ham20 the
    /// same). A short-working against the display still alerts: the display is the one seen at the boarding stop, and a
    /// curtailment is usually decided after it.
    static let curtailAgree = 2
    /// R310: one id listed twice in a row within this (an arrival and a departure time) is one call.
    static let sameCallSlack: TimeInterval = 120
    static let curtailAgreeAgainstSign = 4

    let mode: WireMode
    private var motion: PredictionSmoother
    private var rider: PredictionSmoother
    private(set) var lastPredicted: [String: Date] = [:]
    /// ADR-033: the smoothed calls the last answer that had any gave `RouteTrack` (kept through an empty answer, so the map
    /// holds the last good position, with its age, as the list holds its last good stops; empty after a resume).
    private(set) var mapCalls: [VehicleCall] = []
    private var alightSeen = false
    private var alightWasNext = false
    private var curtailStreak = 0
    /// R223 (Change 199): the stop the agreeing short answers end at.
    private var curtailStop: String?
    /// R156 (Change 189): fresh, non-empty answers in a row that go beyond the alighting stop without listing it anywhere
    /// (before any cut). Any other fresh, non-empty answer (the stop listed, or the calls ending before it) resets it.
    private var alightAbsentStreak = 0
    /// R115: fresh answers in a row listing only stops beyond a never-listed alighting stop, and since when (two or more).
    private var beyondUnlistedStreak = 0
    private var beyondUnlistedSince: Date?
    /// R115 (B2): over that streak, the nearest stop beyond the alighting stop the answers listed first (its sequence index),
    /// with its newest time while it was listed.
    private var beyondUnlistedFirst: (index: Int, time: Date)?
    /// R115 review of #350 (P2): TfL listed the alighting stop on this ride (in the cut calls). Unlike `alightSeen`, never
    /// set by a resumed snapshot, which draws the stop to come whether or not TfL ever listed it.
    private var alightListed = false
    private var everHadCalls = false
    /// Fresh answers in a row whose calls, cut to the leg, were empty (R36: one answer never ends a trip). An offline
    /// or refused answer neither counts nor resets it.
    private var emptyStreak = 0
    /// The last call of the last answer that had calls: whether it was the end of the line, and when it was due (R36:
    /// the run is over only once its terminus was the last stop listed and its time has come).
    private var lastCallAtLineEnd = false
    private var lastCallTime: Date?
    /// When the last fresh answer that had calls was fetched (R49: "lost track since").
    private(set) var lastCallsAt: Date?
    private var last = RunReading()
    /// The run's direction along the sequence and the index of its next stop, learnt from its calls.
    private var direction: Int?
    private var nextIndex: Int?
    /// The run has been seen travelling the leg's way (its current calls, not a later pass).
    private var everComing = false
    /// R301 (Change 206): the way the run goes through the boarding stop, learnt from its own calls (the boarding stop
    /// then the next one along the sequence), for a leg whose way is only the nearer-name guess (a loop line, no stop).
    private var throughWay: Int?
    /// R92: the stops in the last fresh answer's calls (a passed stop is live only if it was among them).
    private var lastAnswerIds: Set<String> = []
    /// R182 (Change 188): after a resume, the stop the run was at or heading for (the last stop when all were passed).
    /// Turned into `nextIndex` on the first read that has the line's sequence, so the registration's NEXT trip (its stops
    /// behind this one) is never taken for this run, as it is not without a relaunch.
    private var seededAnchor: String?
    /// R182 review (C) 2: the resumed stops in order, for the run's way when the leg can't say it (no `towards` on the line).
    private var seededIds: [String] = []
    /// R182: the resumed run had already passed every stop, its last included: it is over. The leg ends unconfirmed (no
    /// arrival claimed) on the first read, instead of following whatever the registration does next.
    private var seededOver = false

    /// +1 / -1 along the sequence from the boarding stop to the alighting stop (or the `towards` station); nil when
    /// the sequence can't say.
    static func legDirection(_ leg: TripPlanLeg, sequence: LineSequence?, order: [String: Int], sign: String? = nil) -> Int? {
        guard let b = order[leg.board.id] else { return nil }
        if let a = leg.alight.flatMap({ order[$0.id] }), a != b { return a > b ? 1 : -1 }
        if let towards = leg.towards.map(TripPlan.placeKey), !towards.isEmpty, let stations = sequence?.stations {
            // Walked from the boarding stop each way (a loop line lists its end twice): the side that has it; both sides,
            // the sign word, else the nearer; a tie says nothing.
            func distance(_ dir: Int) -> Int? {
                var i = b + dir
                while stations.indices.contains(i) {
                    if TripPlan.placeKey(stations[i].name) == towards { return abs(i - b) }
                    i += dir
                }
                return nil
            }
            switch (distance(1), distance(-1)) {
            case (.some, nil): return 1
            case (nil, .some): return -1
            case (.some(let f), .some(let r)):
                if let s = signDirection(sign, board: b, sequence: sequence) { return s }
                if f != r { return f < r ? 1 : -1 }
            case (nil, nil): break
            }
        }
        return signDirection(sign, board: b, sequence: sequence)
    }

    /// L2 C: before boarding, a bus leg whose way nothing else says (`legDirection` nil: no alighting stop, a front display
    /// that names an area, not a stop, "Woolwich", "Lambeth North, Lower Marsh", and no sign word) goes up its sequence:
    /// the broker gives the route the stop is on, in the order the bus runs, never turned round (bus stops are one side of
    /// the road; linesequence.go pickBranch; `TripEngine.reconcileAlight`: "a bus's sequence is one-way"). So the route is
    /// listed and its bound worked out before boarding (standing rules). Only before boarding, and only as the last word:
    /// on board the run's own calls say the way (R70/R76: an assumption never replaces a way they taught or a direction
    /// the rider saw). Never for a tube or rail line: one station id serves both ways, the order says nothing there.
    static func preBoardBusWay(_ leg: TripPlanLeg, order: [String: Int], riding: Bool) -> Int? {
        leg.mode == .bus && !riding && order[leg.board.id] != nil ? 1 : nil
    }

    /// R301 (Change 206): the way (+1 / -1 along the sequence) the calls go through `board`: the side most of the calls after
    /// the boarding stop lie on, when at least two agree and they outnumber the rest. Never one call alone (review 1, L): a
    /// TfL order break listing the stop behind first (R156) would latch the way backwards for the whole trip, and a loop
    /// line's end listed twice ("Edgware Road", 9 and 36) is placed by its first index. nil when the calls don't list the
    /// boarding stop followed by enough others.
    static func wayThrough(_ board: String, _ calls: [VehicleCall], order: [String: Int]) -> Int? {
        guard let b = order[board], let i = calls.firstIndex(where: { $0.stopId == board }) else { return nil }
        var ahead = 0, behind = 0
        for c in calls[(i + 1)...] {
            guard let n = order[c.stopId], n != b else { continue }
            if n > b { ahead += 1 } else { behind += 1 }
        }
        if ahead >= 2, ahead > behind { return 1 }
        if behind >= 2, behind > ahead { return -1 }
        return nil
    }

    /// R151 (Change 176): whether `legDirection` decides the way only by its nearer-name guess: no alighting stop to go
    /// by, the front display's name on both sides of the boarding stop (a loop line lists its end twice) and no answer
    /// from the sign word. Never true on a line that lists the name once.
    static func wayIsNearerNameGuess(_ leg: TripPlanLeg, sequence: LineSequence?, sign: String? = nil) -> Bool {
        guard leg.alight == nil, let stations = sequence?.stations,
              let b = stations.firstIndex(where: { $0.id == leg.board.id }) else { return false }
        return towardsIndex(leg, sequence: sequence, dir: 1) != nil && towardsIndex(leg, sequence: sequence, dir: -1) != nil
            && signDirection(sign, board: b, sequence: sequence) == nil
    }

    /// R49: the station the run's front display names (`leg.towards`), when the line's sequence has it beyond the
    /// boarding stop in the run's direction `dir`: the run's own end. A short-working (Jubilee 336 to West Ham on a line
    /// that goes on to Stratford) ends there, not at the end of the line. nil for words that name no station ("Blackheath
    /// Village Or North Greenwich"), the boarding stop itself, a station behind the rider, or no sequence.
    static func towardsIndex(_ leg: TripPlanLeg, sequence: LineSequence?, dir: Int) -> Int? {
        guard let stations = sequence?.stations, let towards = leg.towards.map(TripPlan.placeKey), !towards.isEmpty, dir != 0,
              let b = stations.firstIndex(where: { $0.id == leg.board.id }) else { return nil }
        // The first one after the boarding stop the run's way (a loop line lists its end twice).
        var i = b + dir
        while stations.indices.contains(i) {
            if TripPlan.placeKey(stations[i].name) == towards { return i }
            i += dir
        }
        return nil
    }

    /// "Eastbound" at the boarding stop: the neighbouring station that lies east of it is the way the leg goes, but
    /// only when that is unambiguous: within 45° of the sign's heading, and the other neighbour more than 135° off (West
    /// Ham's Jubilee "Westbound" runs south to Canning Town, 97° off, while Stratford is 65° off: no direction).
    /// nil for a word with no compass point (Inner Rail, Clockwise), no positions, or an ambiguous line.
    static func signDirection(_ sign: String?, board b: Int, sequence: LineSequence?) -> Int? {
        guard let word = sign?.lowercased(), let stations = sequence?.stations, stations.indices.contains(b),
              let lat0 = stations[b].lat, let lon0 = stations[b].lon else { return nil }
        let heading: Double
        if word.hasPrefix("north") { heading = 0 }
        else if word.hasPrefix("east") { heading = 90 }
        else if word.hasPrefix("south") { heading = 180 }
        else if word.hasPrefix("west") { heading = 270 }
        else { return nil }
        var diffs: [(dir: Int, diff: Double)] = []
        for d in [1, -1] where stations.indices.contains(b + d) {
            guard let lat = stations[b + d].lat, let lon = stations[b + d].lon else { continue }
            let p1 = lat0 * .pi / 180, p2 = lat * .pi / 180, dl = (lon - lon0) * .pi / 180
            let y = sin(dl) * cos(p2), x = cos(p1) * sin(p2) - sin(p1) * cos(p2) * cos(dl)
            guard x.isFinite, y.isFinite, x != 0 || y != 0 else { continue }
            let bearing = (atan2(y, x) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
            var diff = abs(bearing - heading).truncatingRemainder(dividingBy: 360)
            if diff > 180 { diff = 360 - diff }
            diffs.append((d, diff))
        }
        guard let best = diffs.min(by: { $0.diff < $1.diff }), best.diff <= 45 else { return nil }
        if let other = diffs.first(where: { $0.dir != best.dir }), other.diff <= 135 { return nil }
        return best.dir
    }

    /// The calls split where they turn round or repeat a stop, each with its direction along the sequence (nil for a
    /// single call). Calls off the sequence end the list once it has started (the vehicle's next route).
    static func segments(_ calls: [VehicleCall], order: [String: Int], tolerateOrder: Bool = false) -> [(calls: [VehicleCall], dir: Int?)] {
        var segs: [(calls: [VehicleCall], dir: Int?)] = []
        var cur: [VehicleCall] = []
        var curDir: Int?
        var lastIdx: Int?
        var lastTime: Date?
        for (k, c) in calls.enumerated() {
            guard date(c.expectedAt) != nil else { continue }
            guard let i = order[c.stopId] else {
                if cur.isEmpty && segs.isEmpty { continue } else { break }
            }
            if let l = lastIdx {
                // R86: a neighbouring stop listed out of order is part of this run, at its place in the line.
                if tolerateOrder, let way = outOfOrderNeighbour(calls, after: k, index: order, at: i, farthest: l, direction: curDir,
                                                 time: date(c.expectedAt), farthestTime: lastTime) {
                    var at = cur.count
                    while at > 0, let p = order[cur[at - 1].stopId], (p - i) * way > 0 { at -= 1 }
                    cur.insert(c, at: at)
                    continue
                }
                let d = i > l ? 1 : (i < l ? -1 : 0)
                if d == 0 || (curDir != nil && d != curDir) {
                    segs.append((cur, curDir))
                    cur = [c]; curDir = nil; lastIdx = i; lastTime = date(c.expectedAt)
                    continue
                }
                curDir = d
            }
            cur.append(c)
            lastIdx = i
            lastTime = date(c.expectedAt)
        }
        if !cur.isEmpty { segs.append((cur, curDir)) }
        return segs
    }

    /// R90 (Change 151, trams): calls that are single strays inside the list, dropped. A call off the sequence with calls on
    /// the sequence after it, or a call that runs against the order the list has set (or repeats the one before) while the
    /// next call on the sequence carries on the set way. A turn round (the next trip: its calls keep going back) and a
    /// list's last call are never touched, so `cut` still ends the trip where it did.
    static func withoutStrays(_ calls: [VehicleCall], order: [String: Int], way known: Int? = nil) -> [VehicleCall] {
        guard calls.count > 2, !order.isEmpty else { return calls }
        var out: [VehicleCall] = []
        var last: Int?
        var way: Int? = known
        for (n, c) in calls.enumerated() {
            let ahead = calls[(n + 1)...].compactMap { order[$0.stopId] }
            guard let i = order[c.stopId] else {
                // Off the sequence: a stray only when the list goes on along the sequence after it.
                if last != nil, !ahead.isEmpty { continue }
                out.append(c)
                continue
            }
            if let l = last {
                let d = i > l ? 1 : (i < l ? -1 : 0)
                if let way, d != way, let next = ahead.first, (next - l) * way > 0 { continue }
                if d != 0 { way = way ?? d }
            }
            out.append(c)
            last = i
        }
        return out
    }

    /// R310: one id listed twice in a row within `sameCallSlack` (an arrival and a departure time).
    static func listedTwiceInARow(_ a: VehicleCall, _ b: VehicleCall) -> Bool {
        guard a.stopId == b.stopId, let ta = date(a.expectedAt), let tb = date(b.expectedAt) else { return false }
        return abs(tb.timeIntervalSince(ta)) <= sameCallSlack
    }

    /// R310 (Change 207): TfL lists some stations under two ids in one answer, and only one of them is on the line's
    /// sequence: on the Elizabeth line Whitechapel as `910GWCHAPEL` and `910GWCHAPXR` (the pair's order swapping between
    /// answers), Liverpool Street as `910GLIVST` and `910GLIVSTLL`, Paddington as `910GPADTON` and `910GPADTLL`, Abbey Wood
    /// as `910GABWD` and `910GABWDXR`. `cut` ended the calls at the id off the sequence, so every central-section ride read
    /// as "now ends at Canary Wharf" or "at Whitechapel". A call off the sequence whose station name is one sequence
    /// station's (and no other's) is that station: it takes the sequence's id and name, and a call right after (or
    /// before) it for the same station is one call, with the time of the call under the sequence's own id. The leg's own
    /// boarding and alighting ids and the run's terminus (`keep`) are never renamed, and a station listed twice apart (a
    /// vehicle passing again) is left as it was. TfL also lists one id twice in a row (`910GFRNDXR` twice at 19:45 on
    /// g048, 14 Oct; Barking at 22:20 and 22:21 on g092): within `sameCallSlack` that is one call, the first kept (kept
    /// twice, `cut` ended the trip there), only when the run passes through: a stop on the line listed before the pair and the next
    /// one after it on the other side, or, at the head of the list, the next one the leg's `way`. A pair at an end of the
    /// line, with the calls either side on the same side of it, or at the head of the list with the next stop against the
    /// leg's way (or no way known) may be a turn round (Aldgate at 15:55 and 15:56 on g006, then back; a train reversing
    /// at Paddington): it stays as TfL listed it. Not for buses: a bus stop's id is one
    /// side of the road, and the other side has the same name.
    static func sameStationIds(_ calls: [VehicleCall], sequence: LineSequence?, keep: Set<String>, way: Int? = nil) -> [VehicleCall] {
        guard let stations = sequence?.stations, !stations.isEmpty else { return calls }
        let onLine = Set(stations.map(\.id))
        var index: [String: Int] = [:]
        for (i, s) in stations.enumerated() where index[s.id] == nil { index[s.id] = i }
        guard calls.contains(where: { !onLine.contains($0.stopId) })
                || zip(calls, calls.dropFirst()).contains(where: listedTwiceInARow) else { return calls }
        var byPlace: [String: LineStation] = [:]
        var ambiguous = Set<String>()
        for s in stations {
            let key = TripPlan.placeKey(s.name)
            guard !key.isEmpty else { continue }
            if let other = byPlace[key], other.id != s.id { ambiguous.insert(key) } else { byPlace[key] = s }
        }
        /// A call's place on the line: its own id, else the one station its name is (review N4: the lookahead reads raw calls).
        func place(_ c: VehicleCall) -> Int? {
            if let i = index[c.stopId] { return i }
            let key = TripPlan.placeKey(c.stopName)
            guard !keep.contains(c.stopId), !ambiguous.contains(key), let s = byPlace[key] else { return nil }
            return index[s.id]
        }
        var out: [VehicleCall] = []
        var lastWasAlias = false
        for (k, c) in calls.enumerated() {
            var call = c
            var isAlias = false
            let key = TripPlan.placeKey(c.stopName)
            if !onLine.contains(c.stopId), !keep.contains(c.stopId), !ambiguous.contains(key), let s = byPlace[key] {
                call = VehicleCall(stopId: s.id, stopName: s.name, expectedAt: c.expectedAt)
                isAlias = true
            }
            if let prev = out.last, !isAlias, !lastWasAlias, listedTwiceInARow(prev, call) {
                let passesThrough: Bool = {
                    guard let i = index[call.stopId], i != 0, i != stations.count - 1,
                          let after = calls[(k + 1)...].lazy.compactMap(place).first(where: { $0 != i }) else { return false }
                    guard let before = out.dropLast().reversed().lazy.compactMap({ index[$0.stopId] }).first else {
                        // Re-review (Change 207) S: at the head of the list, kept, `cut` gave the trip that one stop (g092:
                        // Barking alone, neither West Ham nor Monument). Passing through when the next stop lies the leg's
                        // way; one the other way may be a reversal (a train turning at Paddington), and stays.
                        return way.map { (after - i) * $0 > 0 } ?? false
                    }
                    return (before - i) * (after - i) < 0
                }()
                if passesThrough { continue }
            }
            if let prev = out.last, prev.stopId == call.stopId, isAlias || lastWasAlias {
                // Review (Change 207) N3: the call under the sequence's own id keeps its time (the pair's order swaps).
                if lastWasAlias, !isAlias { out[out.count - 1] = call }
                lastWasAlias = lastWasAlias && isAlias
                continue
            }
            out.append(call)
            lastWasAlias = isAlias
        }
        return out
    }

    /// R46: what the rider last saw, kept (carried) until a fresh answer replaces it; an empty answer then keeps it too
    /// (R36), never redrawing the rider at the boarding stop.
    mutating func seed(_ stops: [TripProgressStop], asOf: Date?) {
        last.stops = stops.map(\.carried)
        everHadCalls = true
        lastCallsAt = asOf
        // R182 (b): with every stop passed (or no time on the stop still ahead) the last stop's time, else when the snapshot
        // was fetched: without one, a run lost after a relaunch could never be "long past" and never ended.
        lastCallTime = stops.last(where: { $0.status != .passed })?.time?.best ?? stops.last?.time?.best
            ?? asOf.flatMap { $0.isFiniteInstant ? $0 : nil }
        // R182 (a): the rider was on board, so the run had been coming the leg's way, and it was at or heading for this stop.
        everComing = true
        seededAnchor = stops.first(where: { $0.status != .passed && $0.status != .skipped })?.id ?? stops.last?.id
        seededIds = stops.map(\.id)
        // R182 (c): every stop passed, the last one included: the run is over (said by `read`, with no alighting stop).
        seededOver = stops.allSatisfy { $0.status == .passed || $0.status == .skipped }
        // Review (Change 125): the alighting stop the rider last saw coming, with its time, so a relaunch after the
        // vehicle got there (no calls left) still arrives instead of staying lost for ever.
        for s in stops where s.status != .passed {
            if let t = s.time?.best, t.isFiniteInstant { lastPredicted[s.id] = t }
            if s.isAlighting {
                alightSeen = true
                alightWasNext = s.status == .next || s.status == .current
            }
        }
        if stops.contains(where: { $0.isBoarding && $0.status == .passed }) {
            last.leftBoarding = true
            last.leftAt = stops.first(where: \.isBoarding)?.time?.best
        }
    }

    init(mode: WireMode) {
        self.mode = mode
        motion = PredictionSmoother(mode: mode.rawValue, policy: .motion)
        rider = PredictionSmoother(mode: mode.rawValue, policy: .rider)
        last.precision = mode == .bus || mode == .replacementBus ? .seconds : .wholeMinutes
    }

    var isBus: Bool { mode == .bus || mode == .replacementBus }

    static func date(_ s: String) -> Date? { DepartureFormatting.date(fromISO8601: s).flatMap { $0.isFiniteInstant ? $0 : nil } }

    /// R86: how many places behind the farthest call a stop may be listed and still be a neighbour out of order.
    static let orderSlack = 8
    /// R86: how many of the calls after it are looked at for the run carrying on beyond the farthest call.
    static let orderLookahead = 4
    /// R86: how far (seconds) its time may be from the farthest call's: neighbouring stops are seconds apart, a vehicle's
    /// next trip starts after it has turned round.
    static let orderSlackSeconds: TimeInterval = 180

    /// R86: TfL lists a vehicle's calls by time to station, so two neighbouring stops a few seconds apart can come the wrong
    /// way round against the line's order (Plumstead Corner before Purrett Road, in every poll that night). Such a call (the
    /// call at `k`, the stop at line index `i`, `l` the farthest index so far) is not the vehicle's next trip: it is within
    /// `orderSlack` places of `l` and the run carries on beyond `l` in the next few calls, which a trip turning round after its
    /// last stop never does, and its time is within `orderSlackSeconds` of the farthest call's. Returns the way the run goes
    /// (+1/-1), or nil when this is not such a call. `direction` is the run's own way when known; with none, the way is the
    /// opposite of this step.
    static func outOfOrderNeighbour(_ calls: [VehicleCall], after k: Int, index: [String: Int], at i: Int, farthest l: Int,
                                    direction: Int?, time: Date?, farthestTime: Date?) -> Int? {
        guard i != l, abs(i - l) <= orderSlack, let time, let farthestTime,
              abs(time.timeIntervalSince(farthestTime)) <= orderSlackSeconds else { return nil }
        let step = i > l ? 1 : -1
        let way = direction ?? -step
        guard step == -way else { return nil }
        // Before the run's way is known, only the very next call may say it (the pair swapped, the run going on at once).
        let window = direction == nil ? 1 : orderLookahead
        var looked = 0
        for c in calls[(k + 1)...] {
            guard looked < window else { break }
            guard let j = index[c.stopId] else { continue }
            looked += 1
            if (j - l) * way > 0 { return way }
        }
        return nil
    }

    /// The calls of THIS trip: in the line's order from the boarding stop's branch, stopping at the terminus (the
    /// registration or train number carries on into the vehicle's next trip, whose stops come after it), at a stop
    /// listed twice, or at a stop that runs against the order. Calls with an unreadable time are dropped.
    /// R86: `tolerateOrder` (buses only: a bus stop's id is one direction's, where a tube, DLR or Elizabeth line station's id is
    /// shared by both, so a train turning back at a station must never read as a neighbour out of order) keeps a neighbouring
    /// stop listed out of order (see `outOfOrderNeighbour`).
    /// `direction` (+1/-1 along the sequence) and `notBehind` (the sequence index of the next stop last time) are the
    /// run's own, remembered across answers: a train that keeps its number when it reverses at the end of the line
    /// lists stops going the other way, or behind where it was; that is its next trip, never this run (review 14 Oct).
    static func cut(_ calls: [VehicleCall], sequence: LineSequence?, terminus: String?, direction known: Int? = nil, tolerateOrder: Bool = false,
                    notBehind: Int? = nil) -> [VehicleCall] {
        var index: [String: Int] = [:]
        for (i, s) in (sequence?.stations ?? []).enumerated() where index[s.id] == nil { index[s.id] = i }
        var out: [VehicleCall] = []
        var seen = Set<String>()
        var lastIndex: Int?
        var lastTime: Date?
        var direction: Int? = known
        for (k, c) in calls.enumerated() {
            guard date(c.expectedAt) != nil else { continue }
            if seen.contains(c.stopId) { break }
            if !index.isEmpty {
                guard let i = index[c.stopId] else {
                    if out.isEmpty { continue } else { break }
                }
                if lastIndex == nil, let known, let nb = notBehind, (i - nb) * known < 0 {
                    // R132: TfL's alternating cache can list the stop the run just left (the boarding stop) first, then the calls
                    // ahead as usual. A first call within `orderSlack` places behind where the run was, followed by a call that is
                    // not behind, is that stale neighbour: leave it out and keep the rest. A list that carries on going back
                    // (the next call is behind too), or that ends there, is the vehicle's next trip, all of it (review 14 Oct).
                    let next = calls[(k + 1)...].first { date($0.expectedAt) != nil && index[$0.stopId] != nil }.flatMap { index[$0.stopId] }
                    guard abs(i - nb) <= orderSlack, let next, (next - nb) * known >= 0 else { break }
                    continue
                }
                if let l = lastIndex {
                    if i == l { break }
                    // R86: a neighbouring stop listed out of order is part of this run, at its place in the line.
                    if tolerateOrder, let way = outOfOrderNeighbour(calls, after: k, index: index, at: i, farthest: l, direction: direction,
                                                     time: date(c.expectedAt), farthestTime: lastTime) {
                        var at = out.count
                        while at > 0, let p = index[out[at - 1].stopId], (p - i) * way > 0 { at -= 1 }
                        // Put back at the front, it is the run's first call now: never behind where the run was (notBehind).
                        if at == 0, let known, let nb = notBehind, (i - nb) * known < 0 { continue }
                        out.insert(c, at: at)
                        seen.insert(c.stopId)
                        if let terminus, c.stopId == terminus { break }
                        continue
                    }
                    let d = i > l ? 1 : -1
                    if let direction, d != direction {
                        // The list starts going the other way from the run's own direction: all of it is the next trip.
                        if out.count == 1, known != nil { return [] }
                        break
                    }
                    direction = d
                }
                lastIndex = i
                lastTime = date(c.expectedAt)
            }
            out.append(c)
            seen.insert(c.stopId)
            if let terminus, c.stopId == terminus { break }
        }
        return out
    }

    mutating func read(_ evidence: RunEvidence, _ ctx: RunContext) -> RunReading {
        // R182 (c): a resumed run that had already passed every stop is over, whatever its registration does next.
        if seededOver, ctx.leg.alight == nil {
            last.unconfirmedEnd = true
            return last
        }
        guard case .vehicle(let result) = evidence, let answer = result.value else { return last }
        let fresh: Bool = if case .fresh = result { true } else { false }
        let seq = ctx.sequence
        let board = ctx.leg.board.id
        let alight = ctx.leg.alight?.id
        var order: [String: Int] = [:]
        for (i, s) in (seq?.stations ?? []).enumerated() where order[s.id] == nil { order[s.id] = i }
        // R310 (Change 207): one station, one id (TfL's second Elizabeth line ids for Whitechapel, Liverpool Street). The
        // leg's way (never the nearer-name guess) tells a pair at the head of the list passing through from a reversal.
        let signWord = ctx.sign ?? ctx.leg.direction?.sign
        let headWay = Self.wayIsNearerNameGuess(ctx.leg, sequence: seq, sign: signWord) ? nil
            : Self.legDirection(ctx.leg, sequence: seq, order: order, sign: signWord)
        let given = isBus ? answer
            : Self.sameStationIds(answer, sequence: seq, keep: Set([board, alight, ctx.run?.stopFollowingAt].compactMap { $0 }),
                                  way: headWay)
        // R182 (a): after a resume, where the run was is where its calls may start (never its next trip, behind it).
        if nextIndex == nil, let anchor = seededAnchor, let i = order[anchor] {
            nextIndex = i
            seededAnchor = nil
            // Review (C) 2: with no way from the leg, `cut` needs one for `notBehind`: the resumed stops' own order gives it.
            let seen = seededIds.compactMap { order[$0] }
            if direction == nil, let a = seen.first, let b = seen.last, a != b { direction = b > a ? 1 : -1 }
        }
        // R90 (Change 151): TfL's tram predictions carry stray calls (Elmers End between Sandilands and Lebanon Road for a
        // Wimbledon tram, seen live 15 Oct); `cut` ends the list at the first stop that runs against the order.
        // The run's direction comes from the LEG (boarding → alighting stop, or towards), never from whatever calls
        // arrive: tube stations share one id both ways, so a train passing the other way first (to reverse at the end
        // of the line) must read as "not yet coming", never "left" or "vanished" (review 14 Oct).
        var legDir = Self.legDirection(ctx.leg, sequence: seq, order: order, sign: ctx.sign ?? ctx.leg.direction?.sign)
            ?? Self.preBoardBusWay(ctx.leg, order: order, riding: ctx.riding)
        // R301 (Change 206): with no alighting stop (a board-row trip) on a loop line that lists the front display's name on
        // both sides of the boarding stop, and no answer from the sign word, the way is only the nearer-name guess (R151):
        // from Aldgate it said "back towards Edgware Road (9)", every forward answer of the rider's train read as "the other
        // way", and nothing could ever say it left. The run's own calls through the boarding stop say the way; until they
        // do, the way is unknown (never the guess), so the board row's absence decides "left", as for any unknown way.
        if legDir != nil, Self.wayIsNearerNameGuess(ctx.leg, sequence: seq, sign: ctx.sign ?? ctx.leg.direction?.sign) {
            if throughWay == nil { throughWay = Self.wayThrough(board, given, order: order) }
            legDir = throughWay
        }
        let calls = mode == .tram ? Self.withoutStrays(given, order: order, way: legDir) : given
        let cut: [VehicleCall]
        var chosenIsCurrent = legDir == nil
        if let legDir {
            let segs = Self.segments(calls, order: order, tolerateOrder: isBus)
            func goesTheLegsWay(_ s: (calls: [VehicleCall], dir: Int?)) -> Bool { s.dir == nil || s.dir == legDir }
            var chosen: [VehicleCall] = []
            if let first = segs.first, goesTheLegsWay(first) {
                chosen = first.calls
                chosenIsCurrent = true
                everComing = true
            } else if !everComing {
                // Heading the other way for now. Its later pass the leg's way (if listed) gives the times; until it
                // turns, nothing it does says the rider's train left or vanished.
                if let later = segs.dropFirst().first(where: goesTheLegsWay) {
                    chosen = later.calls
                } else if !segs.isEmpty || !calls.isEmpty {
                    // An answer with calls (the other way) is not an empty one: "two empty answers in a row" restarts.
                    if fresh { emptyStreak = 0 }
                    var r = RunReading()
                    r.precision = isBus ? .seconds : .wholeMinutes
                    // R301 (Change 206, J): nothing in this answer goes the leg's way, so it says nothing about the way:
                    // unknown, never "known" by default, or the engine's board-row rule (two fresh boards without the
                    // row, 90 s past its time) could never say "left" and the leg waited for ever.
                    r.directionKnown = false
                    last = r
                    return r
                }
            }
            cut = Self.cut(chosen, sequence: seq, terminus: ctx.run?.stopFollowingAt, direction: legDir, tolerateOrder: isBus,
                           notBehind: everComing ? nextIndex : nil)
        } else {
            // Nothing says which way: before boarding no direction is learnt (review 14 Oct).
            cut = Self.cut(calls, sequence: seq, terminus: ctx.run?.stopFollowingAt, direction: direction, tolerateOrder: isBus, notBehind: nextIndex)
        }
        // Change 198 review (L) B1, R206: a fresh answer whose first call is more than `absentNeighbour` stops ahead of where
        // the run was (its next stop last time) and not due within `absentNextDue` is a TfL glitch (one call far ahead, 13
        // min away), before boarding or on board, before or beyond the rider's stop. It is no data: nothing is learnt from it
        // (the next stop, predictions, streaks), and the stops keep their last state, carried. Learnt from, it moved the next
        // stop on, and every real answer after it was cut as the run's next trip: blind for the rest of the ride. A real
        // jump (a long suspension) has its first call due soon, and is read.
        // Change 199 (L's S1 on 198): with no next stop known yet (the trip's first answer), before boarding the boarding stop
        // stands in for it: a first answer that is the glitch is no data either.
        if fresh, let n = nextIndex ?? (ctx.riding ? nil : order[ctx.leg.board.id]), let way = legDir ?? direction,
           let firstCall = cut.first, let first = order[firstCall.stopId],
           (first - n) * way > Self.absentNeighbour,
           !(Self.date(firstCall.expectedAt).map { $0 <= ctx.now.addingTimeInterval(Self.absentNextDue) } ?? false) {
            var r = last
            r.stops = last.stops.map(\.carried)
            return r
        }
        // With no direction known nothing is learnt before boarding; on board the run's own calls may teach it.
        let mayLearn = legDir == nil && ctx.riding
        let vehicle = ctx.run?.vehicle
        let motionCalls = motion.ingest(cut, vehicle: vehicle)
        let riderCalls = rider.ingest(cut, vehicle: vehicle)
        for c in motionCalls { if let d = Self.date(c.expectedAt) { lastPredicted[c.stopId] = d } }
        if !motionCalls.isEmpty { mapCalls = motionCalls }
        // Rider times never earlier than the vehicle's progress allows: a stop still predicted is not in the past, and
        // no stop is reached before the one before it (R12).
        var riderTime: [String: Date] = [:]
        var floor = ctx.now
        for c in riderCalls where riderTime[c.stopId] == nil {
            guard let t = Self.date(c.expectedAt) else { continue }
            let shown = max(t, floor)
            riderTime[c.stopId] = shown
            floor = shown
        }
        let ids = cut.map(\.stopId)
        if !cut.isEmpty { everHadCalls = true }
        if fresh { emptyStreak = cut.isEmpty ? emptyStreak + 1 : 0 }

        var r = RunReading()
        r.precision = isBus ? .seconds : .wholeMinutes
        r.directionKnown = legDir != nil || direction != nil
        r.boardingTime = riderTime[board]
        r.endsBefore = last.endsBefore
        r.leftBoarding = last.leftBoarding
        r.leftAt = last.leftAt
        r.alightReached = last.alightReached
        r.reachedAt = last.reachedAt

        let previousStops = Dictionary(last.stops.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let previousIds = lastAnswerIds
        if fresh, !cut.isEmpty { lastAnswerIds = Set(ids) }
        let boardIndex = order[board]
        let alightIndex = alight.flatMap { order[$0] }
        // Which way the run goes along the sequence (+1 or -1), from the calls themselves.
        let callIdx = ids.compactMap { order[$0] }
        let dir = legDir ?? (callIdx.count >= 2 ? (callIdx[1] > callIdx[0] ? 1 : -1)
            : (direction ?? alightIndex.flatMap { a in boardIndex.map { a >= $0 ? 1 : -1 } } ?? 1))
        if mayLearn, callIdx.count >= 2 { direction = dir }
        func after(_ i: Int, _ j: Int) -> Bool { dir > 0 ? i > j : i < j }
        // R49: with no alighting stop, the run's own destination (its front display) is its end when the line has it.
        let towardsIdx = alight == nil ? Self.towardsIndex(ctx.leg, sequence: seq, dir: dir) : nil
        if let l = cut.last {
            let li = order[l.stopId]
            lastCallAtLineEnd = l.stopId == ctx.run?.stopFollowingAt
                || (seq.map { s in li == (dir > 0 ? s.stations.count - 1 : 0) } ?? false)
                || (towardsIdx.flatMap { t in li.map { $0 == t || after($0, t) } } ?? false)
            lastCallTime = Self.date(l.expectedAt)
            if fresh { lastCallsAt = ctx.now }
        }
        // R203 (Change 197): an answer beyond the rider's stop that neither lists it nor anything beside it, with the stop
        // not due soon and its own first call not due soon, is a TfL glitch (x1-circle-ou: Westminster alone, 13 min
        // away). It must not move the run on either: the next real answer would read as behind it (the next trip).
        let glitchBeyond: Bool = {
            guard let alight, let a = alightIndex, fresh, !calls.isEmpty, callIdx.count == ids.count, let last = callIdx.last,
                  after(last, a), !calls.contains(where: { $0.stopId == alight }) else { return false }
            let besideIt = callIdx.contains { after($0, a) && abs($0 - a) <= Self.absentNeighbour }
            let soon = lastPredicted[alight].map { $0 <= ctx.now.addingTimeInterval(Self.absentSoon) } ?? false
            let nextDue = cut.first.flatMap { Self.date($0.expectedAt) }.map { $0 <= ctx.now.addingTimeInterval(Self.absentNextDue) } ?? false
            return !(besideIt || soon || nextDue)
        }()
        if !glitchBeyond, chosenIsCurrent, legDir != nil || mayLearn, let first = callIdx.first, nextIndex.map({ (first - $0) * dir >= 0 }) ?? true { nextIndex = first }
        // R49: the run has gone from a fresh answer: what is shown is the last good answer, as of when it was fetched.
        // R134 (Change 167): not when the alighting stop was the next stop and its time has come: TfL drops a stop the vehicle is
        // reaching, so the empty answer is the vehicle arriving (the arrival is declared on the second one, below), not a lost run.
        let arrivingAtAlight = alight.map { a in
            alightSeen && alightWasNext && (lastPredicted[a].map { $0 <= ctx.now.addingTimeInterval(90) } ?? false)
        } ?? false
        r.lostSince = cut.isEmpty && everHadCalls && emptyStreak >= 1 && !arrivingAtAlight ? (lastCallsAt ?? ctx.now) : nil

        if fresh {
            if cut.isEmpty {
                r.vanished = everHadCalls || calls.isEmpty
            } else if !ids.contains(board) {
                // Every call is beyond the boarding stop: it has left. With no sequence, a run whose boarding time
                // has passed and which still has calls has left.
                let beyond = boardIndex.map { b in callIdx.count == ids.count && callIdx.allSatisfy { after($0, b) } }
                    ?? (lastPredicted[board].map { $0 <= ctx.now.addingTimeInterval(60) } ?? false)
                // R206 (Change 198; L's review of 197, S1): a TfL glitch answer listing only stops far beyond the boarding
                // stop while the vehicle was not yet near it is no data, not "left" (with no next stop known yet, so the
                // guard above could not judge it). It counts only when it lists one of the next `absentNeighbour` stops
                // after the boarding stop, or the boarding stop was due within `absentSoon`, or its first call is due within
                // `absentNextDue` (Change 197's thresholds for the alighting stop).
                let glitch: Bool = {
                    guard let b = boardIndex, beyond else { return false }
                    let besideIt = callIdx.contains { after($0, b) && abs($0 - b) <= Self.absentNeighbour }
                    let soon = lastPredicted[board].map { $0 <= ctx.now.addingTimeInterval(Self.absentSoon) } ?? false
                    let nextDue = cut.first.flatMap { Self.date($0.expectedAt) }.map { $0 <= ctx.now.addingTimeInterval(Self.absentNextDue) } ?? false
                    return !(besideIt || soon || nextDue)
                }()
                // With no direction known, the calls never say "left" (a pass the other way lists the same stop ids):
                // the engine judges it from the board row alone.
                if beyond, !glitch, !r.leftBoarding, legDir != nil { r.leftBoarding = true; r.leftAt = lastPredicted[board] ?? ctx.now }
            }
        }

        if let alight {
            // R156: an answer that goes beyond the rider's stop while TfL's raw answer does not list it anywhere (before `cut`
            // ends the list at an order break). Answers that end before the stop (it is beyond TfL's horizon) never count
            // (review 1: they would build a streak that let ONE omitting answer pass the stop later).
            if fresh, !calls.isEmpty {
                let goesBeyond = alightIndex.flatMap { a in callIdx.last.map { after($0, a) } } ?? false
                let beyondWithoutIt = goesBeyond && callIdx.count == ids.count && !calls.contains { $0.stopId == alight }
                // R203 (Change 197, x1-circle-ou 14 Oct 21:39:57-21:40:17): TfL answered twice with ONE call, Westminster,
                // five stops beyond Cannon Street and 13 minutes away, then listed Cannon Street again; the trip said
                // "arrived" ~5.5 min early. An answer beyond the stop counts only when it lists one of the next
                // `absentNeighbour` stops after it (a train running through, or leaving it: Russell Square after King's
                // Cross), or the stop's last time is within `absentSoon`, or its first call is due within `absentNextDue`
                // (the train's real next stop; review: a resume long after the train passed, the stop never seen). One
                // that does none of these is a glitch: it neither counts nor clears the streak.
                if !beyondWithoutIt { alightAbsentStreak = 0 } else if !glitchBeyond { alightAbsentStreak += 1 }
                // R115: every call beyond the stop, which was never listed: past it, with no arrival to see. Two fresh
                // answers in a row (never one); any other fresh answer with calls (one listing a stop before it) resets it.
                // Review of #350: never when TfL's raw answer lists the stop (R156's check: the cut may end at an order
                // break before it), and "never listed" is TfL's answers on this ride, never a resumed snapshot.
                let allBeyond = !alightListed && !glitchBeyond && callIdx.count == ids.count && !callIdx.isEmpty
                    && !calls.contains { $0.stopId == alight }
                    && (alightIndex.map { a in callIdx.allSatisfy { after($0, a) } } ?? false)
                if allBeyond {
                    beyondUnlistedStreak += 1
                    if beyondUnlistedStreak >= 2, beyondUnlistedSince == nil { beyondUnlistedSince = ctx.now }
                    // B2: the stop after the rider's, as near it as listed, and the run's newest time there.
                    if let f = cut.first, let fi = order[f.stopId], let ft = Self.date(f.expectedAt), ft.isFiniteInstant {
                        if let b = beyondUnlistedFirst, after(fi, b.index) {
                            // Gone on beyond it: its last time there stays.
                        } else {
                            beyondUnlistedFirst = (fi, ft)
                        }
                    }
                } else {
                    beyondUnlistedStreak = 0
                    beyondUnlistedSince = nil
                    beyondUnlistedFirst = nil
                }
            }
            r.beyondUnlistedSince = alightListed ? nil : beyondUnlistedSince
            r.beyondUnlistedFirstCall = r.beyondUnlistedSince == nil ? nil : beyondUnlistedFirst?.time
            // R223 (Change 199): a short end is wrong once a fresh answer lists the run beyond it: it does not end there.
            if fresh, let e = r.endsBefore, let ei = order[e.id], let l = callIdx.last, callIdx.count == ids.count, after(l, ei) {
                r.endsBefore = nil
                curtailStreak = 0
                curtailStop = nil
            }
            // R310 (Change 207): the calls were cut short at an order break (a stop off the line's sequence, or neighbours
            // listed out of order: Bakerloo, Piccadilly, buses in the 16 Oct sweep) while TfL still lists the rider's stop:
            // the run calls there, so it is no short-working, and one shown ends. Review (Change 207) S1: after the tram
            // strays are dropped (`calls`). S2: on THIS trip only: the stop listed before the boarding stop (a pass the other
            // way before the run turns) or after a stop listed twice (its next trip round a loop) does not count.
            let answerListsAlight: Bool = {
                guard let i = calls.firstIndex(where: { $0.stopId == alight }) else { return false }
                if let b = calls.firstIndex(where: { $0.stopId == board }), b > i { return false }
                // An id listed twice in a row (an arrival and a departure, g092's Barking at the head of the list) is no
                // next trip.
                var seenIds = Set<String>()
                for (n, c) in calls[..<i].enumerated() where !seenIds.insert(c.stopId).inserted {
                    if n > 0, Self.listedTwiceInARow(calls[n - 1], c) { continue }
                    return false
                }
                return true
            }()
            if fresh, answerListsAlight {
                r.endsBefore = nil
                curtailStreak = 0
                curtailStop = nil
            }
            r.alightTime = riderTime[alight] ?? (r.alightReached ? r.reachedAt : nil)
            if ids.contains(alight) {
                alightSeen = true
                alightListed = true
                curtailStreak = 0
                curtailStop = nil
                r.endsBefore = nil
                r.alightNext = ids.first == alight && !ids.contains(board)
            } else if fresh, !r.alightReached {
                let lastIdx = callIdx.last
                if cut.isEmpty {
                    // Nothing left: it got there if the alighting stop was next or its time has come. Two fresh empty
                    // answers in a row, never one (R36; re-review, Change 125: a TfL blip right after a relaunch).
                    if alightSeen, emptyStreak >= 2,
                       alightWasNext || (lastPredicted[alight].map { $0 <= ctx.now.addingTimeInterval(90) } ?? false) {
                        r.alightReached = true
                        r.reachedAt = lastPredicted[alight] ?? ctx.now
                    }
                } else if let a = alightIndex, let l = lastIdx, callIdx.count == ids.count {
                    if after(l, a) || l == a {
                        // Calls beyond the alighting stop and not it: passed. R90 (Change 151, trams): TfL's tram answers
                        // alternate between two caches, one of which leaves a stop out of the list (East Croydon, 06:00-06:03
                        // on 15 Oct, 14 minutes before the tram got there), so a tram's stop is passed by its absence only
                        // once its last prediction is near.
                        // A stop never listed has no prediction to be near (review of a3c29ea: the omitting cache left East
                        // Croydon out from the start and the tram "arrived" at 06:05): a tram's stop must have been seen.
                        let near = alightSeen && (lastPredicted[alight].map { $0 <= ctx.now.addingTimeInterval(Self.tramDropHorizon) } ?? false)
                        // R156 (Change 189): on the tube, Overground and Elizabeth line (followed by train number) an order
                        // break cuts the calls "beyond" the stop while TfL still lists it (Victoria a second before St James's
                        // Park, on board: "arrived" up to 16 min early). Passed by absence only when its last time is near, or
                        // when two fresh answers in a row go beyond it without listing it (a stop the train runs through, or a
                        // resume after the train passed it). Buses keep their rule (`tolerateOrder` puts an out-of-order
                        // neighbour back); trams keep theirs (Change 151).
                        // R222 (Change 199, L1-1): a bus passes by absence on one answer only a stop TfL listed. One it never
                        // listed (the 380 diverted around Woolwich Dockyard until 30 Oct, a closed stop) is never "arrived":
                        // two answers beyond it say the bus skips it.
                        // Review 1 (L) S1: nor one TfL listed far ahead and then dropped (a diversion announced mid-ride):
                        // only when its last time was within `absentSoon`.
                        let busNear = alightSeen && (lastPredicted[alight].map { $0 <= ctx.now.addingTimeInterval(Self.absentSoon) } ?? false)
                        let dropped = isBus ? busNear : (mode == .tram ? near : near || alightAbsentStreak >= 2)
                        // Change 176 (g080): never while the run has not left the boarding stop. TfL listed Victoria a
                        // second before St James's Park with the train still at Barbican; the cut at that order break
                        // ended "beyond" the rider's stop, and the trip said "arrived" 13 minutes early.
                        let underway = r.leftBoarding || ctx.riding
                        if (alightSeen || r.leftBoarding), dropped, underway { r.alightReached = true; r.reachedAt = lastPredicted[alight] ?? ctx.now }
                        if isBus, !busNear, underway, alightAbsentStreak >= 2 { r.skipsAlight = true }
                        curtailStreak = 0
                        curtailStop = nil
                    } else if answerListsAlight {
                        // R310: cut short by `cut`, not by TfL (cleared above): it says nothing of a short-working.
                    } else if let lastCall = cut.last, let t = Self.date(lastCall.expectedAt),
                              t <= ctx.now.addingTimeInterval(Self.curtailHorizon) {
                        // The calls end before the alighting stop, well inside TfL's horizon: a short-working, once
                        // fresh answers IN A ROW end at the SAME stop (R223, Change 199: it counted any two, ending
                        // anywhere, never reset by a normal answer). R310: four when the run's front display names a
                        // stop at or beyond the rider's (`curtailAgreeAgainstSign`).
                        if curtailStop == lastCall.stopId { curtailStreak += 1 } else { curtailStreak = 1; curtailStop = lastCall.stopId }
                        let signedEnd = Self.towardsIndex(ctx.leg, sequence: seq, dir: dir)
                        let signAgainst = signedEnd.map { $0 == a || after($0, a) } ?? false
                        let needed = signAgainst ? Self.curtailAgreeAgainstSign : Self.curtailAgree
                        if curtailStreak >= needed { r.endsBefore = RunReading.Stop(id: lastCall.stopId, name: lastCall.stopName) }
                    } else {
                        // An answer ending before the stop beyond TfL's horizon says nothing of a short-working: the run
                        // of agreeing answers is broken.
                        curtailStreak = 0
                        curtailStop = nil
                    }
                } else if alightWasNext {
                    r.alightReached = true
                    r.reachedAt = lastPredicted[alight] ?? ctx.now
                }
            }
            // An empty answer says nothing about which stop is next: what was next stays next.
            alightWasNext = r.alightNext || (cut.isEmpty && alightWasNext && !r.alightReached)
            // R134 (Change 167): a reading that has reached the alighting stop is an arrival, never also a lost run (the leg is
            // finished: its final freshness used to keep "Lost track of this ... since" for good).
            if r.alightReached { r.lostSince = nil }
        } else if fresh {
            // Alighting stop unknown (legacy start): the run is over once it has no calls left at its terminus. R36: one
            // short or empty answer (seen 14 Oct with the bus still 4.7 km before the stop) ended the trip. Now only when
            // the last calls ended at the end of the line, that call's time has come (within a minute), and two fresh
            // answers in a row had nothing left. A run dropped mid-route by TfL, or before the rider's stop, is never
            // "over" at once. R49: the end of the line includes the run's own destination (a short-working's terminus),
            // and a run lost anywhere else is over once the last call it listed is `lostRunEnd` past (still two fresh
            // empty answers in a row; a clock moved back is never past it).
            let terminusDue = lastCallAtLineEnd && (lastCallTime.map { $0 <= ctx.now.addingTimeInterval(60) } ?? false)
            let longPast = lastCallTime.map { ctx.now >= $0.addingTimeInterval(Self.lostRunEnd) } ?? false
            r.endOfRun = cut.isEmpty && everHadCalls && emptyStreak >= 2 && (terminusDue || longPast)
        }

        // Progress: the sequence from the boarding stop to the alighting stop (or the end of the line), with the
        // calls' times; a stop no longer predicted is passed (RouteTrack rule 2).
        var track: RouteTrack?
        if let seq, let b = boardIndex {
            let dep = Departure(line: ctx.leg.line?.id ?? "", mode: mode.rawValue, platform: "", direction: "",
                                destination: ctx.leg.towards ?? "", expectedAt: (ctx.departure ?? ctx.leg.plannedDeparture).map(Self.iso) ?? "",
                                scheduledAt: "", secondsToArrive: 0, operatorName: nil, status: nil)
            let t = RouteTrack(sequence: seq, calls: motionCalls, lastPredicted: lastPredicted, departure: dep,
                               monitoredId: board, monitoredName: ctx.leg.board.name, isBus: isBus, now: ctx.now)
            track = t
            r.evidence = t.target
            let end: Int = {
                if let a = alightIndex { return a }
                if let term = ctx.run?.stopFollowingAt, let ti = order[term] { return ti }
                // R49: the run's own destination; calls listed beyond it (sent on further) are followed.
                if let t = towardsIdx {
                    if let lc = callIdx.last, after(lc, t) { return lc }
                    return t
                }
                return dir > 0 ? seq.stations.count - 1 : 0
            }()
            let range = dir > 0 ? Array(stride(from: b, through: max(b, end), by: 1)) : Array(stride(from: b, through: min(b, end), by: -1))
            let firstPredicted = range.first { ids.contains(seq.stations[$0].id) }
            var trackState: [String: RouteTrack.StopState] = [:]
            for (i, s) in t.stops.enumerated() { trackState[s.id] = t.state(i) }
            let skippedFrom: Int? = r.endsBefore.flatMap { order[$0.id] }
            r.stops = range.map { i in
                let s = seq.stations[i]
                let status: StopStatus
                if let from = skippedFrom, after(i, from) { status = .skipped }
                else if ids.contains(s.id) {
                    status = i == firstPredicted ? (trackState[s.id] == .here ? .current : .next) : .upcoming
                } else if let f = firstPredicted, after(f, i) { status = .passed }
                else if firstPredicted == nil, r.leftBoarding || r.alightReached || r.endOfRun { status = .passed }
                else { status = i == b && !r.leftBoarding ? .next : .upcoming }
                // R92: only a time in THIS answer's calls is live; one kept from an earlier poll (a stop TfL no longer lists, or
                // a list cut short) is carried: drawn as not live, never as a prediction TfL still holds. A stop the vehicle has
                // passed keeps its last time as it was (when it was there: R48), live, when it was in the previous fresh answer
                // or was already shown passed with a live time; one passed with neither is only carried.
                let wasPassedLive = previousStops[s.id].map { $0.status == .passed && $0.time?.basis == .live } ?? false
                let kept: TripTimeBasis = status == .passed && (previousIds.contains(s.id) || wasPassedLive) ? .live : .carried
                let time: TripTime? = riderTime[s.id].map { TripTime(expected: $0, basis: .live, precision: r.precision) }
                    ?? lastPredicted[s.id].map { TripTime(expected: $0, basis: kept, precision: r.precision) }
                return TripProgressStop(id: s.id, name: s.name, time: time,
                                        status: status, isBoarding: i == b, isAlighting: s.id == alight)
            }
        } else {
            // No sequence: the calls alone, in order.
            r.stops = cut.enumerated().map { i, c in
                TripProgressStop(id: c.stopId, name: c.stopName,
                                 time: riderTime[c.stopId].map { TripTime(expected: $0, basis: .live, precision: r.precision) },
                                 status: i == 0 ? .next : .upcoming, isBoarding: c.stopId == board, isAlighting: c.stopId == alight)
            }
        }
        // R36: an empty answer that isn't the end of the run keeps the last good progress (rebuilt from nothing it would
        // put the rider back at the boarding stop for a poll). Kept, not fresh: its times are carried, so they are drawn
        // as not live, never as live. R49: the same with an alighting stop (an empty answer used to mark every stop
        // passed), unless the alighting stop has just been reached; R46: with no sequence too (a relaunch).
        if cut.isEmpty, everHadCalls, !r.endOfRun, !r.alightReached, !last.stops.isEmpty {
            r.stops = last.stops.map(\.carried)
        }
        // R203 review (L) B1: a glitch answer says nothing about where the train is: the stops keep their last state
        // (carried), never rebuilt from it with every stop through the rider's ticked for a poll.
        if glitchBeyond, !r.alightReached, !last.stops.isEmpty {
            r.stops = last.stops.map(\.carried)
        }
        _ = track
        last = r
        return r
    }

    static func iso(_ d: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: d)
    }
}

// MARK: Rail by RID

struct RailRunTracker: RunTracker {
    private var rider = SteadyTimes(precision: .minutes, policy: .rider)
    private var last = RunReading()
    /// When the last full (not partial) fresh answer was read: what a partial answer's carried stops are as of.
    private var fullAt: Date?
    /// R162 review 2: a leg with no alighting stop and no full answer ends this long after its last stop's time. Longer
    /// than TfL's `lostRunEnd` (which needs two fresh empty answers): a train held outside a station is still running.
    static let partialRunEnd: TimeInterval = 25 * 60
    /// Stops kept in place from the last answer because this one skipped them (the mid-list gap rule): kept for one
    /// answer only, since the broker drops pass locations (a call Darwin turns into a pass is missing for good).
    private var keptGaps: Set<String> = []
    /// Defect V (V6): the stops of the last fresh answer the train has not yet called at, as the map's calls (Darwin gives CRS ids and
    /// times, no places: the map places them on the shipped rail network), each stop's time, and when they were fetched.
    private(set) var mapCalls: [VehicleCall] = []
    private(set) var mapCalled: VehicleCall?
    private(set) var lastPredicted: [String: Date] = [:]
    private(set) var lastCallsAt: Date?

    /// The calls a train has still to make, as the map reads them, and the stop it last called at. Only live: a stop with a
    /// station code and a live estimate (never the timetable: Defect V shows no guess), not cancelled. The last call with an
    /// actual time is where the train was last seen: kept as `called` once it has left (the run line starts there, so the train
    /// is drawn on its way to the next stop, not at it). A train that has arrived at a stop and not left it is still there:
    /// that stop stays to be called at, due when it leaves.
    static func railMapCalls(_ calls: [RailCall]) -> (calls: [VehicleCall], predicted: [String: Date], called: VehicleCall?) {
        var out: [VehicleCall] = [], predicted: [String: Date] = [:], called: VehicleCall?
        var seen: Set<String> = []
        let lastActual = calls.lastIndex { $0.actualTime != nil }
        for (i, c) in calls.enumerated() where c.cancelled != true {
            guard let crs = Placeholder.clean(c.crs), !seen.contains(crs) else { continue }
            if let lastActual, i <= lastActual {
                let standing = i == lastActual && date(c.actualDeparture) == nil
                if !standing {
                    if let t = date(c.actualDeparture) ?? c.actualTime { called = VehicleCall(stopId: crs, stopName: c.name, expectedAt: VehicleRunTracker.iso(t)); seen.insert(crs) }
                    continue
                }
                guard let t = date(c.expectedDeparture) ?? c.actualTime else { continue }
                out.append(VehicleCall(stopId: crs, stopName: c.name, expectedAt: VehicleRunTracker.iso(t)))
                predicted[crs] = t; seen.insert(crs)
                continue
            }
            guard let t = date(c.expectedArrival ?? c.expectedDeparture) else { continue }
            out.append(VehicleCall(stopId: crs, stopName: c.name, expectedAt: VehicleRunTracker.iso(t)))
            predicted[crs] = t; seen.insert(crs)
        }
        if let called, let t = date(called.expectedAt), predicted[called.stopId] == nil { predicted[called.stopId] = t }
        return (out, predicted, called)
    }

    /// R46: a resumed trip keeps what the rider last saw until an answer replaces it. R162 review 2 (3): as of `asOf`, the
    /// snapshot's last answer, so a partial answer after a relaunch is never dated newer than what it carries.
    mutating func seed(_ stops: [TripProgressStop], asOf: Date?) {
        last.stops = stops.map(\.carried)
        if stops.contains(where: { $0.isBoarding && $0.status == .passed }) { last.leftBoarding = true }
        fullAt = asOf.flatMap { $0.isFiniteInstant ? $0 : nil }
    }

    static func matches(_ call: RailCall, _ stop: StopRef) -> Bool {
        if let crs = Placeholder.clean(call.crs), crs.caseInsensitiveCompare(stop.id) == .orderedSame { return true }
        return TripPlan.placeKey(call.name) == TripPlan.placeKey(stop.name)
    }

    static func date(_ s: String?) -> Date? { s.flatMap(DepartureFormatting.date(fromISO8601:)).flatMap { $0.isFiniteInstant ? $0 : nil } }

    /// The chronological time one call reads at (what the run is ordered by): actual, else expected, else timetable.
    static func orderTime(_ c: RailCall) -> Date? {
        c.actualTime ?? date(c.expectedArrival ?? c.expectedDeparture) ?? date(c.scheduledArrival ?? c.scheduledDeparture)
    }

    /// J2 (JB's phone 27 Oct, Charlton → London Bridge loop train, after "Tracking was interrupted while the app was
    /// closed"): the broker finds a train by asking the boards of the stops it has passed and the stops ahead. On a
    /// resume it was handed back the boarding stop as a stale "passed" entry AHEAD of the service listed from its origin
    /// (Charlton 09:48, then London Cannon Street 08:36, London Bridge 08:39 …), and a circular service lists London
    /// Cannon Street and London Bridge at BOTH ends: read as one list, the slice from the boarding stop spliced the
    /// earlier half of the run in and the list repeated endlessly, surviving relaunch. The rider's run is ONE pass whose
    /// times never go backwards: split the answer at every backward time step, and keep the longest such pass. When the
    /// boarding stop is not in it, the answer could not be re-identified: nil, so the last good answer is kept, with its
    /// age (the leg's freshness already says tracking was interrupted). One ordered pass (the common case) is returned
    /// unchanged.
    /// A run's own calls climb in time; a step this far back is a new pass (a stale boarding entry ahead of the origin,
    /// or the service listed again), never one train's jitter between two adjacent stops.
    static let passBreak: TimeInterval = 30 * 60

    static func onePass(_ calls: [RailCall], boarding: StopRef) -> [RailCall]? {
        guard calls.count > 1 else { return calls }
        var segments: [[RailCall]] = []
        var current: [RailCall] = []
        var lastTime: Date?
        for c in calls {
            if let t = orderTime(c), let lt = lastTime, t < lt.addingTimeInterval(-passBreak), !current.isEmpty {
                segments.append(current); current = []
            }
            current.append(c)
            if let t = orderTime(c) { lastTime = t }
        }
        if !current.isEmpty { segments.append(current) }
        guard segments.count > 1 else { return calls }
        guard let run = segments.max(by: { $0.count < $1.count }), run.contains(where: { matches($0, boarding) }) else { return nil }
        return run
    }

    mutating func read(_ evidence: RunEvidence, _ ctx: RunContext) -> RunReading {
        guard case .rail(let result) = evidence, let raw = result.value else {
            // No answer (a 502 once even the passed boards drop the train): the bound still runs out (review B1; review 2
            // (1): also straight after a full answer).
            last = Self.bounded(last, ctx, noFreshAnswer: true)
            return last
        }
        guard let calls = Self.onePass(raw, boarding: ctx.leg.board) else {
            // J2: the run could not be re-identified in this answer (the boarding stop is not in a single ordered pass:
            // a stale boarding entry ahead of the service, or the service listed twice). Keep the last good answer,
            // drawn as carried and dated as of the last full answer (the leg's freshness then says tracking was
            // interrupted), rather than splice a second run in.
            var kept = last.kept
            kept.partialSince = last.partialSince ?? fullAt ?? ctx.now
            last = Self.bounded(kept, ctx, noFreshAnswer: true)
            return last
        }
        let fresh: Bool = if case .fresh = result { true } else { false }
        if fresh {
            let m = Self.railMapCalls(calls)
            // A fresh answer with nothing left to call at (cancelled, or all called) clears them: the train is not approaching.
            mapCalls = m.calls; mapCalled = m.called; lastPredicted = m.predicted; lastCallsAt = m.calls.isEmpty ? nil : ctx.now
        }
        var r = RunReading()
        r.precision = .wholeMinutes
        r.leftBoarding = last.leftBoarding
        r.leftAt = last.leftAt
        r.alightReached = last.alightReached
        r.reachedAt = last.reachedAt
        guard let b = calls.firstIndex(where: { Self.matches($0, ctx.leg.board) }) else {
            // The train's calls don't name the boarding stop: nothing can be claimed from them.
            last = r
            return r
        }
        let a = ctx.leg.alight.flatMap { stop in calls.indices.first { $0 > b && Self.matches(calls[$0], stop) } }
        let bc = calls[b]
        r.cancelled = bc.cancelled == true
        r.boardingPlatform = Placeholder.platform(bc.platform)
        let actualDep = Self.date(bc.actualDeparture)
        let expectedDep = Self.date(bc.expectedDeparture)
        let scheduledDep = Self.date(bc.scheduledDeparture)
        var readings: [String: Date] = [:]
        if let e = expectedDep ?? scheduledDep { readings["board"] = e }
        if let a, let e = Self.date(calls[a].expectedArrival) ?? Self.date(calls[a].scheduledArrival) { readings["alight"] = e }
        let steady = rider.update(readings)
        r.boardingTime = actualDep == nil ? steady["board"] : nil
        let laterActual = calls.indices.contains { $0 > b && calls[$0].actualTime != nil }
        if actualDep != nil || (fresh && laterActual), !r.leftBoarding {
            r.leftBoarding = true
            r.leftAt = actualDep ?? expectedDep ?? scheduledDep ?? ctx.now
        }
        // J2: a circular service calls at some stations twice. Never follow the rider's run past a station it has already
        // called at since the boarding stop (the list would splice the second pass in and repeat): cut before it.
        let wrap = (b + 1 ..< calls.count).first { i in
            guard let crs = Placeholder.clean(calls[i].crs) else { return false }
            return calls[b ..< i].contains { Placeholder.clean($0.crs) == crs }
        }
        let runEnd = wrap.map { $0 - 1 } ?? (calls.count - 1)
        let end = a.map { min($0, runEnd) } ?? runEnd
        if let a {
            let ac = calls[a]
            if let actual = Self.date(ac.actualArrival) ?? Self.date(ac.actualDeparture) {
                r.alightReached = true
                r.reachedAt = r.reachedAt ?? actual
            }
            r.alightTime = Self.date(ac.actualArrival) ?? Self.date(ac.expectedArrival).flatMap { _ in steady["alight"] }
            r.alightDelayedNoEstimate = ac.actualArrival == nil && ac.expectedArrival == nil
                && (Self.date(ac.scheduledArrival).map { $0 < ctx.now } ?? false)
            if r.alightTime == nil, !r.alightDelayedNoEstimate { r.alightTime = Self.date(ac.scheduledArrival) }
            if ac.cancelled == true, !r.cancelled {
                let laterRuns = calls.indices.contains { $0 > a && calls[$0].cancelled != true }
                if laterRuns { r.skipsAlight = true }
                else if let lastRunning = calls.indices.last(where: { $0 > b && $0 < a && calls[$0].cancelled != true }) {
                    r.endsBefore = RunReading.Stop(id: Placeholder.clean(calls[lastRunning].crs) ?? calls[lastRunning].name, name: calls[lastRunning].name)
                }
            }
            let between = calls.indices.filter { $0 > b && $0 < a }
            r.alightNext = r.leftBoarding && !r.alightReached && between.allSatisfy { calls[$0].actualTime != nil || calls[$0].cancelled == true }
        }
        // R162 (Change 181): the broker finds a train on departure boards; when only the boards of the stops it has left
        // list it, the answer is those calls alone. An answer that stops short of what the last one showed (and of the
        // alighting stop) is partial: it never ends the run, and never drops the stops ahead or the arrival.
        let lastIndex = calls.indices.last.flatMap { i in last.stops.firstIndex { Self.matches(calls[i], StopRef(id: $0.id, name: $0.name)) } }
        let partial = a == nil && lastIndex.map { $0 < last.stops.count - 1 } == true
        if fresh, ctx.leg.alight == nil, !partial {
            r.endOfRun = calls.last?.actualTime != nil
        }
        let firstAhead = (b...end).first { calls[$0].actualTime == nil && calls[$0].cancelled != true && !(($0 == b) && r.leftBoarding) }
        r.stops = (b...end).map { i in
            let c = calls[i]
            let status: StopStatus
            if c.cancelled == true { status = .skipped }
            else if c.actualTime != nil || (i == b && r.leftBoarding) { status = .passed }
            else { status = i == firstAhead ? .next : .upcoming }
            let time = c.actualTime ?? Self.date(c.expectedArrival ?? c.expectedDeparture) ?? Self.date(c.scheduledArrival ?? c.scheduledDeparture)
            let basis: TripTimeBasis = c.actualTime != nil || c.expectedArrival != nil || c.expectedDeparture != nil ? .live : .timetable
            return TripProgressStop(id: Placeholder.clean(c.crs) ?? c.name, name: c.name,
                                    time: time.map { TripTime(scheduled: Self.date(c.scheduledArrival ?? c.scheduledDeparture), expected: $0, basis: basis) },
                                    status: status, isBoarding: i == b, isAlighting: i == a,
                                    point: c.platform, pointKind: .platform)
        }
        // R162, live 16 Oct 00:00-00:06: at each station change one answer lacked the stop just left, from the middle of
        // the list (gone from the boards ahead, not yet asked as passed). A stop the last answer had between two stops this
        // one names is kept in place, carried: passed only when a later stop in this answer has been called at; otherwise
        // its last status, and if that was "next" it stays the one "next" (no new claim, no early "get off next stop").
        // A stop this answer marks cancelled is named in it, so it is never kept from before. Delta review: kept for one
        // answer only (a stop Darwin turned into a pass is dropped by the broker for good, and kept for ever it would
        // hold back "get off next stop"). The one-poll "next" on the stop just left is deliberate: no new claim.
        var keptNow: Set<String> = []
        defer { keptGaps = keptNow }
        if !last.stops.isEmpty, r.stops.count > 1 {
            var merged: [TripProgressStop] = []
            var named = Set(r.stops.map(\.id))
            var keptAhead = false
            for (n, s) in r.stops.enumerated() {
                if n > 0, let i = last.stops.firstIndex(where: { $0.id == r.stops[n - 1].id }),
                   let j = last.stops.firstIndex(where: { $0.id == s.id }), j > i + 1 {
                    let laterCalled = r.stops[n...].contains { $0.status == .passed }
                    for k in (i + 1)..<j where !named.contains(last.stops[k].id) && !keptGaps.contains(last.stops[k].id) {
                        var c = last.stops[k].carried
                        c.isBoarding = false
                        c.isAlighting = false
                        if laterCalled { c.status = .passed } else if c.status != .passed && c.status != .skipped { keptAhead = true }
                        merged.append(c)
                        named.insert(c.id)
                        keptNow.insert(c.id)
                    }
                }
                merged.append(s)
            }
            if merged.count != r.stops.count {
                var seenNext = false
                for k in merged.indices where merged[k].status == .next {
                    if seenNext { merged[k].status = .upcoming } else { seenNext = true }
                }
                r.stops = merged
                if keptAhead { r.alightNext = false }
            }
        }
        if partial, let k = lastIndex {
            // The stops this answer never named keep the last answer's times, drawn as carried, and claim no position
            // (review 4: never "next"); so does the arrival (review 3: carried even with no time, its "Delayed" kept).
            r.stops += last.stops[(k + 1)...].map { s in
                var c = s.carried
                if c.status == .next { c.status = .upcoming }
                return c
            }
            r.partialSince = last.partialSince ?? fullAt ?? ctx.now
            if ctx.leg.alight != nil {
                r.alightTime = last.alightTime
                r.alightDelayedNoEstimate = last.alightDelayedNoEstimate
                r.alightNext = last.alightNext
                r.basis = .carried
            }
        } else if fresh {
            fullAt = ctx.now
        }
        r = Self.bounded(r, ctx, noFreshAnswer: !fresh)
        last = r
        return r
    }

    /// Review B1: a leg with no alighting stop whose answers stay partial, or stop being fresh (a 502, a stale cached
    /// answer: review 2 (1)), ends unconfirmed once its last stop's time (or, with no time, the last full answer) is
    /// `partialRunEnd` past. A clock moved back is never past it.
    static func bounded(_ r: RunReading, _ ctx: RunContext, noFreshAnswer: Bool) -> RunReading {
        guard r.partialSince != nil || noFreshAnswer, ctx.leg.alight == nil, !r.endOfRun, ctx.now.isFiniteInstant,
              let lastTime = r.stops.compactMap({ $0.time?.best }).filter(\.isFiniteInstant).max() ?? r.partialSince else { return r }
        var out = r
        if ctx.now >= lastTime.addingTimeInterval(partialRunEnd) { out.unconfirmedEnd = true }
        return out
    }
}

// MARK: DLR (held)

/// A DLR train has no vehicle id, so its own calls can't be asked for (`.held` run key). R45 (Change 125): on board it
/// is followed station by station from each station's arrivals, the way the Mac recorder followed it on 14 Oct: the
/// session asks for the arrivals at the next station the train calls at and the one after (`watch`), and the train is
/// the row there going the leg's way that fits it:
/// - a station already seen: the row nearest its last time (a later jump is allowed less and less as it gets close: a
///   row two minutes later as it is due is the next train);
/// - a new station after a live one: the FIRST arrival at least `minStretch` after the train left the station before
///   (a DLR train never overtakes the one in front between two stations), within `maxStretch`;
/// - otherwise the row nearest the estimate within `window`.
/// - on board, a row to another destination is never the train, even with the same sign word (a shared section: review,
///   Change 125);
/// - a row that jumped later before the train was due (held at a signal) is still the train when the jump is under half
///   the gap to the train behind it; after it was due, only when the new time is still ahead, at most `slipped` later
///   and not nearer a train listed behind it in the last two fresh answers (R63, Change 138: West Ham said 23:33:03,
///   then 23:34:04 while the train was still at the platform);
/// - a row a train listed behind ours claims (close to that train's time and nearer it than to ours) is never ours (R64),
///   unless the whole queue moved with ours (held together: the train behind is listed a headway after that row, and the
///   rows fit no other reading; review of #350); a station passed only because its rows were all claimed is an estimate;
/// A station is passed when its row has gone from two fresh answers in a row once its time has come (TfL drops a train
/// as it arrives, and lists it again for a poll or two: one answer never moves the train on), when its row is still
/// listed `lagging` past its own time, or on time alone `passByTime` after its estimate (the end of the ride:
/// `endByTime`) when nothing live says otherwise: with no answers at all (offline the whole way) the ride still moves
/// on and ends on time, which is intended. A train still listed in a fresh answer is never passed on time alone (PR
/// checklist 4): a row for it there is taken, however far from the estimate. Every time says where it came from: live
/// at that station, or estimated from the last live one at `perStop` a stop (the plan's ride time when there is one).
/// A station passed on time alone is an estimate, even where a live time was seen before (R63: never a live fact no
/// answer saw). An estimate is fixed where it was worked out from, never the clock (R61, Change 138: the terminus,
/// which TfL never lists, said "next 23:47" at 23:47 and "23:50" at 23:50).
struct HeldRunTracker: RunTracker {
    /// When the plan gives no ride time: a typical DLR stretch (data spike: 60-181 s).
    static let perStop: TimeInterval = 120
    static let minStretch: TimeInterval = 30
    static let maxStretch: TimeInterval = 6 * 60
    static let window: TimeInterval = 150
    /// A row still listed this long after its own time: the train is at or past the station (TfL lagging).
    static let lagging: TimeInterval = 90
    /// Past its time, a row still ahead and at most this much later is the same train running late (R63); more is the
    /// next train ("a row two minutes later as it is due is the next train").
    static let slipped: TimeInterval = 90
    /// With no live sign of the train at a station, it is passed this long after its estimate...
    static let passByTime: TimeInterval = 180
    /// ...and the ride's last station (the alighting stop, the end of the line) only after this (never early).
    static let endByTime: TimeInterval = 5 * 60
    /// Fresh answers in a row without the train's row, its time come, before the station is passed.
    static let goneAnswers = 2
    /// Stations asked about on each poll (the next one and the one after).
    static let watched = 2

    struct Passed: Sendable, Equatable {
        let at: Date
        let live: Bool
    }

    private var passed: [String: Passed] = [:]
    private var liveAt: [String: Date] = [:]
    /// The first live time seen at each station: a time there may move at most `maxStretch` past it (re-review, Change
    /// 125: a stuck "in a minute" prediction re-made every poll, or trains close together, never holds the train for ever).
    private var firstSeen: [String: Date] = [:]
    /// Stations whose time slid past that cap: passed there is never claimed as live.
    private var slid: Set<String> = []
    private var absent: [String: Int] = [:]
    /// What one fresh answer listed at a station: every candidate time, and ours when it was matched in that answer.
    struct Listing: Sendable, Equatable {
        let own: Date?
        let times: [Date]
        /// The trains listed behind ours, in order (a DLR train never overtakes): at least `minStretch` later than ours
        /// (review of #350: a row listed twice a few seconds apart is ours, never a train behind it).
        var behind: [Date] {
            guard let o = own else { return [] }
            return times.filter { $0 > o.addingTimeInterval(HeldRunTracker.minStretch) }.sorted()
        }
    }
    /// Each station's last two fresh answers, newest last (R63: a train behind already listed is never taken for ours
    /// running late).
    private var recent: [String: [Listing]] = [:]
    /// R64: each station's last two fresh answers ours was matched in, newest last. Answers alternate between two TfL
    /// caches about 30 s apart: a row nearer the time ours had in the other cache is ours, never the train a minute behind
    /// that happens to sit nearer the newest one. A row at most `minStretch` from a train listed behind ours there, and
    /// nearer it than to every time of ours, is that train, never ours (P13 Canning Town: ours gone, the answer listed only
    /// 487 s, 1 s from the train behind's 486 s and 29 s from ours: it was taken and the station passed at the wrong
    /// train), unless the queue moved with it (`movedWithQueue`).
    private var matchedListings: [String: [Listing]] = [:]
    /// Review of #350 (B1): stations whose last fresh answer gave no row for ours because every candidate row was claimed
    /// by a train behind: passed on absence there is an inference from those claims, never a live fact.
    private var claimedAway: Set<String> = []
    private var steady = SteadyTimes(precision: .minutes, policy: .rider)
    /// The ride's stops as last worked out from the line (or a resumed snapshot): kept while the line can't be had
    /// (R46: offline after a relaunch).
    private var line: [RunReading.Stop] = []

    /// The ride's stops: the line's (`route`), else the last known, else the boarding stop and the alighting stop.
    func stops(_ ctx: RunContext) -> [RunReading.Stop] {
        if let r = Self.route(ctx) { return r }
        if !line.isEmpty { return line }
        var bare = [RunReading.Stop(id: ctx.leg.board.id, name: ctx.leg.board.name)]
        if let a = ctx.leg.alight, a.id != ctx.leg.board.id { bare.append(RunReading.Stop(id: a.id, name: a.name)) }
        return bare
    }

    /// The boarding stop to the alighting stop; with none (a legacy start), to the run's destination (`towards`), else
    /// the end of the line in the leg's direction (from the sign word). nil with no line to follow.
    static func route(_ ctx: RunContext) -> [RunReading.Stop]? {
        let leg = ctx.leg
        guard let seq = ctx.sequence, let b = seq.stations.firstIndex(where: { $0.id == leg.board.id }) else { return nil }
        var order: [String: Int] = [:]
        for (i, s) in seq.stations.enumerated() where order[s.id] == nil { order[s.id] = i }
        let end: Int
        if let alight = leg.alight {
            guard let a = order[alight.id], a != b else { return nil }
            end = a
        } else if let dir = VehicleRunTracker.legDirection(leg, sequence: seq, order: order, sign: ctx.sign ?? leg.direction?.sign)
                    ?? VehicleRunTracker.preBoardBusWay(leg, order: order, riding: ctx.riding) {
            end = VehicleRunTracker.towardsIndex(leg, sequence: seq, dir: dir) ?? (dir > 0 ? seq.stations.count - 1 : 0)
        } else {
            return nil
        }
        let range = end >= b ? Array(b...end) : Array(stride(from: b, through: end, by: -1))
        return range.map { RunReading.Stop(id: seq.stations[$0].id, name: seq.stations[$0].name) }
    }

    /// The stations whose arrivals the next poll should ask for: the next station the train calls at and the one after.
    func watch(_ ctx: RunContext) -> [String] {
        let s = stops(ctx)
        guard let k = s.firstIndex(where: { passed[$0.id] == nil }) else { return [] }
        return Array(s[k...].prefix(Self.watched).map(\.id))
    }

    /// A resumed trip: the stops the rider last saw as passed stay passed (the train is never put back).
    mutating func seed(_ stops: [TripProgressStop]) {
        for s in stops where s.status == .passed {
            guard let t = s.time?.best, t.isFiniteInstant else { continue }
            // From a snapshot: history, not a live anchor (a "first arrival after" match never chains from it).
            passed[s.id] = Passed(at: t, live: false)
        }
        line = stops.map { RunReading.Stop(id: $0.id, name: $0.name) }
    }

    /// R63/R64 (review of #350): `x` is ours, moved with the queue behind it. In `l` (an answer ours was matched in) the
    /// first train behind ours was one headway after it, and `times` lists a row about that headway after `x`; when `l` also
    /// listed a train behind that one, `times` must not list a row about its headway after `x` as well (then `x` may as
    /// well be the train behind, moved, with the one after it: unsure, so `x` stays the train behind). A held DLR queue
    /// slips together (a junction's path, a signal); a train never overtakes the one in front.
    static func movedWithQueue(_ x: Date, from l: Listing, times: [Date]) -> Bool {
        guard let o = l.own else { return false }
        let behind = l.behind
        guard let b1 = behind.first else { return false }
        func rowAfter(_ gap: TimeInterval) -> Bool {
            times.contains { $0 > x && abs($0.timeIntervalSince(x) - gap) <= minStretch }
        }
        guard rowAfter(b1.timeIntervalSince(o)) else { return false }
        if let b2 = behind.first(where: { $0 > b1.addingTimeInterval(minStretch) }) { return !rowAfter(b2.timeIntervalSince(b1)) }
        return true
    }

    /// The train's row at a station among `rows` (see the type's comment), and whether a row was there for it that a train
    /// behind claimed (`claimedAway`, with no row taken).
    func match(_ rows: [Departure], id: String, isBoarding: Bool, anchor: (time: Date, live: Bool)?, estimate: Date, ctx: RunContext,
               per: TimeInterval) -> (time: Date?, claimedAway: Bool) {
        let times = Self.times(rows, ctx: ctx)
        guard !times.isEmpty else { return (nil, false) }
        func nearest(_ to: Date, _ pool: [Date]) -> Date? {
            pool.min { abs($0.timeIntervalSince(to)) < abs($1.timeIntervalSince(to)) }
        }
        if let t = liveAt[id] {
            let ahead = t.timeIntervalSince(ctx.now)
            let later = ahead.isFinite ? min(Self.window, max(45, ahead / 2 + 45)) : 45
            // R64: with two rows in reach (two trains a minute apart where branches merge), the one nearest any time ours
            // had in its last two answers (both caches), not only the newest: the nearest to the newest alone was the train
            // behind (P13 Canning Town: ours 427 / 458 by cache, then rows 427 and 486 against 458: 486 was taken).
            let matched = matchedListings[id, default: []]
            let own = [t] + matched.compactMap(\.own)
            let pool = times.filter { $0 >= t.addingTimeInterval(-Self.window) && $0 <= t.addingTimeInterval(later) }
            func gap(_ x: Date) -> TimeInterval { own.map { abs(x.timeIntervalSince($0)) }.min() ?? .infinity }
            // Each train listed behind ours claims the row nearest it, when that row is close to it and nearer it than to us.
            // Review of #350 (B1): not the first train behind when the whole queue moved with ours (held together, our new
            // row lands on its old time and it is listed a headway after): that row is ours.
            var claimed: Set<Date> = []
            for l in matched {
                for (n, b) in l.behind.enumerated() {
                    guard let x = nearest(b, times) else { continue }
                    let d = abs(x.timeIntervalSince(b))
                    guard d <= Self.minStretch, d < gap(x) else { continue }
                    if n == 0, Self.movedWithQueue(x, from: l, times: times) { continue }
                    claimed.insert(x)
                }
            }
            if let near = pool.filter({ !claimed.contains($0) }).min(by: { gap($0) < gap($1) }) {
                return (near, false)
            }
            let poolClaimed = pool.contains { claimed.contains($0) }
            // Held at a signal before it was due: the first row later than the window is still the train when its jump
            // is under half the gap to the train behind it. After its time, a later row is the next train, unless it is
            // itself still ahead and at most `slipped` later (R63: the same train, its prediction slipped while it was
            // still listed; taking it for the next train passed the station at the stale time, as live).
            let after = times.filter { $0 > t.addingTimeInterval(later) }.sorted()
            guard let c1 = after.first, c1.timeIntervalSince(t) <= Self.maxStretch else { return (nil, poolClaimed) }
            // A claimed row that could have been ours (at most `slipped` later) makes a pass on absence an inference.
            guard !claimed.contains(c1) else { return (nil, poolClaimed || c1.timeIntervalSince(t) <= Self.slipped) }
            // Review of #350 (a): ours moved with the queue behind it (R63's slip at a held junction, the train behind
            // listed a headway after it): ours, whatever the gap to the train behind.
            let moved = matched.contains { Self.movedWithQueue(c1, from: $0, times: times) }
            // A row nearer a train listed behind ours (in either of the last two fresh answers: the train behind moves
            // 30-60 s between polls, and answers alternate between two TfL caches) than to ours is that train, never ours,
            // unless that train moved with ours.
            if ctx.now >= t {
                let ours = c1.timeIntervalSince(t)
                let nearerBehind = recent[id, default: []].contains { l in
                    l.times.contains { b in
                        b > t.addingTimeInterval(Self.minStretch) && abs(b.timeIntervalSince(c1)) < ours
                            && !(l.behind.first == b && Self.movedWithQueue(c1, from: l, times: times))
                    }
                }
                guard c1 > ctx.now, ours <= Self.slipped, !nearerBehind else { return (nil, poolClaimed) }
            }
            if moved { return (c1, false) }
            if after.count >= 2 {
                return (c1.timeIntervalSince(t) < after[1].timeIntervalSince(c1) / 2 ? c1 : nil, poolClaimed)
            }
            return (c1.timeIntervalSince(t) <= Self.window ? c1 : nil, poolClaimed)
        }
        if !isBoarding, let a = anchor, a.live {
            return (times.filter { $0 >= a.time.addingTimeInterval(Self.minStretch) && $0 <= a.time.addingTimeInterval(Self.maxStretch) }.min(), false)
        }
        let target = isBoarding ? estimate : (anchor.map { $0.time.addingTimeInterval(per) } ?? estimate)
        return (nearest(target, times.filter { abs($0.timeIntervalSince(target)) <= Self.window }), false)
    }

    /// The candidate rows' times: on the leg's line, going its way; on board, to the train's own destination when both
    /// are known (another branch's train with the same sign word is not it).
    static func times(_ rows: [Departure], ctx: RunContext) -> [Date] {
        let towards = TripPlan.containmentKey(ctx.leg.towards ?? "")
        return RunMatcher.candidates(rows, leg: ctx.leg, run: ctx.run).filter { r in
            guard ctx.riding, !towards.isEmpty else { return true }
            let dest = TripPlan.containmentKey(Placeholder.destination(r.destination) ?? "")
            return dest.isEmpty || RunMatcher.words(dest, contain: towards) || RunMatcher.words(towards, contain: dest)
        }.compactMap(RunMatcher.time).filter(\.isFiniteInstant)
    }

    mutating func read(_ evidence: RunEvidence, _ ctx: RunContext) -> RunReading {
        var r = RunReading()
        r.basis = .estimated
        r.precision = .wholeMinutes
        let leg = ctx.leg
        let now = ctx.now
        guard let dep = ctx.departure ?? leg.plannedDeparture, dep.isFiniteInstant, now.isFiniteInstant else { return r }
        let answers: [String: FetchResult<[Departure]>]
        if case .arrivals(let a) = evidence { answers = a } else { answers = [:] }
        let stops = self.stops(ctx)
        guard !stops.isEmpty else { return r }
        if Self.route(ctx) != nil { line = stops }
        var per = Self.perStop
        if let pd = leg.plannedDeparture, let pa = leg.plannedArrival, pa > pd, stops.count > 1 {
            let p = pa.timeIntervalSince(pd) / Double(stops.count - 1)
            if p.isFinite, p > 0 { per = p }
        }
        if passed[leg.board.id] == nil, let l = ctx.leftAt, l.isFiniteInstant { passed[leg.board.id] = Passed(at: l, live: ctx.leftAtLive) }

        func known(_ i: Int) -> (time: Date, live: Bool)? {
            if let p = passed[stops[i].id] { return (p.at, p.live) }
            if let t = liveAt[stops[i].id] { return (t, true) }
            return nil
        }
        func estimate(_ k: Int) -> Date {
            var j = k - 1
            while j >= 0 {
                if let t = known(j) { return t.time.addingTimeInterval(per * Double(k - j)) }
                j -= 1
            }
            return dep.addingTimeInterval(per * Double(k))
        }

        var matchedLive = false
        // Ours as matched in this poll's fresh answers, by station (for `recent`).
        var ownHere: [String: Date] = [:]
        var k = stops.firstIndex { passed[$0.id] == nil } ?? stops.count
        while k < stops.count {
            let id = stops[k].id
            let isLast = k == stops.count - 1 && stops.count > 1
            let anchor: (time: Date, live: Bool)? = k > 0 ? (known(k - 1) ?? (estimate(k - 1), false)) : nil
            let answer = answers[id]
            var matched: Date?
            if let answer, let rows = answer.value {
                let m = match(rows, id: id, isBoarding: k == 0, anchor: anchor, estimate: estimate(k), ctx: ctx, per: per)
                if let t = m.time {
                    if let first = firstSeen[id], t > first.addingTimeInterval(Self.maxStretch) { slid.insert(id) } else { matched = t }
                }
                if answer.isFresh {
                    if m.time == nil, m.claimedAway { claimedAway.insert(id) } else if m.time != nil { claimedAway.remove(id) }
                }
            }
            if let answer, let t = matched {
                if answer.isFresh { ownHere[id] = t }
                if answer.isFresh, t <= now.addingTimeInterval(-Self.lagging) {
                    passed[id] = Passed(at: t, live: true)
                    k += 1
                    continue
                }
                liveAt[id] = t
                if answer.isFresh {
                    let l = Listing(own: t, times: Self.times(answer.value ?? [], ctx: ctx))
                    matchedListings[id] = Array((matchedListings[id, default: []] + [l]).suffix(2))
                }
                if firstSeen[id] == nil { firstSeen[id] = t }
                absent[id] = 0
                if answer.isFresh { matchedLive = true }
                break
            }
            // A train still listed here in a fresh answer has not left (PR checklist 4): never seen here yet and too far
            // from the estimate to match, its row is still taken rather than passing the station on time alone.
            // Never at the boarding stop (re-review, Change 125): the train there is the one the rider is on, matched
            // near its departure; a later row is the next train, never the rider's departure.
            if k > 0, liveAt[id] == nil, let answer, answer.isFresh, let rows = answer.value,
               let t = Self.times(rows, ctx: ctx).filter({ $0 > now.addingTimeInterval(-Self.lagging)
                   && $0 >= (anchor?.time ?? .distantPast) && $0 <= estimate(k).addingTimeInterval(Self.maxStretch) }).min() {
                liveAt[id] = t
                firstSeen[id] = t
                absent[id] = 0
                matchedLive = true
                break
            }
            let expected = liveAt[id] ?? estimate(k)
            if let answer, answer.isFresh, liveAt[id] != nil, now >= expected.addingTimeInterval(-30) {
                absent[id, default: 0] += 1
                if absent[id, default: 0] >= Self.goneAnswers {
                    // Review of #350 (B1): when the rows were all claimed by trains behind, that ours went is an inference.
                    passed[id] = Passed(at: min(expected, now), live: !slid.contains(id) && !claimedAway.contains(id))
                    k += 1
                    continue
                }
                break
            }
            if now >= expected.addingTimeInterval(isLast ? Self.endByTime : Self.passByTime) {
                // R63: on time alone no answer saw the train go: an estimate, even after a live time was seen here.
                passed[id] = Passed(at: min(expected, now), live: false)
                k += 1
                continue
            }
            break
        }

        for (id, answer) in answers where answer.isFresh {
            if let rows = answer.value {
                let l = Listing(own: ownHere[id], times: Self.times(rows, ctx: ctx))
                recent[id] = Array((recent[id, default: []] + [l]).suffix(2))
            }
        }

        let next = stops.firstIndex { passed[$0.id] == nil }
        var shownLive: [String: Date] = [:]
        for s in stops where passed[s.id] == nil { if let t = liveAt[s.id] { shownLive[s.id] = t } }
        let steadyTimes = steady.update(shownLive)
        // R61: a time to come is never earlier than the one before it, but never the clock either: an estimate whose time
        // has come stays where it was worked out from (labelled Estimated), it does not roll forward with `now`.
        var floor = Date.distantPast
        r.stops = stops.indices.map { i in
            let s = stops[i]
            let status: StopStatus = i == next ? .next : ((next.map { i < $0 } ?? true) ? .passed : .upcoming)
            let time: TripTime
            if let p = passed[s.id] {
                time = TripTime(expected: p.at, basis: p.live ? .live : .estimated)
            } else if let t = steadyTimes[s.id] ?? liveAt[s.id] {
                time = TripTime(expected: t, basis: .live)
                floor = max(floor, t)
            } else {
                let e = max(estimate(i), floor)
                floor = e
                time = TripTime(expected: e, basis: .estimated)
            }
            return TripProgressStop(id: s.id, name: s.name, time: time, status: status, isBoarding: i == 0,
                                    isAlighting: leg.alight != nil && stops.count > 1 && i == stops.count - 1)
        }
        if let p = passed[leg.board.id] {
            r.leftBoarding = true
            r.leftAt = p.at
        } else if let t = r.stops.first?.time, t.basis == .live {
            r.boardingTime = t.expected
        }
        r.liveMatch = matchedLive
        if stops.count >= 2, let last = r.stops.last {
            if leg.alight != nil {
                r.alightTime = last.time?.expected
                r.basis = last.time?.basis ?? .estimated
                r.alightReached = passed[last.id] != nil
                r.reachedAt = passed[last.id]?.at
                r.alightNext = r.leftBoarding && next == stops.count - 1
            } else {
                r.basis = matchedLive ? .live : .estimated
                r.endOfRun = passed[last.id] != nil
            }
        }
        return r
    }
}
