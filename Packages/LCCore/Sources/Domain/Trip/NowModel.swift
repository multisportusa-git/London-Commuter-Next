import Foundation

// Cycle 1 trip contract: the leg state machine, the Murphy cases (plan section 5) and the ONE output every
// surface renders (`NowModel`: trip screen, On board pill, Watch, later the Live Activity). Words are never stored
// here: an instruction is a `TripLine` (a kind plus its data), turned into words only through CommuterCopy
// (`TripLine.text(_:)`, `TripLine.copyKey`). Codable so the same value can be relayed to the Watch and kept in a
// `TripSnapshot`.

// MARK: Leg state machine (A1)

/// Where the rider is in one leg. A3 moves forward only, except `boarding` → `atStop` on the "I made it" undo.
public enum LegPhase: String, TolerantWireEnum, CaseIterable {
    /// Before leaving: "Leave by 08:05 · Stop M".
    case planned
    /// On foot to the boarding point: "You'll make the 08:13 · Stop M across the road".
    case walking
    /// At the stop or platform, waiting: "486 in 4 min · Stop M".
    case atStop
    /// The vehicle is here: "Board now · Stop M".
    case boarding
    /// Riding: "Ride to North Greenwich · 7 stops".
    case onBoard
    /// The alighting stop is next: "Get off next stop · North Greenwich".
    case approaching
    /// Off this leg, on the way to the next one: "Platform 3 · Eastbound · NB · the 08:36 · 6 min walk".
    /// During `.interchange`, `NowModel.leg`, `legIndex` and `vehicle` already describe the NEXT leg.
    case interchange
    /// At the final destination.
    case arrived
    /// Finished by the app (arrival + ghost expiry, the leg ended with no next leg).
    case ended
    /// Closed by the rider (pill close, confirmed).
    case abandoned
    /// A phase from a newer build: drawn as the fallback line, never dropped.
    case unknown

    /// The pill shows once on board (CLAUDE.md "On board pill": not while boarding), through the approach, and
    /// during an interchange as it hands over to the next leg.
    public var showsPill: Bool {
        switch self {
        case .onBoard, .approaching, .interchange: true
        default: false
        }
    }

    /// The trip is over for every surface.
    public var isFinished: Bool { self == .arrived || self == .ended || self == .abandoned }
}

// MARK: Murphy (plan section 5)

/// One thing that went wrong, each with defined behaviour (section 5). Several can hold at once; the first in
/// `NowModel.issues` is the one `instruction` speaks.
public enum TripIssueKind: String, TolerantWireEnum, CaseIterable {
    /// Estimate dropped: "Delayed · last expected 09:17" (never reverts to the timetable).
    case delayed
    /// Planned vehicle earlier by a minute or more: "Now 08:11, was 08:13 · Hurry".
    case earlier
    /// Later by a minute or more: "Now 08:15, was 08:13".
    case later
    /// Prediction vanished at "1 min": "08:13 didn't show · next 08:21".
    case ghost
    /// Short-working / curtailment before the alighting stop: "This bus now ends at X · next 486 in 6 min".
    case curtailed
    /// "No longer calls at Charlton": loud alert.
    case skipsYourStop
    /// Cancelled: next on the same route plus one planner option.
    case cancelled
    /// A proposal, not a switch: "You'll miss the 08:50 · next 08:54 · Charlton 09:32 · [I made it]".
    case missedConnection
    /// Off the planned route beyond where routes split (2 fixes, >150 m): "You're on the 380; the 486 …".
    case wrongVehicle
    /// "Now platform 2 (was 1)" + haptic + notification.
    case platformChange
    /// No GPS underground: carried on the run until GPS rejoins at the surface.
    case noGPSUnderground
    /// Core Motion still + run departed (cycle 3): "You're on the 08:39".
    case firstTrainFull
    /// The run left the stop with no evidence the rider got on (PR-A3): "Did you get on the 08:13?" with "I'm on"
    /// and the next departure offered.
    case didYouBoard
    case unknown
}

