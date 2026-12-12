import Foundation

/// Q1: when the header banner's weather is fetched again and when it is too old to show. The banner keeps the last good
/// reading (CLAUDE.md robustness), but never as if current: past `staleAfter` it is hidden (the banner says "not available").
public enum BannerWeatherPolicy {
    /// Between two fetches (a fresh one is also allowed at once when the place moved).
    public static let refreshEvery: TimeInterval = 20 * 60
    /// After a failed fetch, try again sooner than the normal interval.
    public static let retryAfterFailure: TimeInterval = 2 * 60
    /// A reading older than this is not shown.
    public static let staleAfter: TimeInterval = 60 * 60

    public static func shouldRefresh(lastAttempt: Date?, lastAttemptFailed: Bool, placeChanged: Bool, now: Date) -> Bool {
        guard let lastAttempt else { return true }
        if placeChanged { return true }
        let wait = lastAttemptFailed ? retryAfterFailure : refreshEvery
        return now.timeIntervalSince(lastAttempt) >= wait
    }

    /// Whether the last good reading, taken at `readAt`, may still be shown at `now` (nil = no reading yet). A clock set back
    /// (a reading "from the future") is not trusted.
    public static func isShowable(readAt: Date?, now: Date) -> Bool {
        guard let readAt else { return false }
        let age = now.timeIntervalSince(readAt)
        return age >= 0 && age <= staleAfter
    }

    /// The place the fetch is keyed on: the fix rounded to 0.05 degrees (~5 km), so walking about does not refetch but a
    /// move across London does.
    public static func placeKey(latitude: Double, longitude: Double) -> String {
        func r(_ v: Double) -> Double { (v / 0.05).rounded() * 0.05 }
        return String(format: "%.2f,%.2f", r(latitude), r(longitude))
    }
}
