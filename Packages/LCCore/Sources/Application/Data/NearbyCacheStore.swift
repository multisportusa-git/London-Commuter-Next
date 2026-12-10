import Domain
import Foundation

/// The Stations map's last list (Change 97, F4; Change 252a): kept where the legacy screen kept it
/// (`nearby.cache.v1`, so the saved list survives the switch to Near me) and drawn at once while the fresh search runs.
/// Only CommuterData touches defaults (F2).
public struct NearbyCacheStore: @unchecked Sendable {

    private let defaults: any KeyValueStore

    public init(defaults: any KeyValueStore) {
        self.defaults = defaults
    }

    /// The saved list; nil when there is none or it cannot be read.
    public func load() -> NearbyCache? {
        guard let data = defaults.data(forKey: NearbyCache.defaultsKey) else { return nil }
        return try? JSONDecoder().decode(NearbyCache.self, from: data)
    }

    /// Replaces the saved list. An empty list is not saved: an empty answer must not wipe the last good one.
    public func save(_ cache: NearbyCache) {
        guard !cache.stations.isEmpty, let data = try? JSONEncoder().encode(cache) else { return }
        defaults.set(data, forKey: NearbyCache.defaultsKey)
    }
}