/// How loudly an issue is raised.
public enum TripSeverity: String, TolerantWireEnum, CaseIterable {
    /// Shown in place.
    case info
    /// Shown plus a haptic.
    case warning
    /// Shown, haptic and a notification (skips your stop, platform change, cancelled, missed connection).
    case alert
    case unknown
}

public struct TripIssue: Codable, Sendable, Hashable {
    public var kind: TripIssueKind
    public var severity: TripSeverity
    /// The sentence for this issue (also `NowModel.instruction` when it is the first issue).
    public var message: TripLine
    public var since: Date?

    public init(kind: TripIssueKind, severity: TripSeverity, message: TripLine, since: Date? = nil) {
        self.kind = kind
        self.severity = severity
        self.message = message
        self.since = since
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(kind: c.tolerant(TripIssueKind.self, .kind) ?? .unknown, severity: c.tolerant(TripSeverity.self, .severity) ?? .info,
                  message: c.tolerant(TripLine.self, .message) ?? .fallback, since: c.tolerant(Date.self, .since))
    }
}

// MARK: Lines (the words, by kind; CommuterCopy owns the sentences)

/// Every sentence a trip surface can say. Each maps to one copy key (CommuterCopy `TripLine.copyKey`, an exhaustive
/// switch) whose placeholders are named after `TripLineArgs` fields. A3 picks the kind that matches the data it
/// has ("Delayed" with no estimate is `delayedNoEstimate`, not `delayed` with a nil time); a line whose
/// placeholders are not all filled renders as `fallback` rather than showing a raw `{placeholder}`.
public enum TripLineKind: String, TolerantWireEnum, CaseIterable {
    // Phases (`rideTowards`: a leg whose alighting stop is unknown)
    case leaveBy, walkTo, walkMakeIt, waitAt, boardNow, rideTo, rideTowards, getOffNext, changeTo, arrived, ended, abandoned, starting
    // Murphy
    case delayed, delayedNoEstimate, earlierHurry, later, ghost, curtailed, skipsYourStop, cancelled, missedConnection
    case wrongVehicle, platformChange, noGPSUnderground, firstTrainFull
    /// R171/R196 (L0): the rider's fixes contradict the run they are said to be on (off its route, or still at the boarding
    /// stop after it moved on) and what they are on instead is not known: "You don't seem to be on the 486 bus". A doubt
    /// raised under `TripIssueKind.wrongVehicle`, never a switch.
    case notOnRun
    /// The same rows with no next departure to offer (the last bus of the night, an empty board): the rider is told
    /// what happened, never "Trip in progress" because `{next}` had no value (PR-A3).
    case ghostNoNext, cancelledNoNext, curtailedNoNext
    /// The run left and nothing says the rider is on it: ask, never assume ("Did you get on the 08:13?").
    case didYouBoard
    // The next step underneath the instruction
    case thenLeg, thenArrive
    // Pill (`pillOnBoardTowards`: alighting stop unknown)
    case pillOnBoard, pillOnBoardTowards, pillNextLeg
    /// "Trip in progress": an unknown kind, or a line with a placeholder missing.
    case fallback
    case unknown
}

/// The data a line's placeholders read. Names match the copy placeholders: `{time}`, `{was}`, `{next}`,
/// `{arrive}`, `{minutes}`, `{count}`, `{stop}`, `{point}`, `{place}` (point + pointKind), `{wasPoint}`, `{line}`, `{plannedLine}`, `{towards}`,
/// `{vehicle}` (from `mode`), `{direction}` (from `direction`). Times are formatted HH:mm London by CommuterCopy.
public struct TripLineArgs: Codable, Sendable, Hashable {
    public var time: Date?
    public var was: Date?
    public var next: Date?
    public var arrive: Date?
    public var minutes: Int?
    public var count: Int?
    public var stop: String?
    public var point: String?
    /// How `{place}` names the point ("Stop M", "Platform 3").
    public var pointKind: BoardingPointKind?
    public var wasPoint: String?
    public var line: String?
    public var plannedLine: String?
    public var towards: String?
    public var mode: WireMode?
    public var direction: DirectionLabel?

