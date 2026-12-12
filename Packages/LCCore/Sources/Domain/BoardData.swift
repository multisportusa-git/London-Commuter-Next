import Foundation

// A board as the app holds it between polls (S3.1, moved to Core in S3.2 so
// the screen model can be built from it).

/// A platform that changed between two polls of the same train (matched by
/// `serviceId`). Derived in the app: the broker only ever sees one board.
public struct PlatformChange: Sendable, Equatable {
    public init(from: String, to: String, seenAt: Date) {
        self.from = from
        self.to = to
        self.seenAt = seenAt
    }

    public let from: String
    public let to: String
    /// When the change was first seen (labelled as seen live).
    public let seenAt: Date
}

/// One successful board fetch.
public struct BoardData: Sendable, Equatable {
    public init(board: BoardWire, source: Source, fetchedAt: Date, platformChanges: [String: PlatformChange],
                lastExpected: [String: Date] = [:], steadyExpected: [String: Date] = [:],
                lastPlatform: [String: String] = [:]) {
        self.board = board
        self.source = source
        self.fetchedAt = fetchedAt
        self.platformChanges = platformChanges
        self.lastExpected = lastExpected
        self.steadyExpected = steadyExpected
        self.lastPlatform = lastPlatform
    }

    public let board: BoardWire
    /// Live TfL or live National Rail.
    public let source: Source
    /// When the provider fetched it (the "Updated 30 s" age counts from
    /// here; a cached answer keeps its original time).
    public let fetchedAt: Date
    /// Platform changes seen on this board, by `serviceId`, kept for as
    /// long as the train is on the board.
    public let platformChanges: [String: PlatformChange]
    /// The last real estimate seen for each service still on the board (`ExpectedMemory`), so a train that
    /// turns "Delayed" with no estimate can say what it last expected (R22).
    public let lastExpected: [String: Date]
    /// The time to show for each service with a key (`SteadyBoard`, R12): the live estimate, held steady against
    /// the clock's resolution so a time can't flip a minute back and forth between polls.
    public let steadyExpected: [String: Date]
    /// R27 (Change 215): the last platform each train still on the board was announced at, by `serviceId`. Darwin can
    /// blank a platform for a poll or two; a change is measured against this, not against the last board, so
    /// "4, blank, 5" is a change from 4.
    public let lastPlatform: [String: String]
    /// R241: how far the broker's clock is ahead of the phone's, in seconds (`ClockOffset`); 0 when unknown or within noise.
    public var clockOffset: TimeInterval = 0
    /// R241: the phone's clock is past `ClockOffset.limit` from the broker's: no offset can be trusted, so row countdowns say so.
    public var clockUnknown: Bool = false
}

extension BoardData {
    /// The same data with the board's rows replaced (a filter of them); times, memories and clock state kept.
    public func replacing(rows: [BoardRowWire]) -> BoardData {
        var copy = BoardData(board: board.replacing(rows: rows), source: source, fetchedAt: fetchedAt, platformChanges: platformChanges,
                             lastExpected: lastExpected, steadyExpected: steadyExpected, lastPlatform: lastPlatform)
        copy.clockOffset = clockOffset
        copy.clockUnknown = clockUnknown
        return copy
    }

    /// When the board's data is from (R43, Change 177): the board's own time (`generatedAt`, the broker's oldest TfL
    /// prediction timestamp or Darwin's time) when it is older than the fetch, else the fetch. A fetch at 17:37 of TfL
    /// data from 17:35:40 is data from 17:35:40: the header's age and the row's "Due, checking" count from here. A board
    /// time after the fetch (two clocks a few seconds apart) or one that cannot be read never makes the data look newer
    /// than the fetch.
    ///
    /// R160 (Change 190): a board time more than a day before the fetch is a placeholder (1970, year 1), not a time
    /// the data is from: unreadable, so the fetch ("Live · TfL · 29866597 min ago" was the result).
    public var dataAsOf: Date {
        guard let raw = DepartureFormatting.date(fromISO8601: board.generatedAt), raw.isFiniteInstant else { return fetchedAt }
        // R241: the board's time is on the broker's clock; the fetch time on the phone's. Both on the phone's.
        let generated = raw.addingTimeInterval(-clockOffset)
        guard generated.isFiniteInstant, fetchedAt.timeIntervalSince(generated) <= Self.unreadableBefore else { return fetchedAt }
        return min(generated, fetchedAt)
    }

