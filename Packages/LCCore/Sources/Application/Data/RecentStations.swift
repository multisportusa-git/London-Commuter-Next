import Domain
import Foundation

/// The stations the person opened lately, most recent first (Change 229): shown when Find has no query and ranked up
/// when it has one. Kept in the app's own defaults under its own key; Home, Work and the saved stations are not touched.
public struct RecentStations: @unchecked Sendable {
    public static let limit = 10
    static let key = "find.recentStations"

    /// The app's own defaults.

    private let defaults: any KeyValueStore


    public init(defaults: any KeyValueStore) {
        self.defaults = defaults
    }


    /// The list; empty when there is none or it cannot be read.
    public func load() -> [Station] {
        guard let data = defaults.data(forKey: Self.key), let list = try? JSONDecoder().decode([Station].self, from: data) else { return [] }
        return Array(list.prefix(Self.limit))
    }

    /// Puts `station` first (once), dropping the oldest past the limit. Its walking distance is not kept: it was true
    /// only where the person stood then.
    public func record(_ station: Station) {
        guard !station.id.isEmpty else { return }
        var kept = station
        kept.distanceM = nil
        let list = [kept] + load().filter { $0.id != station.id }
        if let data = try? JSONEncoder().encode(Array(list.prefix(Self.limit))) { defaults.set(data, forKey: Self.key) }
    }
}
