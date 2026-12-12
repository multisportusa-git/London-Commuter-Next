import Foundation
import Testing
@testable import Domain

@Suite("Weather refresh (F6)")
struct WeatherRefreshTests {
    @Test func retriesBackOffToEveryTwoMinutes() {
        #expect(WeatherRefresh.retryDelay(afterFailures: 0) == 0)
        #expect([1, 2, 3, 4, 5, 9].map { WeatherRefresh.retryDelay(afterFailures: $0) } == [15, 30, 60, 120, 120, 120])
    }

    @Test func aRefusalIsToldApartAndRetriedSlowly() {
        #expect(WeatherRefresh.isRefusal("invalidAuthorization(<NSHTTPURLResponse> { Status Code: 401 })"))
        #expect(WeatherRefresh.isRefusal("WeatherDaemon.WDSJWTAuthenticatorServiceListener.Errors"))
        #expect(!WeatherRefresh.isRefusal("Error Domain=NSURLErrorDomain Code=-1009 \"The Internet connection appears to be offline.\""))
        #expect(WeatherRefresh.retryDelay(afterFailures: 1, refused: true) == 600)
    }

    @Test func theLastForecastIsShownForTwelveHours() {
        let now = Date(timeIntervalSince1970: 1_792_000_000)
        #expect(WeatherRefresh.isUsable(savedAt: now.addingTimeInterval(-60), now: now))
        #expect(WeatherRefresh.isUsable(savedAt: now.addingTimeInterval(-11 * 3600), now: now))
        #expect(!WeatherRefresh.isUsable(savedAt: now.addingTimeInterval(-13 * 3600), now: now))
        #expect(!WeatherRefresh.isUsable(savedAt: now.addingTimeInterval(3600), now: now), "a clock set back does not keep it for ever")
    }
}
