import Foundation

// Change 200 (R224, R225): what the Watch and its complication show, in one place the phone's rules reach.
//
// R224. The Watch read raw `Departure` fields and never `status`, so a Cancelled train, and a "Delayed" train with no
//       estimate (the phone sends its timetable time as `expectedAt`), were drawn as ordinary departures at their
//       timetable time, and the delayed one was dropped a minute later while it was still to come. The broker clamps a
//       past time to `secondsToArrive` 0, so the complication's `min(secondsToArrive)` picked exactly those rows over
//       the real next train.
// R225. The complication stored one departure and measured staleness from the Watch's own save time. Every Watch app
//       open re-applies the phone's last context and saved again, so hours-old data showed at full strength, and a
//       train that had left stayed "next" for 20 minutes after each save.
//
// The Watch and the complication link CommuterWatchKit (Core + Copy), so both read these rules; the timing itself is
// `DepartureTiming` (R21, R22), the phone's.
public enum WatchBoard {
    /// Data older than this is still shown (the last good answer beats a blank face), with its age.
    public static let staleAfter: TimeInterval = 20 * 60
    /// How many upcoming departures the complication keeps, so it can move on when the first one leaves.
    public static let complicationLimit = 4

    /// One board row as the Watch draws it.
    public struct Row: Identifiable, Sendable {
        public let departure: Departure
        public let timing: DepartureTiming
        public var id: String { departure.id }

        /// "Cancelled" or "Delayed" (late with no estimate), drawn in place of a clock time; nil for a row with a time.
        public var statusWord: String? {
            switch timing {
            case .cancelled: return "Cancelled"
            case .delayed: return "Delayed"
            case .due, .left, .unknown: return nil
            }
        }

        /// What goes in the time slot: the status word, else the clock time of the time it is counted down to (the raw
        /// string's clock time when no time could be read, as before).
        public var timeText: String {
            if let statusWord { return statusWord }
            if let target = timing.countdownTarget { return DepartureFormatting.clockTime(from: target) }
            return DepartureFormatting.clockTime(fromISO8601: departure.expectedAt)
        }
    }

    /// The Watch board: rows that have left are dropped, and each row carries the phone's timing. Ordered by the time
    /// each row is about: its countdown time, else (cancelled, delayed) its timetable time; a row with no readable time
    /// goes by the broker's countdown.
    /// - Parameter listedAt: when the phone fetched the data (the context's `sentAt`), for `DepartureTiming.resolve`.
    public static func rows(_ departures: [Departure], now: Date, listedAt: Date?) -> [Row] {
        departures.enumerated()
            .map { (index: $0.offset, row: Row(departure: $0.element, timing: $0.element.timing(now: now, listedAt: listedAt))) }
            .filter { !$0.row.timing.hasLeft }
            .sorted { (sortTime($0.row, now: now), $0.index) < (sortTime($1.row, now: now), $1.index) }
            .map(\.row)
    }

    private static func sortTime(_ row: Row, now: Date) -> Date {
        if let target = row.timing.countdownTarget { return target }
        if let scheduled = DepartureFormatting.date(fromISO8601: row.departure.scheduledAt), scheduled.isFiniteInstant {
            return scheduled
        }
        return now.addingTimeInterval(TimeInterval(max(0, row.departure.secondsToArrive)))
    }

    /// The departures the complication may show as "next", soonest first: only rows with a time to count down to,
    /// never a cancelled train, a late one with no estimate, or one with no readable time.
    public static func complicationPicks(_ departures: [Departure], now: Date, listedAt: Date?) -> [Departure] {
        timedPicks(departures, now: now, listedAt: listedAt).map(\.departure)
    }

    private static func timedPicks(_ departures: [Departure], now: Date, listedAt: Date?) -> [(at: Date, departure: Departure)] {
        let due = departures.enumerated().compactMap { item -> (index: Int, at: Date, departure: Departure)? in
            guard let at = item.element.timing(now: now, listedAt: listedAt).countdownTarget else { return nil }
            return (item.offset, at, item.element)
        }
        return due.sorted { ($0.at, $0.index) < ($1.at, $1.index) }.prefix(complicationLimit).map { ($0.at, $0.departure) }
    }

    /// What the complication stores: its picks and the age of the DATA (the phone's `sentAt`), never the time of the
    /// save. A context without a readable `sentAt` has an unknown age (nil), which reads as stale.
    public struct ComplicationPayload: Sendable {
        public let picks: [Departure]
        /// Each pick's time, index for index: its countdown target (the estimate, else the timetable), so a pick with no
        /// `expectedAt` is never stored without a time (review 1, O).
        public let times: [Date]
        public let dataAsOf: Date?
    }

    /// - Parameter sentAt: the context's `sentAt` value as WatchConnectivity delivered it (seconds since 1970).
    public static func complicationPayload(departures: [Departure], sentAt: Any?, now: Date) -> ComplicationPayload {
        let seconds = (sentAt as? TimeInterval) ?? (sentAt as? NSNumber)?.doubleValue
        let dataAsOf = seconds.flatMap { $0.isFinite ? Date(timeIntervalSince1970: $0) : nil }.flatMap { $0.isFiniteInstant ? $0 : nil }
        let picks = timedPicks(departures, now: now, listedAt: dataAsOf)
        return ComplicationPayload(picks: picks.map(\.departure), times: picks.map(\.at), dataAsOf: dataAsOf)
    }

    /// R286: what the Watch says in place of an empty board. A phone that sent trains which have all left is not "no
    /// trains from here": the data is old, and says as of when.
    public static func emptyBoardText(cached: Int, dataAsOf: Date?) -> String {
        guard cached > 0 else { return "No trains from here right now" }
        guard let dataAsOf, dataAsOf.isFiniteInstant else { return "No recent data" }
        return "No recent data (as of \(DepartureFormatting.clockTime(from: dataAsOf)))"
    }

    /// Stale: the data is older than `staleAfter`, or its age is unknown.
    public static func isStale(dataAsOf: Date?, now: Date) -> Bool {
        guard let dataAsOf, dataAsOf.isFiniteInstant, now.isFiniteInstant else { return true }
        return now.timeIntervalSince(dataAsOf) > staleAfter
    }

    /// The data's age in words for stale data: "35 min old", "3 h old", "age unknown". A phone clock ahead of the
    /// Watch's never reads as a negative age.
    public static func ageWords(dataAsOf: Date?, now: Date) -> String {
        guard let dataAsOf, dataAsOf.isFiniteInstant, now.isFiniteInstant else { return "age unknown" }
        let minutes = max(0, Int(safe: now.timeIntervalSince(dataAsOf)) / 60)
        return minutes < 120 ? "\(minutes) min old" : "\(minutes / 60) h old"
    }

    /// Which stored pick the complication shows at `date`: the first whose time has not passed by more than
    /// `DepartureTiming.leftGrace`; nil when all have gone (the face then shows no departure, never a gone one).
    public static func shownIndex(times: [Date?], at date: Date) -> Int? {
        times.firstIndex { time in
            guard let time, time.isFiniteInstant else { return false }
            return time >= date.addingTimeInterval(-DepartureTiming.leftGrace)
        }
    }

    /// When the complication's timeline should change: now, then just after each pick leaves.
    public static func entryDates(times: [Date?], now: Date) -> [Date] {
        let after = times.compactMap { time -> Date? in
            guard let time, time.isFiniteInstant else { return nil }
            let leaves = time.addingTimeInterval(DepartureTiming.leftGrace + 1)
            return leaves > now ? leaves : nil
        }
        return [now] + Set(after).sorted()
    }
}
