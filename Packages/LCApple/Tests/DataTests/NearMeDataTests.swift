@testable import Domain
@testable import Application
@testable import Device
import Foundation
import Testing

// Change 252a (lane N): the new Near me tab asks the broker how far the legacy Stations screen did (`radius`, `types`),
// and keeps its last list where the app target used to (`nearby.cache.v1`, only CommuterData touches defaults).

@Suite("Change 252a: nearby with a radius and types")
struct NearMeProviderTests {
    private func routing() -> FakeTransport {
        FakeTransport { _ in (200, try brokerFixture("stations-nearby")) }
    }

    @Test func radiusAndTypesGoInTheQuery() async throws {
        let t = routing()
        let p = BrokerProvider(endpoint: endpoint, transport: t)
        _ = try await p.nearbyStations(lat: 51.4900, lon: 0.0300, radius: 3000, types: "rail,underground,interchange")
        let q = try #require(t.requests.first?.url?.query)
        #expect(q.contains("radius=3000"))
        #expect(q.contains("types=rail,underground,interchange") || q.contains("types=rail%2Cunderground%2Cinterchange"))
        #expect(t.requests.first?.url?.path == "/v1/stations/nearby")
    }

    @Test func noRadiusAndNoTypesIsTheOldRequestExactly() async throws {
        let t = routing()
        let p = BrokerProvider(endpoint: endpoint, transport: t)
        _ = try await p.nearbyStations(lat: 51.4900, lon: 0.0300, radius: nil, types: nil)
        let q = try #require(t.requests.first?.url?.query)
        #expect(!q.contains("radius") && !q.contains("types"))
        #expect(t.requests.first?.value(forHTTPHeaderField: "X-Client-Contract") == nil)
    }

    @Test func anEmptyTypesStringIsLeftOut() async throws {
        let t = routing()
        let p = BrokerProvider(endpoint: endpoint, transport: t)
        _ = try await p.nearbyStations(lat: 51.4900, lon: 0.0300, radius: 600, types: "")
        let q = try #require(t.requests.first?.url?.query)
        #expect(q.contains("radius=600") && !q.contains("types"))
    }

    // The cache must not hand the bus search's answer to the station search (same place, different ask).
    @Test func differentRadiusOrTypesAreDifferentCacheEntries() async throws {
        let t = routing()
        let p = BrokerProvider(endpoint: endpoint, transport: t)
        _ = try await p.nearbyStations(lat: 51.4900, lon: 0.0300, radius: 3000, types: "rail")
        _ = try await p.nearbyStations(lat: 51.4900, lon: 0.0300, radius: 600, types: "bus")
        _ = try await p.nearbyStations(lat: 51.4900, lon: 0.0300, radius: nil, types: nil)
        #expect(t.requests.count == 3)
        // The same ask again is served from the cache.
        _ = try await p.nearbyStations(lat: 51.4900, lon: 0.0300, radius: 600, types: "bus")
        #expect(t.requests.count == 3)
    }

    @Test func aFailureStillReachesTheCaller() async {
        let t = FakeTransport { _ in (503, Data()) }
        let p = BrokerProvider(endpoint: endpoint, transport: t)
        await #expect(throws: ProviderError.self) {
            _ = try await p.nearbyStations(lat: 51.49, lon: 0.03, radius: 3000, types: "rail")
        }
    }

    // A provider that only knows the two-argument call (every test double before this change) still answers.
    @Test func theDefaultFallsBackToTheTwoArgumentCall() async throws {
        struct Old: TransitProvider {
            func capabilities() async -> BrokerStatus { BrokerStatus.baseline }
            func board(_ request: BoardRequest) async throws(ProviderError) -> Sourced<BoardWire> { throw .notFound }
            func invalidate(_ request: BoardRequest) async {}
            func searchStations(_ query: String) async throws(ProviderError) -> [Station] { [] }
            func nearbyStations(lat: Double, lon: Double) async throws(ProviderError) -> [Station] { [Station(id: "OLD", name: "Old")] }
            func stationArrivals(stationID: String, modes: String?) async -> FetchResult<[Departure]> { .refused(Reason("x")) }
            func vehicleCalls(vehicleID: String, line: String) async -> FetchResult<[VehicleCall]> { .refused(Reason("x")) }
            func railCalls(rid: String, upcoming: [String], passed: [String]) async -> FetchResult<[RailCall]> { .refused(Reason("x")) }
            func lineSequence(lineID: String, stationID: String, towards: String?) async -> FetchResult<LineSequence> { .refused(Reason("x")) }
        }
        let rows = try await Old().nearbyStations(lat: 1, lon: 2, radius: 3000, types: "rail")
        #expect(rows.map(\.id) == ["OLD"])
    }
}

@Suite("Change 252a: the saved nearby list")
struct NearbyCacheStoreTests {
    private func suite(_ name: String) -> UserDefaults {
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    private let cache = NearbyCache(lat: 51.49, lon: 0.03, fetchedAt: Date(timeIntervalSince1970: 1_791_000_000),
                                    stations: [Station(id: "CTN", name: "Charlton", lat: 51.4865, lon: 0.0316)])

    @Test func saveThenLoad() {
        let store = NearbyCacheStore(defaults: suite("n252a.cache.1"))
        #expect(store.load() == nil)
        store.save(cache)
        #expect(store.load() == cache)
    }

    @Test func usesTheLegacyKeySoTheSavedListSurvivesTheSwitch() {
        let d = suite("n252a.cache.2")
        NearbyCacheStore(defaults: d).save(cache)
        #expect(d.data(forKey: "nearby.cache.v1") != nil)
        #expect(NearbyCache.defaultsKey == "nearby.cache.v1")
    }

    @Test func aCorruptSavedListReadsAsNothing() {
        let d = suite("n252a.cache.3")
        d.set(Data("not json".utf8), forKey: "nearby.cache.v1")
        #expect(NearbyCacheStore(defaults: d).load() == nil)
        d.set(42, forKey: "nearby.cache.v1")
        #expect(NearbyCacheStore(defaults: d).load() == nil)
    }

    @Test func anEmptyListIsNotSaved() {
        let d = suite("n252a.cache.4")
        let store = NearbyCacheStore(defaults: d)
        store.save(cache)
        store.save(NearbyCache(lat: 1, lon: 2, fetchedAt: Date(), stations: []))
        #expect(store.load() == cache, "an empty answer must not wipe the last good list")
    }
}
