import Domain
import Foundation

// The Station Board screen model (S3.2; spec section 4 slots boardHeader,
// boardTabs, boardFilters, board, callingPoints, boardMessages, boardFooter,
// states). Value types only: every field a theme can draw is `Sourced` or
// a `Phrase` (a copy key), never a bare string or number (F3). Times are
// kept as instants and turned into words against `now` by the Chassis tick,
// so countdowns and ages move without a new model.

/// What the place a row's vehicle stops at is called, as drawn and read: "Stop M" at a bus stop, "Platform 3" at a
/// station, the pier's own name at a pier (audit B7: a bus row used to say "Platform M"). Each row by its own mode, so
/// a hub with trains and buses labels each row right.
extension BoardingPointKind {
    /// "Stop M" / "Platform 3" / "Greenwich" (spoken "Greenwich pier"); a kind with no word of its own reads as a
    /// platform, as the board always has.
    func phrase(_ point: String) -> Phrase {
        Phrase(copyKey ?? .tripPointPlatform, text: ["point": point])
    }

    /// "-" until it is shown; spoken "Stop not shown yet" or "Platform not shown yet".
    var notShown: Phrase {
        switch self {
        case .stopLetter, .stand, .pier: Phrase(.boardStopNotShown)
        case .platform, .unknown: Phrase(.boardPlatformNotShown)
        }
    }

    /// "Platform not yet known" / "Stop not yet known": the heading over trains that have no platform announced yet
    /// (R143: that group used to be headed by the dash).
    var notYetKnown: Phrase {
        switch self {
        case .stopLetter, .stand, .pier: Phrase(.boardStopUnknown)
        case .platform, .unknown: Phrase(.boardPlatformUnknown)
        }
    }

    /// Whether the rider would call it a stop rather than a platform (tabs and column headings).
    var isStop: Bool { self == .stopLetter || self == .stand || self == .pier }
}

/// What a board's stopping places are: platforms (a station), stops (a bus stop, a pier), or both (a hub).
public enum BoardPoints: Sendable, Equatable {
    case platforms, stops, platformsAndStops

    init(_ kinds: [BoardingPointKind]) {
        let stops = kinds.filter(\.isStop).count
        self = stops == 0 ? .platforms : (stops == kinds.count ? .stops : .platformsAndStops)
    }
}

public struct CallingPointModel: Sendable, Equatable, Identifiable {
    public let id: Int
    public let name: Sourced<String>
    public let scheduled: Sourced<Date>?
    public let expected: Sourced<Date>?
    public let cancelled: Bool
}

public struct BoardRowModel: Sendable, Equatable, Identifiable {
    public let id: String
    public let mode: WireMode
    /// Line (TfL) or operator (National Rail).
    public let line: Sourced<String>
    /// Operator short code ("SE"), for themes that draw a badge.
    public let lineShort: Sourced<String>?
    public let scheduled: Sourced<Date>
    /// nil: no estimate (a delay with no estimate yet, a cancellation).
    public let expected: Sourced<Date>?
    /// The last real estimate seen for this service (R22): what "Delayed" says it last expected.
    public let lastExpected: Date?
    /// One or two destinations ("Luton & Rainham (Kent)").
    public let destination: Sourced<String>
    public let vias: [Sourced<String>]
    /// Arrivals board: "From London Cannon Street".
    public let origin: Phrase?
    /// Where the vehicle is going from here: the sign word (regular, first: "Eastbound", or a bus stop's "towards
    /// Charlton") and the heading the app works out (italic bound abbreviation "NB", then the arrow of
    /// `headingPoint`). nil when there is nothing true to say: never "inbound", never a guess.
    public let direction: TripDirectionModel?
    /// What `platform` is: a stop letter at a bus stop, a platform at a station (by the row's own mode).
    public let pointKind: BoardingPointKind
    /// nil: not shown yet (drawn as "-", spoken "Platform not shown yet" / "Stop not shown yet").
    public let platform: Sourced<String>?
    /// "Now platform 4", seen live between two polls.
    public let platformChange: Phrase?
    /// nil when the provider gives no status (TfL predictions).
    public let status: Phrase?
    public let isCancelled: Bool
    public let isDelayed: Bool
    /// The board's words for a delay or cancellation (only when the
    /// provider serves reason codes).
    public let reason: Sourced<String>?
    public let uncertainty: Phrase?
    public let coaches: Phrase?
    /// "Starts here" / "Terminates here".
    public let terminus: Phrase?
    public let replacementBus: Phrase?
    public let currentLocation: Sourced<String>?
    public let callingPoints: [CallingPointModel]
    /// Other lines TfL lists this same train under (R32): the row is found by their chips too.
    public var alsoLines: [String] = []
    /// The TfL "towards" text for a tube or rail platform ("Tower Hill"); nil for bus stops and when absent from the wire.
    /// Distinct from the row's direction sign ("Eastbound"): this is the next landmark, not the direction word.
    public var signageTowards: String? = nil
    public let serviceId: String?
    public let vehicleId: String?
    /// When the data this row came from is from (`BoardData.dataAsOf`, R43): TfL's own time, not the fetch clock.
    public let dataAsOf: Date
    /// Change 263 (K17): the key the row's place on screen is held by across refreshes (`BoardRowIdentity.scrollKey`); empty
    /// for a row built by hand, which is then held by its id.
    public var scrollKey: String = ""
    /// R241: how far the broker's clock is ahead of the phone's (`BoardData.clockOffset`). The row's times are on the broker's
    /// clock; the countdown reads the phone's `now` on that clock once (`brokerClock`), so a fast or slow phone counts true.
    public var clockOffset: TimeInterval = 0
    /// R241: the phone's clock is too far from the broker's to correct (`BoardData.clockUnknown`): the countdown says it
    /// does not know (the dash) rather than count a guess.
    public var clockUnknown: Bool = false
    /// What a scrolling screen holds the rider's place by: stable across polls (the id may carry a moving time, R150).
    public var anchorID: String { scrollKey.isEmpty ? id : scrollKey }

