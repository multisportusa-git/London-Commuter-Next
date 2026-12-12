import Device
import Domain
import Application
import Foundation
import CoreLocation
import WeatherKit

/// Device: Apple WeatherKit behind Application's `WeatherSource` (v4 WeatherView's calls, unchanged).
public struct WeatherKitSource: WeatherSource {
    /// WeatherKit's two questions and where the last answer is kept (the seam for `AppDeviceTests`: WeatherKit's own
    /// answers cannot be made, so what is read of them is named below).
    let weather: @Sendable (CLLocation) async throws -> WeatherAnswer
    let attribution: @Sendable () async throws -> any WeatherMarks
    let savedURL: URL?

    public init() {
        self.init(weather: {
            let w = try await WeatherService.shared.weather(for: $0)
            return WeatherAnswer(current: w.currentWeather, hours: w.hourlyForecast.forecast, days: w.dailyForecast.forecast)
        }, attribution: { try await WeatherService.shared.attribution }, savedURL: Self.savedURL)
    }

    init(weather: @escaping @Sendable (CLLocation) async throws -> WeatherAnswer,
         attribution: @escaping @Sendable () async throws -> any WeatherMarks, savedURL: URL?) {
        self.weather = weather; self.attribution = attribution; self.savedURL = savedURL
    }

    public func report(at place: Coordinate) async throws -> WeatherReport {
        let w = try await weather(CLLocation(latitude: place.latitude, longitude: place.longitude))
        let c = w.current
        return WeatherReport(
            symbol: c.symbolName, celsius: c.temperature.converted(to: .celsius).value,
            apparentCelsius: c.apparentTemperature.converted(to: .celsius).value, condition: c.condition.description,
            hours: w.hours.map {
                .init(date: $0.date, symbol: $0.symbolName, celsius: $0.temperature.converted(to: .celsius).value,
                      chance: $0.precipitationChance, condition: $0.condition.description)
            },
            days: w.days.map {
                .init(date: $0.date, symbol: $0.symbolName, lowCelsius: $0.lowTemperature.converted(to: .celsius).value,
                      highCelsius: $0.highTemperature.converted(to: .celsius).value, chance: $0.precipitationChance)
            })
    }

    public func credit() async -> WeatherCredit? {
        guard let a = try? await attribution() else { return nil }
        return WeatherCredit(markLight: a.combinedMarkLightURL, markDark: a.combinedMarkDarkURL, legalPage: a.legalPageURL)
    }

    private static var savedURL: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?.appendingPathComponent("weather-last.json")
    }

    public func lastSaved() -> SavedWeather? {
        guard let url = savedURL, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(SavedWeather.self, from: data)
    }

    public func save(_ saved: SavedWeather) {
        guard let url = savedURL else { return }
        Task.detached(priority: .utility) {
            if let data = try? JSONEncoder().encode(saved) { try? data.write(to: url, options: .atomic) }
        }
    }
}

/// The parts of WeatherKit's answer the app reads.
struct WeatherAnswer {
    let current: any CurrentReading, hours: [any HourReading], days: [any DayReading]
}
protocol CurrentReading {
    var symbolName: String { get }
    var temperature: Measurement<UnitTemperature> { get }
    var apparentTemperature: Measurement<UnitTemperature> { get }
    var condition: WeatherCondition { get }
}
protocol HourReading {
    var date: Date { get }
    var symbolName: String { get }
    var temperature: Measurement<UnitTemperature> { get }
    var precipitationChance: Double { get }
    var condition: WeatherCondition { get }
}
protocol DayReading {
    var date: Date { get }
    var symbolName: String { get }
    var lowTemperature: Measurement<UnitTemperature> { get }
    var highTemperature: Measurement<UnitTemperature> { get }
    var precipitationChance: Double { get }
}
protocol WeatherMarks {
    var combinedMarkLightURL: URL { get }
    var combinedMarkDarkURL: URL { get }
    var legalPageURL: URL { get }
}
extension CurrentWeather: CurrentReading {}
extension HourWeather: HourReading {}
extension DayWeather: DayReading {}
extension WeatherAttribution: WeatherMarks {}
