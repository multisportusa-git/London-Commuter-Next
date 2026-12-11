import Domain
import Foundation
import Observation

/// Q1 (v4 BannerWeather, moved): the header banner's weather ("14°" and its symbol) for the phone's fix, else the saved
/// Home, else nothing. When to fetch and when a reading is too old are `BannerWeatherPolicy`; Device's `WeatherSource`
/// answers (Apple WeatherKit). The temperature is formatted by the screen.
@Observable
@MainActor
public final class BannerWeather {
    public private(set) var celsius: Double?
    public private(set) var symbol: String?
    public private(set) var readAt: Date?
    private var lastAttempt: Date?
    private var lastFailed = false
    private var lastPlace: String?

    @ObservationIgnored private let source: any WeatherSource
    @ObservationIgnored private let now: () -> Date

    public init(source: any WeatherSource, now: @escaping () -> Date) { self.source = source; self.now = now }

    public var shownCelsius: Double? { BannerWeatherPolicy.isShowable(readAt: readAt, now: now()) ? celsius : nil }
    public var shownSymbol: String? { BannerWeatherPolicy.isShowable(readAt: readAt, now: now()) ? symbol : nil }

    public func refresh(home: Station?, location: LocationFix?) async {
        let target: Coordinate?
        if let location { target = location.coordinate }
        else if let c = home?.coordinate { target = Coordinate(latitude: c.latitude, longitude: c.longitude) }
        else { target = nil }
        guard let target else { return }
        let place = BannerWeatherPolicy.placeKey(latitude: target.latitude, longitude: target.longitude)
        guard BannerWeatherPolicy.shouldRefresh(lastAttempt: lastAttempt, lastAttemptFailed: lastFailed,
                                                placeChanged: place != lastPlace, now: now()) else { return }
        lastAttempt = now()
        lastPlace = place
        guard let report = try? await source.report(at: target) else { lastFailed = true; return }
        lastFailed = false
        celsius = report.celsius
        symbol = report.symbol
        readAt = now()
    }
}
