@testable import Domain
@testable import Application
@testable import Device
import Foundation
import Testing

// Change 237: the planner (`/v1/journey`) in the new data layer, for the new Commute tab. Contract 2 (422 no_journey,
// UTC times), one retry on a 502-504 inside the attempt, rows read one by one (a bad route is dropped, a bad fare is no
// fare), and the four fetch states (a failure keeps the last good answer with its age; nothing is ever "no journey"
// unless the broker said so).

private func journeyJSON(_ routes: [String]) -> Data { Data("[\(routes.joined(separator: ","))]".utf8) }

private let goodRoute = """
{"durationMinutes":17,"departureTime":"2026-10-12T08:00:00Z","arrivalTime":"2026-10-12T08:17:00Z","transferNote":"no changes",
 "legs":[{"label":"Walk","color":"#999999","mode":"walking"},
         {"label":"Southeastern","color":"#00AFE8","mode":"national-rail","fromId":"910GCHRLTN","toId":"910GLNDNBDE",
          "from":"Charlton","to":"London Bridge","departureTime":"2026-10-12T08:04:00Z","arrivalTime":"2026-10-12T08:17:00Z"}],
 "fare":{"totalPence":460,"display":"£4.60","chargeLevel":"Peak"}}
"""

private func fastProvider(_ t: FakeTransport, clock: TestClock = TestClock()) -> BrokerProvider {
    BrokerProvider(endpoint: endpoint, transport: t, now: { clock.now }, retryDelay: .zero)
}