    /// A row whose time has passed is "Due" only while the data is younger than this; older, the board cannot know
    /// whether the train is still there or its time has moved, so it says "Due, checking" (R43). One refresh: TfL
    /// renews its predictions about every 30 s (the broker shares them for 15 s and the app polls every 10 s).
    public static let checkingAfter: TimeInterval = 30

    /// Has it left, is it late with no estimate (R21, R22): one rule in Core for every screen.
    public func timing(now: Date) -> DepartureTiming {
        // R241: a clock nobody can trust gives no countdown (cancelled and delayed words need no clock and still stand).
        let resolved = DepartureTiming.resolve(expected: expected?.value, scheduled: scheduled.value, isCancelled: isCancelled,
                                               isDelayed: isDelayed, now: brokerClock(now), lastExpected: lastExpected,
                                               // The row was listed by the board fetched at `scheduled.asOf` (every field of a row
                                               // carries its fetch time), on the phone's clock like `now`.
                                               listedAt: brokerClock(scheduled.asOf))
        switch resolved {
        case .due, .left: return clockUnknown ? .unknown : resolved
        default: return resolved
        }
    }

    /// A phone-clock instant on the broker's clock, where the row's times are (R241). The one place the offset meets a row;
    /// `dataAsOf` is already on the phone's clock (`BoardData.dataAsOf`) and is never corrected again.
    func brokerClock(_ phone: Date) -> Date { phone.addingTimeInterval(clockOffset) }

    /// "Due" under a minute, else "{min} min", counted to the expected time. A train whose time has passed
    /// says "Left" (it used to say "Due" for ever); one that is late with no estimate says "Delayed" and is
    /// never counted down to its timetable (R21, R22).
    public func countdown(now phoneNow: Date) -> Phrase {
        switch timing(now: phoneNow) {
        case .due(let target):
            // R43: its time has passed and the data is older than one refresh: the "Due" is a minute-old guess (at West
            // Ham "17:36 Due" stayed up for a minute while TfL already said 17:38:43). Say we are checking.
            let now = brokerClock(phoneNow)
            if target <= now, phoneNow.timeIntervalSince(dataAsOf) > Self.checkingAfter { return Phrase(.boardDueChecking) }
            // Whole minutes for rail modes (the seconds are the snapshot's); seconds only for a bus, and only
            // under a minute (R12).
            switch ArrivalPrecision.of(mode: mode.rawValue).countdown(seconds: Int(safe: target.timeIntervalSince(now))) {
            case .due: return Phrase(.boardDue)
            case .seconds(let n): return Phrase(n == 1 ? .boardSecondOne : .boardSeconds, text: ["sec": String(n)])
            case .minutes(let n): return Phrase(n == 1 ? .boardMinuteOne : .boardMinutes, text: ["min": String(n)])
            }
        case .left: return Phrase(.boardLeft)
        case .delayed: return Phrase(.boardDelayed)
        case .cancelled: return Phrase(.boardCancelled)
        // Only a clock that is not a number: the dash the board uses for "not shown".
        case .unknown: return Phrase(.boardPlatformNotShown)
        }
    }

