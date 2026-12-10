import Device
import Domain
import Application
import Foundation
import CoreLocation
import WeatherKit

/// Device: Apple WeatherKit behind Application's `WeatherSource` (v4 WeatherView's calls, unchanged).
public struct WeatherKitSource: WeatherSource {
    public init() {}

    public func report(at place: Coordinate) async throws -> WeatherReport {
        let w = try await WeatherService.shared.weather(for: CLLocation(latitude: place.latitude, longitude: place.longitude))
        let c = w.currentWeather
        return WeatherReport(
            symbol: c.symbolName, celsius: c.temperature.converted(to: .celsius).value,
            apparentCelsius: c.apparentTemperature.converted(to: .celsius).value, condition: c.condition.description,
            hours: w.hourlyForecast.forecast.map {
                .init(date: $0.date, symbol: $0.symbolName, celsius: $0.temperature.converted(to: .celsius).value,
                      chance: $0.precipitationChance, condition: $0.condition.description)
            },
            days: w.dailyForecast.forecast.map {
                .init(date: $0.date, symbol: $0.symbolName, lowCelsius: $0.lowTemperature.converted(to: .celsius).value,
                      highCelsius: $0.highTemperature.converted(to: .celsius).value, chance: $0.precipitationChance)
            })
    }

    public func credit() async -> WeatherCredit? {
        guard let a = try? await WeatherService.shared.attribution else { return nil }
        return WeatherCredit(markLight: a.combinedMarkLightURL, markDark: a.combinedMarkDarkURL, legalPage: a.legalPageURL)
    }

    private static var savedURL: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?.appendingPathComponent("weather-last.json")
    }

    public func lastSaved() -> SavedWeather? {
        guard let url = Self.savedURL, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(SavedWeather.self, from: data)
    }

    public func save(_ saved: SavedWeather) {
        guard let url = Self.savedURL else { return }
        Task.detached(priority: .utility) {
            if let data = try? JSONEncoder().encode(saved) { try? data.write(to: url, options: .atomic) }
        }
    }
}
