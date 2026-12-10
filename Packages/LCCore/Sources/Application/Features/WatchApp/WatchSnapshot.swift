import Domain
import Foundation

// LC Next watch carry-over (PREP rehearsal, 10 Dec), from v4 LondonCommuterWatch/WatchModels.swift and the value half of
// SharedDepartureStore.swift. Values only: no WatchConnectivity, defaults or wall clock here (those are WatchDevice's).
//
// v4 kept a second copy of the journey wire shape on the Watch (`WatchJourney`, "keep the keys identical" to
// `WatchJourneyPayload`). LC Next decodes the phone's own `WatchJourneyPayload`: one type, nothing to drift.

extension WatchJourneyPayload: Identifiable {
    public var id: String { "\(departureTime)-\(arrivalTime)" }
}

/// Everything the Watch app shows, cached so it opens with the last thing the phone sent instead of an error (v4
/// Change 10). Codable keys unchanged from v4, so a v4 cache stays readable after the upgrade.
public struct WatchSnapshot: Codable, Sendable {
    public var departures: [Departure] = []
    public var stationName: String = "—"
    public var tripLabel: String? = nil
    public var tripFrom: String? = nil
    public var tripTo: String? = nil
    public var journeys: [WatchJourneyPayload] = []
    /// When the phone sent it; nil when it never has, or sent no time (age unknown, shown as stale; Change 200).
    public var sentAt: Date? = nil

    public init(departures: [Departure] = [], stationName: String = "—", tripLabel: String? = nil, tripFrom: String? = nil,
                tripTo: String? = nil, journeys: [WatchJourneyPayload] = [], sentAt: Date? = nil) {
        self.departures = departures
        self.stationName = stationName
        self.tripLabel = tripLabel
        self.tripFrom = tripFrom
        self.tripTo = tripTo
        self.journeys = journeys
        self.sentAt = sentAt
    }

    /// Nothing from the phone at all: the only case worth an error line.
    public var hasNothing: Bool { sentAt == nil && departures.isEmpty && journeys.isEmpty }

    /// Upcoming journeys only (a cached snapshot can be hours old): v4 kept those up to two minutes past.
    public func upcomingJourneys(now: Date) -> [WatchJourneyPayload] {
        let cutoff = now.addingTimeInterval(-120)
        return journeys.filter {
            guard let d = DepartureFormatting.date(fromISO8601: $0.departureTime) else { return true }
            return d >= cutoff
        }
    }
}

/// What the Watch app hands the complication through the App Group (v4 `SharedDepartureStore.Snapshot`; same JSON
/// fields, so a v4-written snapshot decodes). Change 200 (R224, R225): the next few departures with a time, and the age
/// of the DATA (`dataAsOf`, the phone's `sentAt`), not of the save.
public struct ComplicationSnapshot: Codable, Sendable, Equatable {
    /// One departure the face may show.
    public struct Item: Codable, Sendable, Equatable {
        public let line: String
        public let destination: String
        public let platform: String
        /// Raw ISO-8601 string, same wire format as the broker's `Departure.expectedAt`.
        public let expectedAt: String
        public init(line: String, destination: String, platform: String, expectedAt: String) {
            self.line = line
            self.destination = destination
            self.platform = platform
            self.expectedAt = expectedAt
        }
    }

    public let stationName: String
    /// The first departure (the fields every build wrote before Change 200; read when `upcoming` is absent).
    public let line: String
    public let destination: String
    public let platform: String
    public let expectedAt: String
    /// When the Watch wrote it (not how old the data is: see `dataAsOf`).
    public let savedAt: Date
    /// Change 200: the next departures, soonest first. nil in a snapshot written by an older build.
    public var upcoming: [Item]? = nil
    /// Change 200: when the phone sent the data. nil: age unknown, stale.
    public var dataAsOf: Date? = nil

    public init(stationName: String, line: String, destination: String, platform: String, expectedAt: String,
                savedAt: Date, upcoming: [Item]? = nil, dataAsOf: Date? = nil) {
        self.stationName = stationName
        self.line = line
        self.destination = destination
        self.platform = platform
        self.expectedAt = expectedAt
        self.savedAt = savedAt
        self.upcoming = upcoming
        self.dataAsOf = dataAsOf
    }