    /// Where it stops, as drawn: "Platform 4" or "Stop M", or "-" until it is shown.
    public var platformPhrase: Phrase {
        platform.map { pointKind.phrase($0.value) } ?? pointKind.notShown
    }

    /// One full VoiceOver label: time, destination and direction, platform,
    /// status, source (S3 acceptance 4), from the spoken copy; with the
    /// calling points when the row is open. With no status (TfL) the
    /// countdown is read in its place.
    public func spokenLabel(now: Date, source: Phrase, expanded: Bool = false) -> String {
        let label = Phrase(.boardRowSpoken, [
            "time": .text(BoardFormat.clock(scheduled.value)),
            "destination": .text(destination.value),
            "direction": .text(direction?.spoken() ?? ""),
            "platform": .phrase(platformChange ?? platformPhrase),
            "status": .phrase(status ?? countdown(now: now)),
            "source": .phrase(source),
        ]).text(.spoken)
        guard expanded, !callingPoints.isEmpty else { return label }
        let stops = Phrase(.boardCallingAt, text: ["stops": callingPoints.map(\.name.value).joined(separator: ", ")])
        return label + ". " + stops.text(.spoken)
    }
}

public struct PlatformGroupModel: Sendable, Equatable, Identifiable {
    public var id: String { platform.value }
    public let platform: Sourced<String>
    /// "Platform 2 · next: Luton", "Stop M · next: North Greenwich".
    public let heading: Phrase
    /// The next one's direction, drawn after `heading` (sign regular, heading italic with its arrow).
    public let direction: TripDirectionModel?
    public let rows: [BoardRowModel]

    /// The heading and the direction as VoiceOver reads them.
    public func spoken() -> String {
        [heading.text(.spoken), direction?.spoken()].compactMap { $0 }.joined(separator: ", ")
    }
}

/// How fresh what is on screen is (data-honesty rule 4).
public enum BoardFreshness: Sendable, Equatable {
    case live(fetchedAt: Date)
    case stale(fetchedAt: Date)
    case offline(since: Date)
    case none
}

public enum BoardContent: Sendable, Equatable {
    case loading
    case rows([BoardRowModel])
    case empty(Phrase)
    case failed(Phrase)
}

public struct BoardModel: Sendable, Equatable {
    public let station: Sourced<String>
    public let tabs: [BoardTab]
    public let selectedTab: BoardTab
    public let filters: [BoardFilter]
    public let selectedFilter: BoardFilter
    public let content: BoardContent
    /// Rows grouped by platform (Platforms tab).
    public let platformGroups: [PlatformGroupModel]
    public let messages: [Sourced<String>]
    public let freshness: BoardFreshness
    /// "National Rail" or "TfL".
    public let provider: Phrase
    /// The footer hint; nil unless there are departures to tap (P1-C-5: never "Tap a train" over an empty or refused board).
    public let hint: Phrase?
    /// The row whose calling points are open.
    public let expandedRowID: String?
    /// Platforms, stops or both, from every row the board holds (not only the filtered ones).
    public let points: BoardPoints
    /// Every row is a bus (a bus stop): the header shows a bus, the hint speaks of a bus and its stop. A hub, a station
    /// with a rail replacement bus, or a board with no rows yet keeps the train.
    public let servesOnlyBuses: Bool
    /// The header's glyph (Change 133): the same rule as a find-a-board row, from the modes of every row the board holds
    /// (the leading mode of a hub; a bus only when every row is a bus). A board with no recognisable row keeps the
    /// train at a National Rail station or one with replacement buses, and shows the neutral pin otherwise.
    public let headerGlyph: StationGlyph
    /// What each platform or stop value names, from the first row on it ("M" → stop letter), for the chips.
    let pointKinds: [String: BoardingPointKind]
    /// Change 227: the service notices for the lines at this stop that affect the rider (the store fills them; the
    /// Chassis draws them above every template's board).
    public var notices: [ShownNotice] = []
    /// When the board's last good answer arrived (the fetch, not the data's own time): what "Live" is bounded against at
    /// render (R235). nil when there is no board.
    public var lastFetchedAt: Date?

    /// The tab's words: the Platforms tab reads "Stops" at a bus stop and "Platforms & stops" at a hub.
    public func tabPhrase(_ tab: BoardTab) -> Phrase {
        switch tab {
        case .departures: Phrase(.boardTabDepartures)
        case .arrivals: Phrase(.boardTabArrivals)
        case .platforms:
            switch points {
            case .platforms: Phrase(.boardTabPlatforms)
            case .stops: Phrase(.boardTabStops)
            case .platformsAndStops: Phrase(.boardTabPlatformsAndStops)
            }
        }
    }

