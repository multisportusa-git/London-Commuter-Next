import Foundation

// Change 97 (F4): the Stations map opened empty for 4-5 s while it waited
// for a fresh GPS fix and a slow 3 km search (JB, field test 2026-10-13: "I
// went out of the screen twice to make sure it was the right screen").
// The last list is kept, with where and when it was fetched, and drawn at
// once when you are still near there; a fresh search replaces it.

public struct NearbyCache: Codable, Sendable, Equatable {
    public let lat: Double
    public let lon: Double
    public let fetchedAt: Date
    public let stations: [Station]

    public init(lat: Double, lon: Double, fetchedAt: Date, stations: [Station]) {
        self.lat = lat
        self.lon = lon
        self.fetchedAt = fetchedAt
        self.stations = stations
    }

    /// Worth drawing while the fresh search runs: under a day old, and
    /// fetched within `radius` of where you are (or, with no fix yet, of
    /// nowhere in particular: it is still the best guess).
    public func usable(near here: LocationFix?, now: Date, radius: Double = 500) -> Bool {
        guard !stations.isEmpty, now.timeIntervalSince(fetchedAt) < 24 * 3600 else { return false }
        guard let here else { return true }
        return here.distance(from: LocationFix(latitude: lat, longitude: lon)) <= radius
    }

    /// Change 202 (R284): how the restored list may be presented.
    public enum Standing: Equatable, Sendable {
        /// Fetched within `radius` of a fix you have now.
        case nearYou
        /// No fix (or location off): only "where it was last found, when", never "near you", never walk minutes.
        case lastFound(Date)
    }

    public func standing(near here: LocationFix?, now: Date, radius: Double = 500) -> Standing? {
        guard usable(near: here, now: now, radius: radius) else { return nil }
        return here == nil ? .lastFound(fetchedAt) : .nearYou
    }

    /// The list's heading when it is `.lastFound`: "Last found near Charlton · 08:14" (the first, nearest, station
    /// names the place; the time is when the list was fetched).
    public func lastFoundTitle(place: String?, timeZone: TimeZone) -> String {
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "en_GB")
        clock.timeZone = timeZone
        clock.dateFormat = "HH:mm"
        let when = fetchedAt.isFiniteInstant ? clock.string(from: fetchedAt) : nil
        switch (place.flatMap { $0.isEmpty ? nil : $0 }, when) {
        case let (place?, when?): return "Last found near \(place) · \(when)"
        case let (place?, nil): return "Last found near \(place)"
        case let (nil, when?): return "Last found at \(when)"
        case (nil, nil): return "Last found"
        }
    }

    /// Where the app keeps it (the app target saves it; Core never touches
    /// storage, per the S2 contract).
    public static let defaultsKey = "nearby.cache.v1"
}
