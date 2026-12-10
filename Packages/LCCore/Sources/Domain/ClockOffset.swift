import Foundation

/// R241: the phone's clock against the broker's (the response `Date` header).
public enum ClockOffset {
    /// A difference this small is the header's one-second resolution and the trip's latency, not a skewed clock.
    public static let noise: TimeInterval = 15
    /// A difference this large is not a clock a few minutes out: a header or a clock nobody can trust.
    public static let limit: TimeInterval = 30 * 60

    /// Seconds the broker's clock is ahead of the phone's (negative: the phone is fast); 0 within `noise`; nil when there
    /// is no reading or it is past `limit` (the caller keeps what it had).
    public static func estimate(serverDate: Date?, phoneNow: Date) -> TimeInterval? {
        guard let serverDate else { return nil }
        let raw = serverDate.timeIntervalSince(phoneNow)
        guard raw.isFinite, abs(raw) <= limit else { return nil }
        return abs(raw) <= noise ? 0 : raw
    }

    /// A readable `Date` header past `limit` from the phone's clock: a clock that cannot be corrected, as against no reading.
    public static func isPastLimit(serverDate: Date?, phoneNow: Date) -> Bool {
        guard let serverDate else { return false }
        let raw = serverDate.timeIntervalSince(phoneNow)
        return !raw.isFinite || abs(raw) > limit
    }

    /// A response's `Date` header (RFC 7231 IMF-fixdate); nil for anything else.
    public static func parse(_ header: String?) -> Date? {
        guard let header, !header.isEmpty, header.count <= 64 else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "GMT")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        return f.date(from: header)
    }
}