    /// v4 `SharedDepartureStore.save`: the first item mirrored into the pre-Change-200 fields.
    public init(stationName: String, upcoming: [Item], dataAsOf: Date?, savedAt: Date) {
        let first = upcoming.first
        self.init(stationName: stationName, line: first?.line ?? "", destination: first?.destination ?? "",
                  platform: first?.platform ?? "", expectedAt: first?.expectedAt ?? "", savedAt: savedAt,
                  upcoming: upcoming, dataAsOf: dataAsOf)
    }

    /// The departures to choose from: `upcoming`, else the single one an older build stored.
    public var items: [Item] {
        if let upcoming { return upcoming }
        return expectedAt.isEmpty ? [] : [Item(line: line, destination: destination, platform: platform, expectedAt: expectedAt)]
    }
}

/// One complication timeline entry (v4 `DepartureEntry`'s logic). The WidgetKit `TimelineEntry` conformance is added by
/// WatchDevice, so this layer stays free of WidgetKit.
public struct ComplicationEntry: Sendable, Equatable {
    public let date: Date
    public let snapshot: ComplicationSnapshot?

    public init(date: Date, snapshot: ComplicationSnapshot?) {
        self.date = date
        self.snapshot = snapshot
    }

    /// The departure shown at this entry's date (Change 200, R225): the first stored one that has not left.
    public var shown: ComplicationSnapshot.Item? {
        guard let items = snapshot?.items else { return nil }
        return WatchBoard.shownIndex(times: items.map { DepartureFormatting.date(fromISO8601: $0.expectedAt) }, at: date)
            .map { items[$0] }
    }

    /// Stale data is still shown, dimmed and with its age; the age is the DATA's (R225).
    public var isStale: Bool {
        guard let snapshot else { return false }
        return WatchBoard.isStale(dataAsOf: snapshot.dataAsOf, now: date)
    }

    public var ageWords: String { WatchBoard.ageWords(dataAsOf: snapshot?.dataAsOf, now: date) }

    public var timeText: String {
        guard let shown else { return "--:--" }
        return DepartureFormatting.clockTime(fromISO8601: shown.expectedAt)
    }

    /// The line under the time: the destination, "No train listed" when every stored one has gone, and the data's age
    /// when stale (Change 200).
    public var subtitle: String {
        let what = shown?.destination ?? "No train listed"
        return isStale ? "\(what) · \(ageWords)" : what
    }
}

/// v4 `DepartureProvider`'s rules, as plain functions of the stored snapshot and now.
public enum ComplicationTimeline {
    /// The widget gallery's placeholder (v4: Euston, Elizabeth line).
    public static func placeholder(now: Date) -> ComplicationEntry {
        let iso = ISO8601DateFormatter().string(from: now)
        return ComplicationEntry(date: now, snapshot: ComplicationSnapshot(
            stationName: "Euston", line: "Elizabeth line", destination: "Liverpool Street", platform: "3",
            expectedAt: iso, savedAt: now, dataAsOf: now))
    }

    /// One entry now, one just after each stored departure leaves, and one when the data turns stale.
    public static func entries(snapshot: ComplicationSnapshot?, now: Date) -> [ComplicationEntry] {
        let times = (snapshot?.items ?? []).map { DepartureFormatting.date(fromISO8601: $0.expectedAt) }
        var dates = WatchBoard.entryDates(times: times, now: now)
        if let asOf = snapshot?.dataAsOf, asOf.addingTimeInterval(WatchBoard.staleAfter) > now {
            dates.append(asOf.addingTimeInterval(WatchBoard.staleAfter + 1))
        }
        return Set(dates).sorted().map { ComplicationEntry(date: $0, snapshot: snapshot) }
    }

    /// The 15-minute re-check (the Watch app's reload on every phone context supersedes it).
    public static func nextCheck(now: Date) -> Date { now.addingTimeInterval(15 * 60) }
}