    public init(time: Date? = nil, was: Date? = nil, next: Date? = nil, arrive: Date? = nil, minutes: Int? = nil,
                count: Int? = nil, stop: String? = nil, point: String? = nil, pointKind: BoardingPointKind? = nil, wasPoint: String? = nil, line: String? = nil,
                plannedLine: String? = nil, towards: String? = nil, mode: WireMode? = nil, direction: DirectionLabel? = nil) {
        self.time = time; self.was = was; self.next = next; self.arrive = arrive
        self.minutes = minutes.map { max(0, $0) }; self.count = count.map { max(0, $0) }
        self.stop = stop; self.point = Placeholder.platform(point); self.pointKind = pointKind; self.wasPoint = wasPoint; self.line = line; self.plannedLine = plannedLine
        self.towards = towards; self.mode = mode; self.direction = direction
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(time: c.tolerant(Date.self, .time), was: c.tolerant(Date.self, .was), next: c.tolerant(Date.self, .next),
                  arrive: c.tolerant(Date.self, .arrive), minutes: c.tolerant(Int.self, .minutes), count: c.tolerant(Int.self, .count),
                  stop: c.tolerant(String.self, .stop), point: c.tolerant(String.self, .point),
                  pointKind: c.tolerant(BoardingPointKind.self, .pointKind), wasPoint: c.tolerant(String.self, .wasPoint),
                  line: c.tolerant(String.self, .line), plannedLine: c.tolerant(String.self, .plannedLine),
                  towards: c.tolerant(String.self, .towards), mode: c.tolerant(WireMode.self, .mode),
                  direction: c.tolerant(DirectionLabel.self, .direction))
    }
}

/// One sentence: a kind and its data. Never a string.
public struct TripLine: Codable, Sendable, Hashable {
    public var kind: TripLineKind
    public var args: TripLineArgs

    public init(_ kind: TripLineKind, _ args: TripLineArgs = TripLineArgs()) {
        self.kind = kind
        self.args = args
    }

    public static let fallback = TripLine(.fallback)

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(c.tolerant(TripLineKind.self, .kind) ?? .unknown, c.tolerant(TripLineArgs.self, .args) ?? TripLineArgs())
    }
}

// MARK: Honest time (principle 2; data spike "honest precision")

/// Where a time came from.
public enum TripTimeBasis: String, TolerantWireEnum, CaseIterable {
    case live
    case timetable
    /// Worked out by the app (DLR chained runs, smoothed run times).
    case estimated
    /// From the rider's own GPS while on board.
    case fromYourGPS
    /// Carried along the run with no fresh data (underground, offline): drawn with its age.
    case carried
    case unknown
}

public enum TimePrecision: String, TolerantWireEnum, CaseIterable {
    case seconds
    /// Tube, DLR, Overground, Elizabeth, tram, National Rail: the seconds are the snapshot's, never drawn.
    case wholeMinutes
    case unknown
}

/// One time at one stop, honestly. `lastExpected` is kept when the estimate is dropped ("Delayed · last expected
/// 09:17"); an estimate never reverts to the timetable.
public struct TripTime: Codable, Sendable, Hashable {
    public var scheduled: Date?
    public var expected: Date?
    public var lastExpected: Date?
    public var basis: TripTimeBasis
    public var precision: TimePrecision
    /// "Delayed" with no estimate (Darwin etd "Delayed").
    public var isDelayedNoEstimate: Bool
    public var isCancelled: Bool

    public init(scheduled: Date? = nil, expected: Date? = nil, lastExpected: Date? = nil, basis: TripTimeBasis,
                precision: TimePrecision = .wholeMinutes, isDelayedNoEstimate: Bool = false, isCancelled: Bool = false) {
        self.scheduled = scheduled; self.expected = expected; self.lastExpected = lastExpected
        self.basis = basis; self.precision = precision
        self.isDelayedNoEstimate = isDelayedNoEstimate; self.isCancelled = isCancelled
    }

