@testable import Domain
@testable import Application
@testable import Device
import Foundation
import Testing
import TestSupport

// Change 227: the new app's line-status call asks for contract 2 (each status's affected stops and the line's routes)
// and never turns a failure into "no problems".

@Suite("C227: line status from the provider")
struct LineStatusProviderC227Tests {
    static let body = Data(#"""
    [{"lineId":"district","lineName":"District","severity":5,"severityDescription":"Part Closure","reason":"r","isGoodService":false,
      "notices":[{"severity":5,"severityDescription":"Part Closure","text":"r","affectedStops":["940GZZLUTNG"],"wholeRoute":false}],
      "routes":[{"direction":"inbound","stops":["940GZZLUEBY","940GZZLUTNG","940GZZLUHSD"]}]}]
    """#.utf8)

    @Test func asksForContract2AndDecodesTheNotices() async throws {
        let t = FakeTransport { _ in (200, Self.body) }
        let p = BrokerProvider(endpoint: endpoint, transport: t)
        guard case .statuses(let list) = await p.lineStatus(["District", "district", "a/b", ""]) else {
            Issue.record("not statuses"); return
        }
        #expect(list.first?.notices?.first?.affectedStops == ["940GZZLUTNG"])
        #expect(list.first?.routes?.first?.stops?.count == 3)
        let r = try #require(t.requests.first)
        #expect(r.value(forHTTPHeaderField: "X-Client-Contract") == "2")
        #expect(r.url?.path == "/v1/lines/status")
        #expect(URLComponents(url: r.url!, resolvingAgainstBaseURL: false)?.queryItems?.first?.value == "district")
        // Kept two minutes: a second ask is the cache.
        _ = await p.lineStatus(["district"])
        #expect(t.requests.count == 1)
    }

    @Test func failuresAreNeverNoProblems() async {
        #expect(await BrokerProvider(endpoint: endpoint, transport: FakeTransport { _ in (404, Data()) }).lineStatus(["380"]) == .notAvailable)
        #expect(await BrokerProvider(endpoint: endpoint, transport: FakeTransport { _ in (502, Data()) }).lineStatus(["380"]) == .couldNotCheck)
        #expect(await BrokerProvider(endpoint: endpoint, transport: FakeTransport { _ in (200, Data("garbage".utf8)) }).lineStatus(["380"]) == .couldNotCheck)
        #expect(await BrokerProvider(endpoint: endpoint, transport: FakeTransport { _ in throw URLError(.notConnectedToInternet) }).lineStatus(["380"]) == .couldNotCheck)
        // No line to ask about: nothing asked, nothing claimed.
        let t = FakeTransport { _ in (200, Self.body) }
        #expect(await BrokerProvider(endpoint: endpoint, transport: t).lineStatus(["", "a/b"]) == .statuses([]))
        #expect(t.requests.isEmpty)
    }

    @Test func aFailureAfterAnAnswerIsNotPassedOnAsANewAnswer() async {
        let clock = TestClock()
        let fail = FailSwitch()
        let t = FakeTransport { _ in fail.on ? (503, Data()) : (200, Self.body) }
        let p = BrokerProvider(endpoint: endpoint, transport: t, now: { clock.now })
        _ = await p.lineStatus(["district"])
        clock.advance(180)
        fail.on = true
        // Review 2 R1: the cache's last good answer would come back with a new time; the feed keeps it with its own.
        #expect(await p.lineStatus(["district"]) == .couldNotCheck)
    }

    @Test func aProviderWithoutTheCallClaimsNothing() async {
        struct Old: TransitProvider {
            func capabilities() async -> BrokerStatus { .baseline }
            func board(_ request: BoardRequest) async throws(ProviderError) -> Sourced<BoardWire> { throw .notFound }
            func invalidate(_ request: BoardRequest) async {}
            func searchStations(_ query: String) async throws(ProviderError) -> [Station] { [] }
            func nearbyStations(lat: Double, lon: Double) async throws(ProviderError) -> [Station] { [] }
        }
        #expect(await Old().lineStatus(["380"]) == .notAvailable)
    }
}

private final class FailSwitch: @unchecked Sendable {
    private let lock = NSLock()
    private var _on = false
    var on: Bool {
        get { lock.withLock { _on } }
        set { lock.withLock { _on = newValue } }
    }
}

@Suite("C227: the legacy client's notices opt-in")
struct LegacyNoticesOptInC227Tests {
    // The legacy client asks for notices with its own header and never sends the contract level (TripCallTests guards
    // the second); the broker answers the first on its own (Go `TestNoticesHeaderAloneGivesNotices`).
    @Test func theLegacyClientAsksWithItsOwnHeader() throws {
        let source = try SourceTree.read("BrokerClient.swift")
        #expect(source.contains(#"setValue("1", forHTTPHeaderField: "X-Client-Notices")"#))
        #expect(!source.contains("X-Client-Contract"))
    }
}
