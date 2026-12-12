import Foundation
import Testing
@testable import Domain

/// Change 97 (F4): the Stations map draws the last list at once while the fresh search runs.
@Suite("Nearby cache (F4)")
struct NearbyCacheTests {
    let now = Date(timeIntervalSince1970: 1_791_900_000)
    var cache: NearbyCache {
        NearbyCache(lat: 51.4866, lon: 0.0314, fetchedAt: now.addingTimeInterval(-600),
                    stations: [Station(id: "CTN", name: "Charlton", modes: ["national-rail"], lat: 51.4866, lon: 0.0314)])
    }

    @Test func usedNearWhereItWasFetched() {
        #expect(cache.usable(near: LocationFix(latitude: 51.4880, longitude: 0.0320), now: now), "160 m away")
        #expect(!cache.usable(near: LocationFix(latitude: 51.5005, longitude: 0.0045), now: now), "North Greenwich, 2.4 km away")
        #expect(cache.usable(near: nil, now: now), "no fix yet: still drawn")
    }

    /// Change 202 (R284): with no fix (location off, denied, indoors) the cache is drawn as where it was last found,
    /// never as "near you". This replaces the old "no fix yet: still the best guess" reading (intended change).
    @Test func noFixIsLastFoundNotNearYou() {
        #expect(cache.standing(near: nil, now: now) == .lastFound(now.addingTimeInterval(-600)))
        #expect(cache.standing(near: LocationFix(latitude: 51.4880, longitude: 0.0320), now: now) == .nearYou, "160 m away")
        #expect(cache.standing(near: LocationFix(latitude: 51.5005, longitude: 0.0045), now: now) == nil, "2.4 km away: not drawn")
        #expect(cache.standing(near: nil, now: now.addingTimeInterval(25 * 3600)) == nil, "a day old: not drawn")
    }

    @Test func lastFoundTitleSaysWhereAndWhen() {
        let london = TimeZone(identifier: "Europe/London")!
        // fetchedAt = now - 600 s = 2026-10-13 ... ; the clock reads it in London time.
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "en_GB"); clock.timeZone = london; clock.dateFormat = "HH:mm"
        let hhmm = clock.string(from: now.addingTimeInterval(-600))
        #expect(cache.lastFoundTitle(place: "Charlton", timeZone: london) == "Last found near Charlton · \(hhmm)")
        #expect(cache.lastFoundTitle(place: nil, timeZone: london) == "Last found at \(hhmm)")
        #expect(cache.lastFoundTitle(place: "", timeZone: london) == "Last found at \(hhmm)")
        #expect(!cache.lastFoundTitle(place: "Charlton", timeZone: london).localizedCaseInsensitiveContains("near you"))
    }

    @Test func notWhenStaleOrEmpty() {
        #expect(!cache.usable(near: nil, now: now.addingTimeInterval(25 * 3600)))
        #expect(!NearbyCache(lat: 0, lon: 0, fetchedAt: now, stations: []).usable(near: nil, now: now))
    }

    @Test func roundTripsThroughJSON() throws {
        let data = try JSONEncoder().encode(cache)
        #expect(try JSONDecoder().decode(NearbyCache.self, from: data) == cache)
    }
}