    /// The time to draw: the estimate, else the last estimate, else the timetable.
    public var best: Date? { expected ?? lastExpected ?? scheduled }

    /// The same time, kept from an earlier answer: a live estimate is now `.carried` (drawn as not live, with the age
    /// the freshness gives); every other basis stays what it was (a timetable time is never dressed up as an estimate).
    public var carried: TripTime {
        var t = self
        if t.basis == .live { t.basis = .carried }
        return t
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(scheduled: c.tolerant(Date.self, .scheduled), expected: c.tolerant(Date.self, .expected),
                  lastExpected: c.tolerant(Date.self, .lastExpected), basis: c.tolerant(TripTimeBasis.self, .basis) ?? .unknown,
                  precision: c.tolerant(TimePrecision.self, .precision) ?? .unknown,
                  isDelayedNoEstimate: c.tolerant(Bool.self, .isDelayedNoEstimate) ?? false,
                  isCancelled: c.tolerant(Bool.self, .isCancelled) ?? false)
    }
}

// MARK: Progress (tripProgress, tripNextStop, tripETA)

public enum StopStatus: String, TolerantWireEnum, CaseIterable {
    case passed, current, next, upcoming
    /// Not called at (DLR skipped stops seen 14 Oct; short-working beyond the new end).
    case skipped
    case unknown
}

public struct TripProgressStop: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var time: TripTime?
    public var status: StopStatus
    public var isBoarding: Bool
    public var isAlighting: Bool
    /// The platform, stop letter or pier at THIS stop, when the data has one (National Rail gives a platform at every
    /// calling point; the boarding and alighting stops also carry theirs on the plan's `StopRef`). Placeholders
    /// ("null", "Platform Unknown") are dropped to nil. Change 231: shown in the stop's expanded panel.
    public var point: String?
    public var pointKind: BoardingPointKind

    public init(id: String, name: String, time: TripTime? = nil, status: StopStatus, isBoarding: Bool = false, isAlighting: Bool = false,
                point: String? = nil, pointKind: BoardingPointKind = .unknown) {
        self.id = id; self.name = name; self.time = time; self.status = status
        self.isBoarding = isBoarding; self.isAlighting = isAlighting
        self.point = Placeholder.platform(point); self.pointKind = pointKind
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decode(String.self, forKey: .id), name: c.tolerant(String.self, .name) ?? "",
                  time: c.tolerant(TripTime.self, .time), status: c.tolerant(StopStatus.self, .status) ?? .unknown,
                  isBoarding: c.tolerant(Bool.self, .isBoarding) ?? false, isAlighting: c.tolerant(Bool.self, .isAlighting) ?? false,
                  point: c.tolerant(String.self, .point), pointKind: c.tolerant(BoardingPointKind.self, .pointKind) ?? .unknown)
    }
}

/// The stops of the current leg, boarding to alighting (more beyond it only when the rider stays on). With no
/// alighting stop (`TripPlanLeg.alight == nil`) it is the line onward and `remainingToAlight` counts every stop left.
public struct TripProgress: Codable, Sendable, Hashable {
    public var stops: [TripProgressStop]

    public init(stops: [TripProgressStop]) { self.stops = stops }

    public var passedCount: Int { stops.filter { $0.status == .passed }.count }
    public var next: TripProgressStop? { stops.first { $0.status == .next } ?? stops.first { $0.status == .upcoming } }
    /// Stops still to call at, up to and including the alighting stop (skipped ones are not counted).
    public var remainingToAlight: Int {
        var n = 0
        for s in stops where s.status == .next || s.status == .upcoming || s.status == .current {
            if s.status != .current { n += 1 }
            if s.isAlighting { break }
        }
        return n
    }
    public var alighting: TripProgressStop? { stops.first { $0.isAlighting } }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(stops: c.lossy(TripProgressStop.self, .stops))
    }
}