    /// The heading over the column of platforms or stops ("Plat", "Stop", "Plat/Stop").
    public var pointColumnPhrase: Phrase {
        switch points {
        case .platforms: Phrase(.boardColumnPlatform)
        case .stops: Phrase(.boardColumnStop)
        case .platformsAndStops: Phrase(.boardColumnPlatformOrStop)
        }
    }

    /// A chip's words: copy for All and for a platform or stop ("Platform 2", "Stop M"); the operator's own name
    /// (from the board's rows) for an operator.
    public func filterText(_ f: BoardFilter, _ variant: CopyVariant = .full) -> String {
        switch f {
        case .all: Phrase(servesOnlyBuses ? .boardFilterAllBuses : .boardFilterAll).text(variant)
        case .platform(let p): (pointKinds[p] ?? .platform).phrase(p).text(variant)
        case .operatorName(let o): o
        }
    }

    /// The freshness as drawn at `now` (R235): the model is built once per state, so "Live" is bounded here, when it is
    /// drawn. A board whose last good answer arrived more than `liveRenderBound` ago is stale, never "Live": a paused feed
    /// (scene inactive, a stalled loop) with the board still on screen read "Live · TfL · 3 min ago". The feed polls every
    /// 10 s (30 s backing off), so a minute is two missed polls at the slowest. The age shown is still the data's own.
    public func drawnFreshness(now: Date) -> BoardFreshness {
        if case .live(let at) = freshness, let fetched = lastFetchedAt, now.timeIntervalSince(fetched) > Self.liveRenderBound {
            return .stale(fetchedAt: at)
        }
        return freshness
    }

    /// How long after its last good answer a board may still be drawn as live (R235).
    public static let liveRenderBound: TimeInterval = 60

    /// "Live · TfL · 30 s ago" while live: the age of the data (as of the last good answer), counted against `now` (the
    /// Chassis ticks it). Never the clock: "Live · TfL · 17:37" read as fresh while the data was from 17:35 (R43).
    /// nil otherwise (the state line says what is wrong instead).
    public func sourceLine(now: Date) -> Phrase? {
        guard case .live(let at) = drawnFreshness(now: now) else { return nil }
        return Phrase(.boardSourceAge, ["provider": .phrase(provider), "age": .phrase(BoardFormat.age(now.timeIntervalSince(at)))])
    }

    /// "Updated 30 s", counted against `now` (the Chassis ticks it).
    public func updated(now: Date) -> Phrase? {
        switch drawnFreshness(now: now) {
        case .live(let at), .stale(let at): Phrase(.boardUpdated, ["age": .phrase(BoardFormat.age(now.timeIntervalSince(at)))])
        case .offline, .none: nil
        }
    }

    /// The state line: loading, stale with its age, offline with the time
    /// of the last good board, failed, empty. nil when live.
    public func stateLine(now: Date) -> Phrase? {
        switch (content, drawnFreshness(now: now)) {
        case (.loading, _): Phrase(.stateLoading)
        case (.failed(let p), _), (.empty(let p), _): p
        case (_, .stale(let at)): Phrase(.stateStale, ["age": .phrase(BoardFormat.age(now.timeIntervalSince(at)))])
        case (_, .offline(let since)): Phrase(.stateOffline, text: ["time": BoardFormat.clock(since)])
        default: nil
        }
    }

    public var rows: [BoardRowModel] {
        if case .rows(let r) = content { return r }
        return []
    }
}

/// London clock times and ages.
public enum BoardFormat {
    static let clockFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        f.locale = Locale(identifier: "en_GB")
        f.timeZone = Clock.london
        return f
    }()

    public static func clock(_ date: Date) -> String { clockFormatter.string(from: date) }

    /// "30 s" under a minute (in tens after the first ten), "2 min" under an hour, else "23 h" (R160: a day-old board
    /// read "1440 min").
    public static func age(_ seconds: TimeInterval) -> Phrase {
        let s = max(0, Int(safe: seconds))
        if s < 60 { return Phrase(.ageSeconds, text: ["n": String(s < 10 ? s : s / 10 * 10)]) }
        // R189: one minute and one hour are singular when spoken ("1 minute", never "1 minutes").
        if s < 3_600 { return Phrase(s / 60 == 1 ? .ageMinuteOne : .ageMinutes, text: ["n": String(s / 60)]) }
        return Phrase(s / 3_600 == 1 ? .ageHourOne : .ageHours, text: ["n": String(s / 3_600)])
    }
}
