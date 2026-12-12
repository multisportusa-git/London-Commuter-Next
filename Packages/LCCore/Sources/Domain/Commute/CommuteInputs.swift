import Foundation

// Change 169 (Phase B item 3): the Commute tab's model in the app layer. Everything the model reads is a value passed
// in (saved places and routes, the clock, the lock, and the live answers the app fetched), so the same inputs always
// give the same screen and every state can be built in a test or in Theme Lab. The model never writes anything: Home
// and Work change only in Settings (R104), and fetching stays with the app, which reads `CommuteScreen.needs`.

/// A saved commute route, leg by leg, as far as the model needs it (the app's `CommuteRoute` maps onto this).
public struct CommuteSavedRoute: Sendable, Hashable {
    public struct Leg: Sendable, Hashable {
        public var from: Station?
        public var to: Station?
        /// tube, elizabeth-line, overground, dlr, tram, national-rail, bus, river-bus.
        public var mode: String
        /// The line the rider typed; empty for anything on `mode`.
        public var line: String

        public init(from: Station?, to: Station?, mode: String, line: String = "") {
            self.from = from
            self.to = to
            self.mode = mode
            self.line = line
        }

        public var reversed: Leg { Leg(from: to, to: from, mode: mode, line: line) }
        public var isComplete: Bool { from != nil && to != nil }
    }

    public var legs: [Leg]
    /// KO / P1-B-2: when the rider picked a journey in Choose journey, the time that journey's first ride left. The plan
    /// follows these legs from then (while it is still ahead), not from the next departure after "now".
    public var startAt: Date?

    public init(legs: [Leg], startAt: Date? = nil) {
        self.legs = legs
        self.startAt = startAt
    }

    public var origin: Station? { legs.first?.from }
    public var destination: Station? { legs.last?.to }
    public var isComplete: Bool { !legs.isEmpty && legs.allSatisfy(\.isComplete) }
    /// The route run backwards (the evening route when "evening reverses morning" is on).
    public var reversed: CommuteSavedRoute { CommuteSavedRoute(legs: legs.reversed().map(\.reversed)) }
    /// The plan request's identity for a pinned route: its legs and the time that was picked (the same legs picked at
    /// another time are another plan).
    public var pinKey: String {
        guard let startAt, startAt.timeIntervalSince1970.isFinite else { return key }
        return key + "@" + String(Int(safe: startAt.timeIntervalSince1970 / 60))
    }
    /// Changes whenever the route does (CommuteRoute.key's shape): part of the plan request's key.
    public var key: String {
        legs.map { "\($0.from?.id ?? $0.from?.name ?? "")-\($0.mode)-\($0.line)-\($0.to?.id ?? $0.to?.name ?? "")" }
            .joined(separator: "|")
    }
}

/// What the app has saved, read once per evaluation. Restored as-is after the app is killed.
public struct CommuteSaved: Sendable, Equatable {
    /// A direction the rider picked with the flip button, and when.
    public struct Manual: Sendable, Equatable {
        public var direction: CommuteDirection
        public var setAt: Date
        public init(direction: CommuteDirection, setAt: Date) {
            self.direction = direction
            self.setAt = setAt
        }
    }

    /// A one-off trip set with "Going somewhere else", and when.
    public struct Detour: Sendable, Equatable {
        public var origin: Station
        public var destination: Station
        public var setAt: Date
        public init(origin: Station, destination: Station, setAt: Date) {
            self.origin = origin
            self.destination = destination
            self.setAt = setAt
        }
    }

    public var home: Station?
    public var work: Station?
    public var morningRoute: CommuteSavedRoute?
    public var eveningRoute: CommuteSavedRoute?
    public var eveningReversesMorning: Bool
    public var manual: Manual?
    public var detour: Detour?
    /// A journey picked for this trip (Choose journey) or built for it only (Route legs), with its legs.
    public var pin: ThisTripOverride.Pin?
    public var pinnedRoute: CommuteSavedRoute?

    public init(home: Station? = nil, work: Station? = nil, morningRoute: CommuteSavedRoute? = nil,
                eveningRoute: CommuteSavedRoute? = nil, eveningReversesMorning: Bool = true, manual: Manual? = nil,
                detour: Detour? = nil, pin: ThisTripOverride.Pin? = nil, pinnedRoute: CommuteSavedRoute? = nil) {
        self.home = home
        self.work = work
        self.morningRoute = morningRoute
        self.eveningRoute = eveningRoute
        self.eveningReversesMorning = eveningReversesMorning
        self.manual = manual
        self.detour = detour
        self.pin = pin
        self.pinnedRoute = pinnedRoute
    }
}