    /// A board time older than this before the fetch is a placeholder, not a time (R160).
    public static let unreadableBefore: TimeInterval = 24 * 60 * 60

    /// R160 (Change 190): data already older than this when it was fetched is stale, never "Live": the feed stopped
    /// updating while the fetches still answered. TfL's own timestamp lags the fetch by 20-72 s (measured, 14 Oct), the
    /// broker shares an answer for 15 s, and network latency and the phone's clock being a few seconds off TfL's add a
    /// little, so a healthy hub is up to about 90 s old at the fetch; 120 s is past that.
    public static let staleAtFetchAfter: TimeInterval = 120
    /// Once stale by age, a board is live again only when its data is at most this old at the fetch, so a hub hovering
    /// near 120 s doesn't flip "Live" and stale every poll (review of Change 190).
    public static let liveAgainAtFetch: TimeInterval = 100

    /// How old the data was when it arrived.
    public var ageAtFetch: TimeInterval { fetchedAt.timeIntervalSince(dataAsOf) }

    /// The data was already stale when it arrived (R160), with no memory of the last board.
    public var wasStaleAtFetch: Bool { ageAtFetch > Self.staleAtFetchAfter }

    /// The same, with hysteresis: a board that was stale by age stays stale until its data is at most 100 s old at the
    /// fetch; one that was live goes stale above 120 s.
    public func isStaleAtFetch(afterStale wasStale: Bool) -> Bool {
        wasStale ? ageAtFetch > Self.liveAgainAtFetch : wasStaleAtFetch
    }
}

// MARK: Watch board model (AR7)

extension BoardData {
    /// The board as the Watch app draws it today (`[Departure]` in the
    /// application context). The Watch keeps its own screen; the phone
    /// sends it the rows of the same feed the board shows, so the Watch
    /// costs no request of its own.
    public var watchDepartures: [Departure] {
        board.rows.map(\.watchDeparture)
    }
}

extension BoardRowWire {
    /// The row as a `Departure`: what the Watch is sent, and what opening a row on the board hands to the tracker.
    public var departure: Departure { makeDeparture(direction: Placeholder.direction(direction) ?? "") }

    private func makeDeparture(direction: String) -> Departure {
        Departure(
            line: line, mode: mode, platform: PlatformFormatting.announced(platform),
            direction: direction, destination: Placeholder.destination(destination) ?? "",
            expectedAt: expectedAt.isEmpty ? scheduledAt : expectedAt, scheduledAt: scheduledAt,
            secondsToArrive: secondsToArrive, operatorName: Placeholder.clean(operatorName), status: Placeholder.clean(status),
            currentLocation: Placeholder.clean(currentLocation), vehicleId: Placeholder.vehicleID(vehicleId),
            serviceId: Placeholder.clean(serviceId))
    }
}

extension BoardRowWire {
    /// R239: the row as the Watch is sent it: `departure`, with the direction the board shows (`shownDirection`): the sign
    /// word, or a bus stop flag's "towards ...", alone; with neither, the bound the broker worked out ("NB"). The row
    /// opened on the phone keeps `departure` (its direction is signage the trip reads as such).
    public var watchDeparture: Departure {
        let shown = shownDirection(destination: shownDestination)
        let text = shown?.sign ?? shown?.flag.map { "towards \($0)" }
            ?? (shown?.showsComputedHeading == true ? shown?.heading?.boundAbbreviation : nil) ?? ""
        return makeDeparture(direction: text)
    }
}

extension CompassPoint8 {
    /// "NB" ... "NWB" (the board's italic bound, as plain text for a surface that cannot style it); nil for unknown.
    public var boundAbbreviation: String? {
        switch self {
        case .n: "NB"
        case .ne: "NEB"
        case .e: "EB"
        case .se: "SEB"
        case .s: "SB"
        case .sw: "SWB"
        case .w: "WB"
        case .nw: "NWB"
        case .unknown: nil
        }
    }
}