// MARK: Vehicle identification (tripVehicle; principle 3)

/// How to recognise the vehicle, as the rider sees it.
public struct VehicleIdentification: Codable, Sendable, Hashable {
    public var mode: WireMode
    /// Line id for the official colour and glyph; name as text.
    public var line: LineRef
    /// Front-display words ("North Greenwich").
    public var frontDisplay: String?
    /// Stop letter, platform, stand or pier, and its side of the road.
    public var boardingPoint: StopRef
    /// Set during a platform change ("Now platform 2 (was 1)").
    public var wasPoint: String?
    public var direction: DirectionLabel?
    public var departs: TripTime?
    /// 1 = the next one; 2 = "the 2nd train, not the next" (look-alikes ahead of it don't serve the stop).
    public var whichOne: Int?
    /// Other lines that serve the rider's stop from here ("either works").
    public var lookAlikes: [LineRef]
    public var eitherWorks: Bool
    public var run: RunKey?

    public init(mode: WireMode, line: LineRef, frontDisplay: String? = nil, boardingPoint: StopRef, wasPoint: String? = nil,
                direction: DirectionLabel? = nil, departs: TripTime? = nil, whichOne: Int? = nil, lookAlikes: [LineRef] = [],
                eitherWorks: Bool = false, run: RunKey? = nil) {
        self.mode = mode; self.line = line; self.frontDisplay = frontDisplay; self.boardingPoint = boardingPoint
        self.wasPoint = Placeholder.platform(wasPoint); self.direction = direction; self.departs = departs
        self.whichOne = whichOne.flatMap { $0 >= 1 ? $0 : nil }
        self.lookAlikes = lookAlikes; self.eitherWorks = eitherWorks; self.run = run
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(mode: c.tolerant(WireMode.self, .mode) ?? .unknown, line: try c.decode(LineRef.self, forKey: .line),
                  frontDisplay: c.tolerant(String.self, .frontDisplay), boardingPoint: try c.decode(StopRef.self, forKey: .boardingPoint),
                  wasPoint: c.tolerant(String.self, .wasPoint), direction: c.tolerant(DirectionLabel.self, .direction),
                  departs: c.tolerant(TripTime.self, .departs), whichOne: c.tolerant(Int.self, .whichOne),
                  lookAlikes: c.lossy(LineRef.self, .lookAlikes), eitherWorks: c.tolerant(Bool.self, .eitherWorks) ?? false,
                  run: c.tolerant(RunKey.self, .run))
    }
}

// MARK: Data honesty (FetchResult mirrored in Core so the Watch can read it)

/// The four fetch states (CommuterData `FetchResult`) plus the trip-only cases. CommuterData maps a
/// `FetchResult` onto this (`FetchResult.tripFreshness(now:)`).
public enum TripFreshnessKind: String, TolerantWireEnum, CaseIterable {
    /// First answer pending.
    case loading
    case live
    /// Last good answer with its age.
    case stale
    /// The provider said no (422, 404, unreadable) and nothing older is held.
    case refused
    /// No network; `asOf` is the last good answer's time, nil when nothing was ever held.
    case offline
    /// No network, but on board the rider's GPS carries the position ("Offline · from your GPS").
    case offlineFromGPS
    /// No live data for this run at all (DLR terminus, river before departure): timetable only.
    case timetable
    case unknown
}

public struct TripFreshness: Codable, Sendable, Hashable {
    public var kind: TripFreshnessKind
    /// When the shown data was true.
    public var asOf: Date?
    /// Why it isn't live (`Reason.code`, e.g. "no_journey", "upstream").
    public var reasonCode: String?
    /// "TfL" or "National Rail": which provider to name.
    public var isNationalRail: Bool

    public init(kind: TripFreshnessKind, asOf: Date? = nil, reasonCode: String? = nil, isNationalRail: Bool = false) {
        self.kind = kind; self.asOf = asOf; self.reasonCode = reasonCode; self.isNationalRail = isNationalRail
    }

