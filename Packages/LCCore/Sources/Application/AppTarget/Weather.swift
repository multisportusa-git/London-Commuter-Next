import Domain
import Foundation

/// T6 (v4 WeatherView / BannerWeather, split): the forecast as plain values. Device asks Apple Weather and fills it;
/// the screens draw it. Temperatures in degrees Celsius, chances 0...1, symbols are SF Symbol names.
public struct WeatherReport: Codable, Sendable, Equatable {
    public struct Hour: Codable, Sendable, Equatable {
        public let date: Date, symbol: String, celsius: Double, chance: Double, condition: String
        public init(date: Date, symbol: String, celsius: Double, chance: Double, condition: String) {
            self.date = date; self.symbol = symbol; self.celsius = celsius; self.chance = chance; self.condition = condition
        }
    }
    public struct Day: Codable, Sendable, Equatable {
        public let date: Date, symbol: String, lowCelsius: Double, highCelsius: Double, chance: Double
        public init(date: Date, symbol: String, lowCelsius: Double, highCelsius: Double, chance: Double) {
            self.date = date; self.symbol = symbol; self.lowCelsius = lowCelsius; self.highCelsius = highCelsius; self.chance = chance
        }
    }
    public let symbol: String, celsius: Double, apparentCelsius: Double, condition: String
    public let hours: [Hour], days: [Day]
    public init(symbol: String, celsius: Double, apparentCelsius: Double, condition: String, hours: [Hour], days: [Day]) {
        self.symbol = symbol; self.celsius = celsius; self.apparentCelsius = apparentCelsius; self.condition = condition
        self.hours = hours; self.days = days
    }
}

/// Apple's required Weather mark and data-sources link.
public struct WeatherCredit: Sendable, Equatable {
    public let markLight: URL, markDark: URL, legalPage: URL
    public init(markLight: URL, markDark: URL, legalPage: URL) { self.markLight = markLight; self.markDark = markDark; self.legalPage = legalPage }
}

/// The last good forecast (F6), kept by Device.
public struct SavedWeather: Codable, Sendable {
    public let savedAt: Date, latitude: Double, longitude: Double, name: String, report: WeatherReport
    public init(savedAt: Date, latitude: Double, longitude: Double, name: String, report: WeatherReport) {
        self.savedAt = savedAt; self.latitude = latitude; self.longitude = longitude; self.name = name; self.report = report
    }
}

/// The port: Device answers with Apple WeatherKit and keeps the last good forecast in Caches.
public protocol WeatherSource: Sendable {
    func report(at place: Coordinate) async throws -> WeatherReport
    func credit() async -> WeatherCredit?
    func lastSaved() -> SavedWeather?
    func save(_ saved: SavedWeather)
}

/// No weather (previews, tests, a build without WeatherKit).
public struct NoWeather: WeatherSource {
    public init() {}
    public func report(at place: Coordinate) async throws -> WeatherReport { throw URLError(.notConnectedToInternet) }
    public func credit() async -> WeatherCredit? { nil }
    public func lastSaved() -> SavedWeather? { nil }
    public func save(_ saved: SavedWeather) {}
}
