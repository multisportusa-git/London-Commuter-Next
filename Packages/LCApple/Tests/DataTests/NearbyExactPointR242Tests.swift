@testable import Domain
@testable import Application
@testable import Device
import Foundation
import Testing

// R242 (L0 phase 3, lane D). Find > Nearby sent the point rounded to ~100 m and showed the distances the broker worked out
// from it as exact. The request carries the exact point; only the cache key is rounded (a phone standing still still makes
// one request).

@Suite("Nearby sends the exact point (R242)")
struct NearbyExactPointR242Tests {
    @Test func theRequestCarriesTheExactPoint() async throws {
        let t = FakeTransport { _ in (200, Data("[]".utf8)) }
        let p = BrokerProvider(endpoint: endpoint, transport: t)
        _ = try await p.nearbyStations(lat: 51.487654, lon: 0.031234)
        let q = try #require(t.requests.first?.url?.query)
        #expect(q.contains("lat=51.487654"))
        #expect(q.contains("lon=0.031234"))
    }

    @Test func aPhoneStandingStillMakesOneRequest() async throws {
        let t = FakeTransport { _ in (200, Data("[]".utf8)) }
        let p = BrokerProvider(endpoint: endpoint, transport: t)
        _ = try await p.nearbyStations(lat: 51.48761, lon: 0.03121)
        _ = try await p.nearbyStations(lat: 51.48764, lon: 0.03118)
        #expect(t.requests.count == 1, "two readings 5 m apart asked twice")
    }

    @Test func aPointOverHundredMetresAwayAsksAgain() async throws {
        let t = FakeTransport { _ in (200, Data("[]".utf8)) }
        let p = BrokerProvider(endpoint: endpoint, transport: t)
        _ = try await p.nearbyStations(lat: 51.4876, lon: 0.0312)
        _ = try await p.nearbyStations(lat: 51.4896, lon: 0.0312)
        #expect(t.requests.count == 2)
    }
}