    /// `reasonCode` of a `.stale` freshness whose run has gone from fresh answers (R49: terminated short, or dropped by
    /// TfL): the stops shown are the last known, as of `asOf` ("Lost track of this train since 19:07").
    public static let lostTrackReason = "lostTrack"
    /// `reasonCode` of a `.stale` freshness with no time: nothing live was had for this run, the times are the app's
    /// estimate (R45: a held DLR ride with no train matched) ("Estimated").
    public static let estimatedReason = "estimated"
    /// `reasonCode` of a `.stale` freshness whose answers keep arriving but whose data was already old when it did (R185:
    /// TfL's own prediction time well before the fetch, the feed stopped updating): "Updated 4 min ago", never "Live".
    public static let feedStaleReason = "feedStale"

    /// `reasonCode` of a freshness whose run can't be followed (R53): its own calls were refused poll after poll and
    /// nothing live replaced them ("Can't follow this train live").
    public static let cannotFollowReason = "cannotFollow"

    /// Reason codes of a broker that could not get an answer from the provider (5xx, timeout, rate limit, the broker
    /// not reached): only these may say "Couldn't reach TfL".
    /// "partial" (R208): the broker answered without a part (a hub's DLR station) it could not get from TfL.
    public static let unreachableReasons: Set<String> = ["upstream", "timedOut", "rateLimited", "transport", "http", "partial"]

    /// R53: a refusal is "couldn't reach the provider" only when the reason says so (or none is known, as before). Not
    /// found, a bad request, a 422 or an unreadable answer mean the provider was reached and the request was refused.
    public var isUnreachable: Bool {
        guard let code = reasonCode, !code.isEmpty else { return true }
        return Self.unreachableReasons.contains(code)
    }

    /// Seconds old at `now`, never negative (the clock may move backwards); nil with no time.
    public func age(now: Date) -> TimeInterval? {
        asOf.map { max(0, now.timeIntervalSince($0)) }
    }

    /// Source and age show only when the data isn't live or is stale (principle 2).
    public var showsHonestyLine: Bool { kind != .live }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(kind: c.tolerant(TripFreshnessKind.self, .kind) ?? .unknown, asOf: c.tolerant(Date.self, .asOf),
                  reasonCode: c.tolerant(String.self, .reasonCode), isNationalRail: c.tolerant(Bool.self, .isNationalRail) ?? false)
    }
}

// MARK: Proposal, pill, lock, intents

/// A missed connection or cancellation alternative: offered, never switched to without the rider. "I made it" is
/// offered only for `.missedConnection`; every proposal offers "Take it" / "Keep my plan".
public struct TripProposal: Codable, Sendable, Hashable {
    /// What the proposal answers (`.missedConnection`, `.cancelled`, `.curtailed`, `.ghost`).
    public var kind: TripIssueKind
    public var message: TripLine
    /// The leg the session would switch to on accept.
    public var replacement: TripPlanLeg?
    /// Arrival at the destination if accepted.
    public var arriveAt: Date?

    public init(kind: TripIssueKind, message: TripLine, replacement: TripPlanLeg? = nil, arriveAt: Date? = nil) {
        self.kind = kind; self.message = message; self.replacement = replacement; self.arriveAt = arriveAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(kind: c.tolerant(TripIssueKind.self, .kind) ?? .unknown, message: c.tolerant(TripLine.self, .message) ?? .fallback, replacement: c.tolerant(TripPlanLeg.self, .replacement),
                  arriveAt: c.tolerant(Date.self, .arriveAt))
    }
}

/// The On board pill (CLAUDE.md): in the top header on every screen once on board; tapping returns to the trip.
/// Closes when the rider closes it (with a confirm) or when the leg ends, and hands over to the next leg.
public struct TripPill: Codable, Sendable, Hashable {
    /// "On board · 486 to North Greenwich".
    public var title: TripLine
    public var legIndex: Int
    public var legCount: Int
    /// The close confirm is showing ("End this trip?").
    public var isConfirmingClose: Bool
    /// Set as a leg ends: the line the pill becomes ("Next: Jubilee from North Greenwich").
    public var handsOverTo: TripLine?