/// One fetch's outcome, as the model reads it. The same four cases as CommuterData's `FetchResult` (which maps onto
/// this with `commuteFeed`); "not asked yet" is a nil feed, never one of these.
public enum CommuteFeed<Value: Sendable>: Sendable {
    case fresh(Value, asOf: Date)
    case stale(Value, age: Duration, because: Reason)
    case refused(Reason)
    case offline(lastGood: Value?, since: Date?)

    public var value: Value? {
        switch self {
        case .fresh(let v, _), .stale(let v, _, _): v
        case .offline(let v, _): v
        case .refused: nil
        }
    }
}

extension CommuteFeed {
    /// R234: a stale answer's age is the age it arrived with plus how long it has been held since (`receivedAt`). The model
    /// turns an age into a time as `now - age`, so an age frozen at arrival made the answer look as young as the clock
    /// moved on: a board held for ten minutes still said "2 minutes ago". A clock that moved back never makes it younger.
    public func aged(since receivedAt: Date, now: Date) -> CommuteFeed<Value> {
        guard case .stale(let value, let age, let why) = self else { return self }
        let held = now.timeIntervalSince(receivedAt)
        guard held.isFinite, held > 0 else { return self }
        return .stale(value, age: age + .seconds(held), because: why)
    }
}

/// A fetch's outcome together with what it was fetched for: the plan request's key, or the board's stop id. An
/// answer (even a refusal) for another key is never shown under this trip: the morning's plan or board must not
/// appear under the evening header after the noon switch, a flip, or a pin.
public struct CommuteAnswer<Value: Sendable>: Sendable {
    public var key: String
    public var feed: CommuteFeed<Value>
    public init(key: String, _ feed: CommuteFeed<Value>) {
        self.key = key
        self.feed = feed
    }
}

/// The planner's answer for a `CommuteScreen.PlanRequest` (keyed by `PlanRequest.key`).
public struct CommutePlanAnswer: Sendable {
    public var routes: [JourneyRoute]
    /// The chosen route was planned and is what `routes` follows. false: it could not be (planner error, no options,
    /// a line it doesn't run) and `routes` is TfL's fastest instead. Ignored when nothing was chosen.
    public var followsChosen: Bool
    /// R100: a typed line the planner didn't offer ("TfL's planner didn't offer the 380 here · showing 53").
    public var lineNotes: [String]

    public init(routes: [JourneyRoute], followsChosen: Bool = true, lineNotes: [String] = []) {
        self.routes = routes
        self.followsChosen = followsChosen
        self.lineNotes = lineNotes
    }
}

/// A location fix (LocationFix is not a value; the app passes its latest fix).
public struct CommuteFix: Sendable, Equatable {
    public var latitude: Double
    public var longitude: Double
    public var at: Date
    public init(latitude: Double, longitude: Double, at: Date) {
        self.latitude = latitude
        self.longitude = longitude
        self.at = at
    }
}

/// What the app has fetched or measured so far. All optional: after a cold launch (or the app being killed) nothing
/// is held, and the screen says it is loading rather than showing anything old as live.
public struct CommuteLive: Sendable {
    public var location: CommuteFix?
    public var walk: WalkEstimate?
    /// Keyed by `CommuteScreen.PlanRequest.key`.
    public var plan: CommuteAnswer<CommutePlanAnswer>?
    /// Keyed by the board's stop id (`CommuteScreen.Needs.board`).
    public var board: CommuteAnswer<[Departure]>?
    /// Line status for the followed route's lines.
    public var disruptions: CommuteFeed<[Disruption]>?
    /// The last real estimate seen per service (R22).
    public var memory: ExpectedMemory
    /// What is known about the board's National Rail trains.
    public var rail: RailFacts
    /// M0-P1-settings-2: Settings > Transit Modes removed every row of the board just fetched, so an empty board is "mode switched
    /// off", never "nothing coming".
    public var boardModesHidden = false

    public init(location: CommuteFix? = nil, walk: WalkEstimate? = nil, plan: CommuteAnswer<CommutePlanAnswer>? = nil,
                board: CommuteAnswer<[Departure]>? = nil, disruptions: CommuteFeed<[Disruption]>? = nil,
                memory: ExpectedMemory = ExpectedMemory(), rail: RailFacts = RailFacts()) {
        self.rail = rail
        self.location = location
        self.walk = walk
        self.plan = plan
        self.board = board
        self.disruptions = disruptions
        self.memory = memory
    }
}

/// Everything one evaluation reads.
public struct CommuteInputs: Sendable {
    public var saved: CommuteSaved
    public var live: CommuteLive
    public var now: Date
    /// The app lock (JB, 14 Oct): while locked only scrolling and the lock respond.
    public var isLocked: Bool

    public init(saved: CommuteSaved, live: CommuteLive = CommuteLive(), now: Date, isLocked: Bool = false) {
        self.saved = saved
        self.live = live
        self.now = now
        self.isLocked = isLocked
    }
}