@Suite("Journey provider (Change 237)")
struct JourneyProviderChange237Tests {
    @Test func requestShapeContract2AndKey() async throws {
        let t = FakeTransport { _ in (200, journeyJSON([goodRoute])) }
        let p = fastProvider(t)
        _ = await p.journey(JourneyRequest(from: "910GCHRLTN", to: "940GZZLULNB", modes: "national-rail", time: "0800", date: "20261012"))
        let r = try #require(t.requests.first)
        #expect(r.url?.path == "/v1/journey")
        let items = URLComponents(url: r.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let q = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
        #expect(q == ["from": "910GCHRLTN", "to": "940GZZLULNB", "modes": "national-rail", "time": "0800", "date": "20261012"])
        #expect(r.value(forHTTPHeaderField: "X-Client-Contract") == "2")
        #expect(r.value(forHTTPHeaderField: "X-API-Key") == "test-key")
    }

    @Test func goldenDecodesWithLegsAndFare() async throws {
        let t = FakeTransport { _ in (200, try brokerFixture("journey")) }
        let result = await fastProvider(t).journey(JourneyRequest(from: "CTN", to: "LBG"))
        guard case .fresh(let routes, _) = result else { Issue.record("not fresh: \(result)"); return }
        #expect(routes.count == 1)
        #expect(routes[0].legs.count == 2 && routes[0].legs[1].fromId == "910GCHRLTN")
        #expect(routes[0].fare?.totalPence == 460)
    }

    @Test func aBadFareIsNoFareAndTheRouteIsKept() async {
        let badFare = goodRoute.replacingOccurrences(of: #""totalPence":460"#, with: #""totalPence":"lots""#)
        let t = FakeTransport { _ in (200, journeyJSON([badFare])) }
        let result = await fastProvider(t).journey(JourneyRequest(from: "A", to: "B"))
        guard case .fresh(let routes, _) = result else { Issue.record("not fresh"); return }
        #expect(routes.count == 1 && routes[0].fare == nil)
    }

    @Test func missingFieldsDropTheRouteNotTheAnswer() async {
        let noLegs = goodRoute.replacingOccurrences(of: #""legs":["#, with: #""lags":["#)
        let badTime = goodRoute.replacingOccurrences(of: #""departureTime":"2026-10-12T08:00:00Z""#, with: #""departureTime":"soon""#)
        let backwards = goodRoute.replacingOccurrences(of: #""arrivalTime":"2026-10-12T08:17:00Z","transferNote""#,
                                                      with: #""arrivalTime":"2026-10-12T07:00:00Z","transferNote""#)
        let emptyLegs = #"{"durationMinutes":3,"departureTime":"2026-10-12T08:00:00Z","arrivalTime":"2026-10-12T08:03:00Z","legs":[]}"#
        let noDuration = goodRoute.replacingOccurrences(of: #""durationMinutes":17,"#, with: "")
        let t = FakeTransport { _ in (200, journeyJSON([noLegs, badTime, backwards, emptyLegs, noDuration, #"{"x":1}"#])) }
        let p = fastProvider(t)
        let result = await p.journey(JourneyRequest(from: "A", to: "B"))
        guard case .fresh(let routes, _) = result else { Issue.record("not fresh"); return }
        // Only the route with no duration survives: its duration is worked out from its own times.
        #expect(routes.count == 1 && routes[0].durationMinutes == 17)
        #expect(await p.counter.snapshot().byEndpoint["journey"]?.droppedRows == 5)
    }

    @Test func everyRouteUnreadableIsAnErrorNeverNoJourney() async {
        let t = FakeTransport { _ in (200, journeyJSON(["{}", #"{"legs":"nope"}"#])) }
        let result = await fastProvider(t).journey(JourneyRequest(from: "A", to: "B"))
        guard case .refused(let why) = result else { Issue.record("expected refused, got \(result)"); return }
        #expect(why.code == "decoding")
    }

    @Test func notAnArrayIsAnError() async {
        let t = FakeTransport { _ in (200, Data(#"{"routes":[]}"#.utf8)) }
        guard case .refused(let why) = await fastProvider(t).journey(JourneyRequest(from: "A", to: "B")) else {
            Issue.record("expected refused"); return
        }
        #expect(why.code == "decoding")
    }

    @Test func anEmptyListIsAFreshAnswerOfNothing() async {
        let t = FakeTransport { _ in (200, Data("[]".utf8)) }
        guard case .fresh(let routes, _) = await fastProvider(t).journey(JourneyRequest(from: "A", to: "B")) else {
            Issue.record("not fresh"); return
        }
        #expect(routes.isEmpty)
    }

    @Test func noJourneyIsRefusedWithItsReason() async throws {
        let body = try brokerFixture("journey-no-journey")
        let t = FakeTransport { _ in (422, body) }
        guard case .refused(let why) = await fastProvider(t).journey(JourneyRequest(from: "A", to: "B")) else {
            Issue.record("expected refused"); return
        }
        #expect(why.code == "no_journey")
        #expect(why.detail?.contains("TfL found no journey") == true)
    }

    @Test func a502IsRetriedOnceInTheSameAttempt() async {
        let calls = Counter()
        let t = FakeTransport { _ in
            calls.bump() == 1 ? (502, Data(#"{"error":"upstream_unavailable"}"#.utf8)) : (200, journeyJSON([goodRoute]))
        }
        let result = await fastProvider(t).journey(JourneyRequest(from: "A", to: "B"))
        guard case .fresh(let routes, _) = result else { Issue.record("not fresh: \(result)"); return }
        #expect(routes.count == 1 && t.requests.count == 2)
    }

    @Test func two502sGiveUpAfterOneRetry() async {
        let t = FakeTransport { _ in (502, Data()) }
        let result = await fastProvider(t).journey(JourneyRequest(from: "A", to: "B"))
        guard case .refused(let why) = result else { Issue.record("expected refused"); return }
        #expect(why.code == "upstream" && t.requests.count == 2)
    }

    @Test func otherErrorsAreNotRetried() async {
        for status in [400, 401, 404, 422, 429, 500] {
            let t = FakeTransport { _ in (status, Data()) }
            _ = await fastProvider(t).journey(JourneyRequest(from: "A", to: "B"))
            #expect(t.requests.count == 1, "HTTP \(status)")
        }
    }

    @Test func aFailureKeepsTheLastGoodAnswerWithItsAge() async {
        let clock = TestClock()
        let fail = Flag()
        let t = FakeTransport { _ in fail.isOn ? (502, Data()) : (200, journeyJSON([goodRoute])) }
        let p = fastProvider(t, clock: clock)
        let req = JourneyRequest(from: "A", to: "B")
        guard case .fresh = await p.journey(req) else { Issue.record("first not fresh"); return }
        fail.isOn = true
        clock.advance(120)
        guard case .stale(let routes, let age, let why) = await p.journey(req) else { Issue.record("expected stale"); return }
        #expect(routes.count == 1 && age == .seconds(120) && why.code == "upstream")
    }

    @Test func offlineKeepsTheLastGoodAnswerAndWhen() async {
        let clock = TestClock()
        let off = Flag()
        let t = FakeTransport { _ in
            if off.isOn { throw URLError(.notConnectedToInternet) }
            return (200, journeyJSON([goodRoute]))
        }
        let p = fastProvider(t, clock: clock)
        let req = JourneyRequest(from: "A", to: "B")
        let first = clock.now
        _ = await p.journey(req)
        off.isOn = true
        clock.advance(300)
        guard case .offline(let routes?, let since?) = await p.journey(req) else { Issue.record("expected offline with data"); return }
        #expect(routes.count == 1 && since == first)
        // Never fetched: offline with nothing, and no time claimed.
        guard case .offline(nil, nil) = await p.journey(JourneyRequest(from: "C", to: "D")) else { Issue.record("expected empty offline"); return }
    }

    @Test func aRequestWithNoEndsIsRefusedWithoutAsking() async {
        let t = FakeTransport { _ in (200, journeyJSON([goodRoute])) }
        let p = fastProvider(t)
        for (from, to) in [("", "B"), ("A", ""), ("  ", "B")] {
            guard case .refused(let why) = await p.journey(JourneyRequest(from: from, to: to)) else { Issue.record("not refused"); continue }
            #expect(why.code == "badRequest")
        }
        #expect(t.requests.isEmpty)
    }

    @Test func departingTimeIsLondonWallClock() {
        // 07:30 UTC on 12 Oct is 08:30 in London (BST); 08:30 UTC on 2 Nov is 08:30 (GMT).
        let bst = JourneyRequest(from: "A", to: "B", departing: Date(timeIntervalSince1970: 1_791_790_200))
        #expect(bst.time == "0830" && bst.date == "20261012")
        let gmt = JourneyRequest(from: "A", to: "B", departing: Date(timeIntervalSince1970: 1_793_608_200))
        #expect(gmt.time == "0830" && gmt.date == "20261102")
    }

    @Test func aProviderWithoutThePlannerRefusesPlainly() async {
        struct Old: TransitProvider {
            func capabilities() async -> BrokerStatus { .baseline }
            func board(_ request: BoardRequest) async throws(ProviderError) -> Sourced<BoardWire> { throw .notFound }
            func invalidate(_ request: BoardRequest) async {}
            func searchStations(_ query: String) async throws(ProviderError) -> [Station] { [] }
            func nearbyStations(lat: Double, lon: Double) async throws(ProviderError) -> [Station] { [] }
        }
        guard case .refused(let why) = await Old().journey(JourneyRequest(from: "A", to: "B")) else { Issue.record("not refused"); return }
        #expect(why.code == "unsupported")
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    func bump() -> Int { lock.withLock { n += 1; return n } }
}

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var on = false
    var isOn: Bool {
        get { lock.withLock { on } }
        set { lock.withLock { on = newValue } }
    }
}