    public init(title: TripLine, legIndex: Int, legCount: Int, isConfirmingClose: Bool = false, handsOverTo: TripLine? = nil) {
        self.title = title; self.legIndex = max(0, legIndex); self.legCount = max(1, legCount)
        self.isConfirmingClose = isConfirmingClose; self.handsOverTo = handsOverTo
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(title: c.tolerant(TripLine.self, .title) ?? .fallback, legIndex: c.tolerant(Int.self, .legIndex) ?? 0,
                  legCount: c.tolerant(Int.self, .legCount) ?? 1, isConfirmingClose: c.tolerant(Bool.self, .isConfirmingClose) ?? false,
                  handsOverTo: c.tolerant(TripLine.self, .handsOverTo))
    }
}

/// What still responds while locked (CLAUDE.md "Lock"): only these, everywhere, including the tab bar, back and
/// the pill.
public enum LockAllowedInput: String, Sendable, CaseIterable {
    case scroll, holdToUnlock
}

/// The app-wide lock (plan principle 4): a full-screen cover at the root while locked.
public struct AppLockState: Sendable, Hashable {
    public var isLocked: Bool
    public static let holdToUnlock: Duration = .seconds(1)
    public static let allowedWhileLocked: Set<LockAllowedInput> = [.scroll, .holdToUnlock]

    public init(isLocked: Bool) { self.isLocked = isLocked }

    /// Whether an input is honoured now (PR-C's cover calls this; everything else is ignored while locked).
    public func allows(_ input: LockAllowedInput?) -> Bool {
        guard isLocked else { return true }
        guard let input else { return false }
        return Self.allowedWhileLocked.contains(input)
    }
}

/// What the trip screen and the pill can ask for (sent through `Intent.trip`). TripSession is the only place that acts.
public enum TripIntent: Sendable, Hashable {
    /// "I'm on" (manual boarding; also the kill switch path when auto on-board is off).
    case confirmBoarded
    /// "I made it" on a missed-connection proposal or a wrong "missed" call.
    case madeIt
    /// One-tap undo of the last rider action ("I'm on", "I made it").
    case undo
    case acceptProposal
    case declineProposal
    /// The pill's close: shows the confirm.
    case requestClose
    case confirmClose
    case cancelClose
    /// Pill tap: show the trip screen.
    case openTrip
    case refresh
}

// MARK: The one output

/// Everything a surface needs for this moment of the trip. Built by TripSession (PR-A3) only; rendered by the trip
/// screen (PR-B, through `TripScreenModel`), the pill (PR-C), the Watch and later the Live Activity.
public struct NowModel: Codable, Sendable, Hashable {
    public static let schemaVersion = 1

    public var schemaVersion: Int
    public var tripID: String
    /// When this model was built (the session's Clock).
    public var generatedAt: Date
    /// The leg in hand; during `.interchange` the NEXT leg (with `leg` and `vehicle`).
    public var legIndex: Int
    public var legCount: Int
    public var leg: TripPlanLeg
    public var phase: LegPhase
    /// Murphy cases in force, the one `instruction` speaks first.
    public var issues: [TripIssue]
    /// `tripNow`: the one instruction line for this moment.
    public var instruction: TripLine
    /// The next step underneath ("Then Jubilee from North Greenwich · 08:36"); nil on the last step.
    public var then: TripLine?
    /// `tripVehicle`; nil on walking legs and once arrived.
    public var vehicle: VehicleIdentification?
    /// `tripProgress` / `tripNextStop`.
    public var progress: TripProgress?
    /// `tripETA`: arrival at this leg's alighting stop.
    public var legArrival: TripTime?
    /// Arrival at the trip's destination.
    public var tripArrival: TripTime?
    public var nextLeg: TripPlanLeg?
    public var freshness: TripFreshness
    public var proposal: TripProposal?
    /// Present while the pill shows (`phase.showsPill`), and as it hands over.
    public var pill: TripPill?
    /// "Undo" is offered (after "I'm on" / "I made it").
    public var canUndo: Bool
    /// "End this trip?" is being asked (the rider pressed End trip; R44: the trip screen asks it as well as the pill,
    /// and before boarding, when there is no pill, only the screen does).
    public var isConfirmingClose: Bool

