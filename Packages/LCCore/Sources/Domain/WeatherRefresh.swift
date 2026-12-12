import Foundation

/// F6 (13 Oct field test): one failed WeatherKit call left the Weather tab on
/// "Weather isn't available" with no cache and no retry. The tab now keeps
/// the last good forecast and tries again by itself; this is the rule it
/// follows. (On 14 Oct the same screen at home showed the cause on 13 Oct
/// was likely not the tunnel: Apple answered 401, the app not authorised.)
public enum WeatherRefresh {
    /// The last good forecast is shown for up to 12 hours: its hourly and
    /// daily parts still answer "will it rain on the walk" for the hours ahead.
    public static let cacheLifetime: TimeInterval = 12 * 3600

    /// Usable when saved within `cacheLifetime` (and not stamped in the future).
    public static func isUsable(savedAt: Date, now: Date) -> Bool {
        let age = now.timeIntervalSince(savedAt)
        return age > -300 && age < cacheLifetime
    }

    /// The wait before the next automatic try after `failures` failed calls
    /// in a row: 15 s, 30 s, 60 s, then every 2 minutes. WeatherKit calls are
    /// metered, and the tab only retries while it is on screen.
    /// When Apple refused the app (`refused`), every 10 minutes: retrying
    /// sooner cannot help until WeatherKit is switched on for the App ID.
    public static func retryDelay(afterFailures failures: Int, refused: Bool = false) -> TimeInterval {
        guard failures > 0 else { return 0 }
        return refused ? 600 : min(120, 15 * pow(2, Double(failures - 1)))
    }

    /// Apple refusing the app's WeatherKit token, as opposed to no answer:
    /// HTTP 401 `invalidAuthorization` (JB's iPhone, 14 Oct 2026) or the
    /// older `WDSJWTAuthenticator` error.
    public static func isRefusal(_ error: String) -> Bool {
        error.contains("invalidAuthorization") || error.contains("WDSJWTAuthenticator") || error.contains("Status Code: 401")
    }
}
