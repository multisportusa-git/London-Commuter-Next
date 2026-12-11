import Foundation

/// The app's one source of "now" and of London wall-clock maths (spec 1.3, S2).
///
/// Every commute rule is a London rule (the 03:00 morning switch, the
/// commute windows, the planned day), whatever zone the phone is in, so
/// the calendar here is always Gregorian in Europe/London. The two DST
/// Sundays are the cases that matter: on 25 Oct 2026 01:00-01:59 happens
/// twice, on 28 Mar 2027 it never happens (tests: ClockTests).
public struct Clock: Sendable {
    public static let london = TimeZone(identifier: "Europe/London") ?? .gmt

    public static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = london
        c.locale = Locale(identifier: "en_GB")
        return c
    }()

    /// A date formatter with nothing left to the machine: its format, locale and zone are given (London by default).
    /// This file is the only place in the core that makes a formatter or a `Calendar`: a new one starts with the
    /// phone's zone and locale, so the layer check refuses the names everywhere else (scoped_exceptions.txt). Never inlined, so that a Release
    /// build keeps the making here too.
    @inline(never) public static func formatter(_ format: String, locale: String = "en_GB", timeZone: TimeZone = london) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: locale)
        f.timeZone = timeZone
        f.dateFormat = format
        return f
    }
    /// An ISO-8601 formatter (GMT, "2026-10-14T07:13:00Z"), with or without fractions of a second.
    @inline(never) public static func iso8601(fraction: Bool = false) -> ISO8601DateFormatter {
        let f = ISO8601DateFormatter()
        f.formatOptions = fraction ? [.withInternetDateTime, .withFractionalSeconds] : [.withInternetDateTime]
        return f
    }

    private let fixed: Date?
    private let hourOverride: Int?
    /// Where "now" comes from when not pinned: Device's wall clock (trial COA B: Domain never reads it).
    private let source: @Sendable () -> Date

    /// `fixed` pins the instant (`-now`); `hourOverride` moves today's
    /// time to that London hour (`-qaHour`, direction checks at any time).
    public init(fixed: Date, hourOverride: Int? = nil) {
        self.fixed = fixed
        self.hourOverride = hourOverride
        self.source = { fixed }
    }
    /// A clock that asks `source` (Device's wall clock) for now.
    public init(hourOverride: Int? = nil, source: @escaping @Sendable () -> Date) {
        self.fixed = nil
        self.hourOverride = hourOverride
        self.source = source
    }

    /// DEBUG only. `date(bySettingHour:)` jumps forward on the spring-forward Sunday.
    public func now() -> Date {
        let base = fixed ?? source()
        guard let hourOverride else { return base }
        return Clock.calendar.date(bySettingHour: hourOverride, minute: 0, second: 0, of: base) ?? base
    }

    // MARK: London wall clock

    /// London hour of day, 0-23.
    public static func hour(of date: Date) -> Int {
        calendar.component(.hour, from: date)
    }

    /// Minutes since London midnight on the clock face (01:30 is 90 on
    /// both passes through the repeated hour).
    public static func minuteOfDay(_ date: Date) -> Int {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    /// The instant a London clock reads `minuteOfDay` on `day`'s date. In
    /// the repeated hour that is the first pass (BST); in the skipped hour,
    /// the next time that exists (01:30 on 28 Mar 2027 is 02:30 BST).
    public static func date(minuteOfDay: Int, on day: Date) -> Date? {
        // From components, not `date(bySettingHour:)`: that one snaps a
        // missing 01:30 to 02:00 whatever the matching policy.
        var c = calendar.dateComponents([.year, .month, .day], from: day)
        c.hour = minuteOfDay / 60
        c.minute = minuteOfDay % 60
        return calendar.date(from: c)
    }

    /// "yyyyMMdd" of the London date (planner requests and cache keys).
    public static func dayString(_ date: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d%02d%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Whether `date`'s London clock time falls inside a commute window
    /// (minutes of day, start <= end: Route Setup cannot express a window
    /// that wraps past midnight).
    public static func isWithin(window start: Int, _ end: Int, at date: Date) -> Bool {
        let m = minuteOfDay(date)
        return m >= start && m <= end
    }

    /// The day a commute window refers to (tomorrow once today's has
    /// passed) and the first minute of it still ahead, rounded down to ten
    /// minutes inside the window so a planner key changes at most every
    /// ten minutes.
    public static func plannedWindow(now: Date, start: Int, end: Int) -> (day: Date, startMinute: Int, isToday: Bool) {
        let nowMinute = minuteOfDay(now)
        if nowMinute > end {
            return (calendar.date(byAdding: .day, value: 1, to: now) ?? now, start, false)
        }
        return (now, max(start, nowMinute / 10 * 10), true)
    }
}