    public init(tripID: String, generatedAt: Date, legIndex: Int, legCount: Int, leg: TripPlanLeg, phase: LegPhase,
                issues: [TripIssue] = [], instruction: TripLine, then: TripLine? = nil, vehicle: VehicleIdentification? = nil,
                progress: TripProgress? = nil, legArrival: TripTime? = nil, tripArrival: TripTime? = nil,
                nextLeg: TripPlanLeg? = nil, freshness: TripFreshness, proposal: TripProposal? = nil, pill: TripPill? = nil,
                canUndo: Bool = false, isConfirmingClose: Bool = false) {
        self.schemaVersion = Self.schemaVersion
        self.tripID = tripID; self.generatedAt = generatedAt
        self.legIndex = max(0, legIndex); self.legCount = max(1, legCount)
        self.leg = leg; self.phase = phase; self.issues = issues; self.instruction = instruction; self.then = then
        self.vehicle = vehicle; self.progress = progress; self.legArrival = legArrival; self.tripArrival = tripArrival
        self.nextLeg = nextLeg; self.freshness = freshness; self.proposal = proposal; self.pill = pill; self.canUndo = canUndo
        self.isConfirmingClose = isConfirmingClose
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // A model from a newer schema may mean something this build would misread: refuse it (the relay waits for
        // the next one; a snapshot drops it and redraws after the first poll).
        if let v = c.tolerant(Int.self, .schemaVersion), v > Self.schemaVersion {
            throw DecodingError.dataCorruptedError(forKey: .schemaVersion, in: c, debugDescription: "NowModel schema \(v) is newer than \(Self.schemaVersion)")
        }
        self.init(tripID: try c.decode(String.self, forKey: .tripID), generatedAt: c.tolerant(Date.self, .generatedAt) ?? .distantPast,
                  legIndex: c.tolerant(Int.self, .legIndex) ?? 0, legCount: c.tolerant(Int.self, .legCount) ?? 1,
                  leg: try c.decode(TripPlanLeg.self, forKey: .leg), phase: c.tolerant(LegPhase.self, .phase) ?? .unknown,
                  issues: c.lossy(TripIssue.self, .issues), instruction: c.tolerant(TripLine.self, .instruction) ?? .fallback,
                  then: c.tolerant(TripLine.self, .then), vehicle: c.tolerant(VehicleIdentification.self, .vehicle),
                  progress: c.tolerant(TripProgress.self, .progress), legArrival: c.tolerant(TripTime.self, .legArrival),
                  tripArrival: c.tolerant(TripTime.self, .tripArrival), nextLeg: c.tolerant(TripPlanLeg.self, .nextLeg),
                  freshness: c.tolerant(TripFreshness.self, .freshness) ?? TripFreshness(kind: .unknown),
                  proposal: c.tolerant(TripProposal.self, .proposal), pill: c.tolerant(TripPill.self, .pill),
                  canUndo: c.tolerant(Bool.self, .canUndo) ?? false,
                  isConfirmingClose: c.tolerant(Bool.self, .isConfirmingClose) ?? false)
        self.schemaVersion = c.tolerant(Int.self, .schemaVersion) ?? Self.schemaVersion
    }
}

extension NowModel {
    /// nil for anything unreadable or from a newer schema (the Watch relay and Live Activity use this, never `try`).
    public static func decode(_ data: Data) -> NowModel? { try? TripSnapshot.decoder().decode(NowModel.self, from: data) }
}
