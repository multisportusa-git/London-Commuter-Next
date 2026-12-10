import Foundation

// Shared formatting helpers for the board-style views (Phase 4). The
// broker returns `expectedAt` as a raw ISO-8601 string and no
// scheduled/delay field (see Models.swift, BrokerClient.swift) — there
// is no "4 MIN LATE"-style signal to show, only a time and a countdown.
// ContentView's own DepartureRow (the App/Night board) also uses
// `clockTime(fromISO8601:)` now, for the same "HH:mm" rendering as the
// other three board styles (previously it showed the raw ISO string —
// tracked as a known polish gap in STATUS.md, fixed on JB's request).
public enum DepartureFormatting: Sendable {
    // ISO8601DateFormatter is thread-safe for parsing (Apple docs); not marked Sendable.
    nonisolated(unsafe) private static let isoWithFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    // ISO8601DateFormatter is thread-safe for parsing (Apple docs); not marked Sendable.
    nonisolated(unsafe) private static let isoPlain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static let clock: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        f.locale = Locale(identifier: "en_GB")
        f.timeZone = TimeZone(identifier: "Europe/London") ?? .gmt   // trial COA B: London time, not the phone's zone
        return f
    }()

    /// London's calendar, for times that arrive with no UTC offset.
    private static let london: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/London") ?? .gmt
        return c
    }()

    /// Parses a broker time: ISO-8601 with an offset or `Z`, or a London
    /// local time with no offset ("2026-10-14T08:13:00": the TfL planner for
    /// older contract levels, and Darwin times the broker could not
    /// re-encode). Total: a local time inside a clock change still resolves,
    /// so a row is never dropped for falling on 25 Oct or 28 Mar. The
    /// repeated hour is read as the instant nearest now (R209/R251, the
    /// broker's rule in internal/londontime).

    /// Parses a broker time with no wall-clock read (trial COA B): a London local time in the repeated hour of 25 Oct
    /// reads as the earlier pass. Code that knows "now" uses `date(fromISO8601:near:)` for the nearest pass.
    public static func date(fromISO8601 iso: String) -> Date? {
        date(fromISO8601: iso, near: .distantPast)
    }

    /// `date(fromISO8601:)` with the repeated hour of 25 Oct (01:00-01:59
    /// happens twice) read as the instant nearest `reference`, the earlier on
    /// a tie. The skipped hour of 28 Mar (it never happens) resolves to just
    /// after it, as before.
    public static func date(fromISO8601 iso: String, near reference: Date) -> Date? {
        isoWithFraction.date(from: iso) ?? isoPlain.date(from: iso) ?? londonLocal(iso, near: reference)
    }

    /// `yyyy-MM-dd'T'HH:mm[:ss[.fff]]` read as Europe/London time.
    private static func londonLocal(_ iso: String, near reference: Date) -> Date? {
        let halves = iso.split(separator: "T", maxSplits: 1, omittingEmptySubsequences: false)
        guard halves.count == 2 else { return nil }
        let day = halves[0].split(separator: "-", omittingEmptySubsequences: false).map { Int($0) }
        let clock = halves[1].split(separator: ":", omittingEmptySubsequences: false)
        guard day.count == 3, clock.count == 2 || clock.count == 3,
              let y = day[0], let mo = day[1], let d = day[2],
              let h = Int(clock[0]), let mi = Int(clock[1]) else { return nil }
        // Seconds may carry a fraction ("00.000"); the fraction is not kept.
        let seconds = clock.count == 3 ? clock[2].split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false) : ["0"]
        guard let s = Int(seconds[0]), seconds.count == 1 || seconds[1].allSatisfy(\.isNumber),
              (1...12).contains(mo), (1...31).contains(d), (0...23).contains(h), (0...59).contains(mi), (0...59).contains(s),
              (1...9999).contains(y) else { return nil }
        let wall = DateComponents(year: y, month: mo, day: d, hour: h, minute: mi, second: s)
        guard let first = london.date(from: wall) else { return nil }
        // The instants an hour either side that show the same wall clock: two only in the repeated hour.
        let fields: Set<Calendar.Component> = [.year, .month, .day, .hour, .minute, .second]
        let readings = [first.addingTimeInterval(-3600), first, first.addingTimeInterval(3600)].filter {
            let c = london.dateComponents(fields, from: $0)
            return c.year == y && c.month == mo && c.day == d && c.hour == h && c.minute == mi && c.second == s
        }
        // None in the skipped hour: Calendar's own answer, just after it.
        return readings.min { abs($0.timeIntervalSince(reference)) < abs($1.timeIntervalSince(reference)) } ?? first
    }

    /// Formats a broker time as a local "HH:mm" clock time. Falls back to
    /// the raw string if it can't be parsed, rather than showing nothing.
    public static func clockTime(fromISO8601 iso: String) -> String {
        // Shown in London time (see `clock`), a repeated-hour time reads the same whichever pass the parser picks,
        // so the reference instant cannot change the text (trial COA B: no wall-clock read here).
        if let date = isoWithFraction.date(from: iso) ?? isoPlain.date(from: iso) ?? londonLocal(iso, near: Date(timeIntervalSince1970: 0)) {
            return clock.string(from: date)
        }
        return iso
    }


    /// Formats a `Date` directly as local "HH:mm" (Apple Maps
    /// integration, build 8 — CountdownView's "leave by" row computes a
    /// `Date` from MKDirections' ETA, not a broker ISO-8601 string, so
    /// routing it through the ISO formatter above would be both
    /// roundabout and fragile).
    public static func clockTime(from date: Date) -> String {
        clock.string(from: date)
    }

    /// "DUE" under a minute, otherwise a rounded minutes countdown —
    /// the only urgency signal the broker actually gives us.
    public static func minutesLabel(secondsToArrive: Int) -> String {
        if secondsToArrive < 60 { return "DUE" }
        return "\(secondsToArrive / 60)M"
    }
}
