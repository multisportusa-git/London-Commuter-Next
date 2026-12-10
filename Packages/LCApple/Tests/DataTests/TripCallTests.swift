@testable import Domain
@testable import Application
@testable import Device
import Foundation
import Testing
import TestSupport

// Cycle 1 PR-A2 (D7, A6, R23, P1-14): the trip calls, contract 2, row
// tolerance, the four fetch states and the replay transport. Fixtures are the
// broker's golden files (written by the Go tests); no network.

/// A golden broker fixture (they live beside the Core tests).
func brokerFixture(_ name: String) throws -> Data {
    let url = TestFixtures.core("broker/\(name).json")
    return try Data(contentsOf: url)
}

func provider(_ transport: some HTTPTransport, clock: TestClock = TestClock()) -> BrokerProvider {
    BrokerProvider(endpoint: endpoint, transport: transport, now: { clock.now })
}

@Suite("Client contract 2")
struct ClientContractTests {
    private func routing() -> FakeTransport {
        FakeTransport { r in
            let p = r.url?.path ?? ""
            if p == "/status" { return (200, try brokerFixture("status")) }
            if p.hasSuffix("/board") { return (200, try brokerFixture("board-rail")) }
            if p.hasSuffix("/arrivals") { return (200, try brokerFixture("arrivals-rail")) }
            if p.hasSuffix("/search") { return (200, try brokerFixture("stations-search")) }
            if p.hasSuffix("/nearby") { return (200, try brokerFixture("stations-nearby")) }
            if p.hasSuffix("/sequence") { return (200, try brokerFixture("line-sequence")) }
            if p.contains("/vehicles/") { return (200, try brokerFixture("vehicle-calls")) }
            return (200, try brokerFixture("rail-calls"))
        }
    }

    // Contract 2 changes the board's shape (one train on several platforms, alsoLines, hub bus and rail rows), so
    // the Station Board, which is not built for it yet, must not opt in.
    @Test func theBoardSearchNearbyAndStatusDoNotOptIn() async throws {
        let t = routing()
        let p = provider(t)
        _ = await p.capabilities()
        _ = try await p.board(BoardRequest(stationID: "CTN"))
        _ = try await p.board(BoardRequest(stationID: "940GZZLUNGW", modes: "tube,bus"))
        _ = try await p.searchStations("london")
        _ = try await p.nearbyStations(lat: 51.48, lon: 0.03)
        #expect(t.requests.count == 5)
        for r in t.requests {
            #expect(r.value(forHTTPHeaderField: "X-Client-Contract") == nil, "\(r.url?.path ?? "")")
        }
    }

    // KJ / P1-C-1: a TfL rail-station id (910G...) is only answerable under contract 2 (the broker maps it to its CRS board).
    // Without the header the broker asks TfL arrivals for a stop TfL has none for and answers `rows: []`, which the board
    // drew as "No departures". Every other board keeps today's request exactly.
    @Test func aTflRailStationBoardOptsInToContract2() async throws {
        let t = routing()
        let p = provider(t)
        _ = await p.capabilities()
        _ = try await p.board(BoardRequest(stationID: "910GCRLN"))
        _ = try await p.board(BoardRequest(stationID: "9100CHARLTN", modes: "national-rail"))
        let boards = t.requests.filter { $0.url?.path.hasSuffix("/board") == true }
        #expect(boards.count == 2)
        for r in boards {
            #expect(r.value(forHTTPHeaderField: "X-Client-Contract") == "2", "\(r.url?.path ?? "")")
        }
    }

    @Test func otherBoardsStillDoNotOptIn() async throws {
        let t = routing()
        let p = provider(t)
        _ = try await p.board(BoardRequest(stationID: "CTN"))
        _ = try await p.board(BoardRequest(stationID: "940GZZLUNGW"))
        _ = try await p.board(BoardRequest(stationID: "490000159B"))
        for r in t.requests.filter({ $0.url?.path.hasSuffix("/board") == true }) {
            #expect(r.value(forHTTPHeaderField: "X-Client-Contract") == nil, "\(r.url?.path ?? "")")
        }
    }

    // KJ2 (review finding 4): a TfL rail-station id the broker served as its CRS board carries Darwin's rows, so it is sourced
    // National Rail; every other board keeps its source.
    @Test func aTflRailIdServedAsACRSIsSourcedNationalRail() async throws {
        let served = #"{"board":"departures","generatedAt":"2026-10-14T08:00:00+01:00","rows":[],"messages":[],"stopStatus":"live","servedAs":"CRY","missingModes":[]}"#
        let p = provider(FakeTransport { _ in (200, Data(served.utf8)) })
        #expect(try await p.board(BoardRequest(stationID: "910GCRLN")).source == .liveNationalRail)
        let plain = #"{"board":"departures","generatedAt":"2026-10-14T08:00:00+01:00","rows":[],"messages":[]}"#
        let q = provider(FakeTransport { _ in (200, Data(plain.utf8)) })
        #expect(try await q.board(BoardRequest(stationID: "940GZZLUNGW")).source == .liveTfL)
    }

    @Test func everyTripCallAsksForContract2() async throws {
        let t = routing()
        let p = provider(t)
        _ = await p.stationArrivals(stationID: "CTN", modes: nil)
        _ = await p.vehicleCalls(vehicleID: "LJ15JWK", line: "422")
        _ = await p.railCalls(rid: "202610127100001", upcoming: [], passed: [])
        _ = await p.lineSequence(lineID: "422", stationID: "490000159B", towards: nil)
        #expect(t.requests.map { $0.url?.path.split(separator: "/").dropFirst().first.map(String.init) } == ["stations", "vehicles", "rail", "lines"])
        for r in t.requests {
            #expect(r.value(forHTTPHeaderField: "X-Client-Contract") == "2", "\(r.url?.path ?? "")")
        }
    }

    // Old builds keep today's broker behaviour: the legacy client must never opt in.
    @Test func theLegacyClientDoesNotSendIt() throws {
        let source = try SourceTree.read("BrokerClient.swift")
        #expect(!source.contains("X-Client-Contract") && !source.contains("clientContract"))
    }

    @Test func noJourneyIsRefusedWithItsReason() async throws {
        let body = try brokerFixture("journey-no-journey")
        let reason = "TfL found no journey from 940GZZDLWLA to CTN using dlr (No journey found for your inputs.)"
        // As a thrown error (the board and station calls) ...
        let p = provider(FakeTransport { _ in (422, body) })
        await #expect(throws: ProviderError.refused(code: "no_journey", detail: reason)) { try await p.board(BoardRequest(stationID: "CTN")) }
        // ... and as a fetch state.
        guard case .refused(let r) = await p.lineSequence(lineID: "dlr", stationID: "940GZZDLWLA", towards: nil) else { Issue.record("not refused"); return }
        #expect(r == Reason("no_journey", detail: reason))
        #expect(ProviderError.refused(code: "no_journey", detail: reason).reason == Reason("no_journey", detail: reason))
    }

    @Test func aMalformed422IsStillRefused() async {
        let p = provider(FakeTransport { _ in (422, Data("<html>nope</html>".utf8)) })
        let r = await p.vehicleCalls(vehicleID: "305", line: "jubilee")
        #expect(r == .refused(Reason("unprocessable")))
    }
}

@Suite("Row-tolerant provider decoding")
struct ProviderRowToleranceTests {
    @Test func oneBadStationDoesNotFailTheSearch() async throws {
        let json = #"[{"id":"CTN","name":"Charlton"},{"id":7,"name":"Broken"},{"id":"WWA","name":"Woolwich Arsenal"}]"#
        let p = provider(FakeTransport { _ in (200, Data(json.utf8)) })
        let found = try await p.searchStations("w")
        #expect(found.map(\.id) == ["CTN", "WWA"])
        #expect(await p.counter.snapshot().byEndpoint["search"]?.droppedRows == 1)
    }

    @Test func aBoardOfOnlyUnreadableRowsIsAnErrorNotEmpty() async throws {
        let json = #"{"board":"departures","generatedAt":"2026-10-14T08:00:00+01:00","rows":[{"line":1},{"mode":2}],"messages":[]}"#
        let p = provider(FakeTransport { _ in (200, Data(json.utf8)) })
        await #expect(throws: ProviderError.decoding("all 2 rows unreadable")) { try await p.board(BoardRequest(stationID: "CTN")) }
        // A genuinely empty board is still an answer.
        let empty = provider(FakeTransport { _ in (200, Data(#"{"board":"departures","generatedAt":"2026-10-14T08:00:00+01:00","rows":[],"messages":[]}"#.utf8)) })
        #expect(try await empty.board(BoardRequest(stationID: "CTN")).value.rows.isEmpty)
    }

    @Test func aBoardKeepsGoodRowsAndCountsTheDropped() async throws {
        let json = #"{"board":"departures","generatedAt":"2026-10-14T08:00:00+01:00","rows":[{"line":"X","mode":"bus","platform":null,"destination":"A","expectedAt":"","scheduledAt":"","secondsToArrive":1},{"line":9}],"messages":null}"#
        let p = provider(FakeTransport { _ in (200, Data(json.utf8)) })
        let b = try await p.board(BoardRequest(stationID: "490000159B")).value
        #expect(b.rows.count == 1 && b.droppedRows == 1 && b.messages.isEmpty)
        #expect(await p.counter.snapshot().byEndpoint["board"]?.droppedRows == 1)
    }

    @Test func arrivalsAndCallsDropOnlyTheBadRow() async throws {
        // arrivals: a row with a line that is not text does not decode as a Departure. (A null platform used to be
        // such a row; since R11 a null or placeholder platform is a missing value and the row is kept.)
        let arrivals = #"[{"line":"A","mode":"bus","platform":"B","destination":"X","expectedAt":"2026-10-14T07:05:00Z","scheduledAt":"2026-10-14T07:05:00Z","secondsToArrive":300},{"line":7,"mode":"bus","platform":"B","destination":"Y","expectedAt":"","secondsToArrive":1}]"#
        let pa = provider(FakeTransport { _ in (200, Data(arrivals.utf8)) })
        guard case .fresh(let rows, _) = await pa.stationArrivals(stationID: "490000159B", modes: nil) else { Issue.record("not fresh"); return }
        #expect(rows.map(\.destination) == ["X"])

        let calls = #"[{"stopId":"1","stopName":"One","expectedAt":"2026-10-14T07:08:00Z"},{"stopId":2},{"stopId":"3","stopName":"Three","expectedAt":"2026-10-14T07:12:00Z"}]"#
        let pv = provider(FakeTransport { _ in (200, Data(calls.utf8)) })
        guard case .fresh(let stops, _) = await pv.vehicleCalls(vehicleID: "LJ15JWK", line: "422") else { Issue.record("not fresh"); return }
        #expect(stops.map(\.stopId) == ["1", "3"])
        #expect(await pv.counter.snapshot().byEndpoint["vehicleCalls"]?.droppedRows == 1)
    }

    @Test func callsThatAreAllUnreadableAreRefusedNotEmpty() async {
        let p = provider(FakeTransport { _ in (200, Data(#"[{"stopId":1},{"x":2}]"#.utf8)) })
        let r = await p.vehicleCalls(vehicleID: "305", line: "jubilee")
        #expect(r == .refused(Reason("decoding", detail: "all 2 rows unreadable")))
    }
}

@Suite("Trip calls and the four fetch states")
struct FetchStateTests {
    @Test func theCallsAskTheBrokerTheRightThings() async throws {
        let t = FakeTransport { r in
            let p = r.url?.path ?? ""
            if p.hasSuffix("/arrivals") { return (200, try brokerFixture("arrivals-rail")) }
            if p.hasSuffix("/sequence") { return (200, try brokerFixture("line-sequence-dlr-branch")) }
            if p.contains("/vehicles/") { return (200, try brokerFixture("vehicle-calls")) }
            return (200, try brokerFixture("rail-calls"))
        }
        let p = provider(t)

        guard case .fresh(let arrivals, _) = await p.stationArrivals(stationID: "CTN", modes: "rail,tube") else { Issue.record("arrivals"); return }
        #expect(!arrivals.isEmpty)
        guard case .fresh(let stops, _) = await p.vehicleCalls(vehicleID: "LJ15JWK", line: "422") else { Issue.record("vehicle"); return }
        #expect(stops.map(\.stopName) == ["Charlton House", "Shooters Hill Police Station"])
        guard case .fresh(let trainCalls, _) = await p.railCalls(rid: "202610127100001", upcoming: ["Woolwich Dockyard", "Woolwich Arsenal"], passed: ["Charlton"]) else { Issue.record("rail"); return }
        #expect(trainCalls.map(\.name) == ["Charlton", "Woolwich Dockyard", "Woolwich Arsenal"])
        guard case .fresh(let seq, _) = await p.lineSequence(lineID: "dlr", stationID: "940GZZDLSTD", towards: "Woolwich Arsenal") else { Issue.record("sequence"); return }
        #expect(seq.lineId == "dlr" && seq.stations.count > 2)

        let urls = t.requests.compactMap(\.url)
        #expect(urls[0].path == "/v1/stations/CTN/arrivals" && urls[0].query == "modes=rail,tube")
        #expect(urls[1].path == "/v1/vehicles/LJ15JWK/calls" && urls[1].query == "line=422")
        #expect(urls[2].path == "/v1/rail/services/202610127100001/calls")
        #expect(urls[2].query == "stops=Woolwich%20Dockyard%7CWoolwich%20Arsenal&passed=Charlton")
        #expect(urls[3].path == "/v1/lines/dlr/sequence" && urls[3].query == "station=940GZZDLSTD&towards=Woolwich%20Arsenal")
        #expect(t.requests.allSatisfy { $0.value(forHTTPHeaderField: "X-API-Key") == "test-key" })
    }

    // P1-14: after a good answer, a broker error or a timeout is that answer, marked with its age; never an empty list.
    @Test func aFailureAfterAGoodAnswerIsStaleWithItsAge() async throws {
        let clock = TestClock()
        let status = LockedBox(200)
        let body = try brokerFixture("vehicle-calls")
        let t = FakeTransport { _ in (status.value, status.value == 200 ? body : Data()) }
        let p = provider(t, clock: clock)
        guard case .fresh(let good, let at) = await p.vehicleCalls(vehicleID: "LJ15JWK", line: "422") else { Issue.record("not fresh"); return }
        #expect(at == clock.now)

        clock.advance(30)
        status.value = 502
        let r = await p.vehicleCalls(vehicleID: "LJ15JWK", line: "422")
        #expect(r == .stale(good, age: .seconds(30), because: Reason("upstream", detail: "HTTP 502")))
        #expect(r.loadState(now: clock.now) == .stale(good, age: .seconds(30)))

        clock.advance(30)
        status.value = 429
        #expect(await p.vehicleCalls(vehicleID: "LJ15JWK", line: "422") == .stale(good, age: .seconds(60), because: Reason("rateLimited")))
    }

    @Test func aTimeoutAfterAGoodAnswerIsStale() async throws {
        let clock = TestClock()
        let fail = LockedBox(false)
        let body = try brokerFixture("rail-calls")
        let t = FakeTransport { _ in
            if fail.value { throw URLError(.timedOut) }
            return (200, body)
        }
        let p = provider(t, clock: clock)
        guard case .fresh(let good, _) = await p.railCalls(rid: "R1", upcoming: [], passed: []) else { Issue.record("not fresh"); return }
        clock.advance(20)
        fail.value = true
        #expect(await p.railCalls(rid: "R1", upcoming: [], passed: []) == .stale(good, age: .seconds(20), because: Reason("timedOut")))
    }

    @Test func offlineKeepsTheLastGoodAnswerAndWhenItWasFetched() async throws {
        let clock = TestClock()
        let fail = LockedBox(false)
        let body = try brokerFixture("line-sequence")
        let t = FakeTransport { _ in
            if fail.value { throw URLError(.notConnectedToInternet) }
            return (200, body)
        }
        let p = provider(t, clock: clock)
        guard case .fresh(let good, let at) = await p.lineSequence(lineID: "422", stationID: "490005184W", towards: nil) else { Issue.record("not fresh"); return }
        fail.value = true
        clock.advance(700) // past the sequence's ten-minute TTL
        let r = await p.lineSequence(lineID: "422", stationID: "490005184W", towards: nil)
        guard case .offline(let last, let since) = r else { Issue.record("\(r)"); return }
        #expect(last?.lineId == good.lineId && since == at)

        // Nothing ever fetched: offline, with nothing to show and no "last updated" time to claim.
        let cold = provider(FakeTransport { _ in throw URLError(.notConnectedToInternet) }, clock: clock)
        #expect(await cold.vehicleCalls(vehicleID: "1", line: "x") == .offline(lastGood: nil, since: nil))
    }

    // The cache drops answers over an hour old when any call succeeds. Offline after that must not
    // claim "since now" as if the network had just gone: there is no last-updated time, and none is given.
    @Test func offlineAfterTheOldAnswerWasPrunedClaimsNoTime() async throws {
        let clock = TestClock()
        let fail = LockedBox(false)
        let body = try brokerFixture("vehicle-calls")
        let t = FakeTransport { _ in
            if fail.value { throw URLError(.notConnectedToInternet) }
            return (200, body)
        }
        let p = provider(t, clock: clock)
        _ = await p.vehicleCalls(vehicleID: "A", line: "422")
        clock.advance(7200)
        _ = await p.vehicleCalls(vehicleID: "B", line: "422") // a success prunes A's two-hour-old answer
        fail.value = true
        clock.advance(60)
        #expect(await p.vehicleCalls(vehicleID: "A", line: "422") == .offline(lastGood: nil, since: nil))
        // B is still held, so it keeps its own fetch time.
        guard case .offline(let last, let since) = await p.vehicleCalls(vehicleID: "B", line: "422") else { Issue.record("B not offline"); return }
        #expect(last != nil && since == clock.now.addingTimeInterval(-60))
    }

    // A station called "Elephant & Castle", or names that contain the separators, must not share a cache entry.
    @Test func railCacheKeysKeepNamesApart() async throws {
        let t = FakeTransport { _ in (200, Data(#"[{"name":"Charlton"}]"#.utf8)) }
        let p = provider(t)
        _ = await p.railCalls(rid: "R1", upcoming: ["a", "b"], passed: [])
        _ = await p.railCalls(rid: "R1", upcoming: ["a,b"], passed: [])
        _ = await p.railCalls(rid: "R1", upcoming: ["a|b"], passed: [])
        _ = await p.railCalls(rid: "R1", upcoming: ["a"], passed: ["b"])
        _ = await p.railCalls(rid: "R1", upcoming: ["a&b"], passed: [])
        _ = await p.railCalls(rid: "R1", upcoming: ["Elephant & Castle"], passed: [])
        #expect(t.requests.count == 6) // none was served from another's entry
        _ = await p.railCalls(rid: "R1", upcoming: ["Elephant & Castle"], passed: [])
        #expect(t.requests.count == 6) // the same call still hits the cache
    }

    // Under contract 2 the sequence is the branch through the boarding station, in the direction of travel:
    // the boarding station is at `stationIndex`, the stops after it lead on to the terminus, chainage rising.
    @Test func lineSequenceRunsInTheDirectionOfTravel() async throws {
        let body = try brokerFixture("line-sequence-dlr-branch")
        let t = FakeTransport { _ in (200, body) }
        let p = provider(t)
        guard case .fresh(let seq, _) = await p.lineSequence(lineID: "dlr", stationID: "940GZZDLWHM", towards: "Woolwich Arsenal") else { Issue.record("not fresh"); return }
        #expect(t.requests[0].value(forHTTPHeaderField: "X-Client-Contract") == "2")
        #expect(t.requests[0].url?.query == "station=940GZZDLWHM&towards=Woolwich%20Arsenal")
        #expect(seq.stations[seq.stationIndex].id == "940GZZDLWHM")
        let ahead = seq.stations[seq.stationIndex...]
        #expect(ahead.first?.id == "940GZZDLWHM" && ahead.last?.id == "940GZZDLWLA")
        #expect(ahead.map(\.id) == ["940GZZDLWHM", "940GZZDLSTL", "940GZZDLCGT", "940GZZDLWSV", "940GZZDLPDK", "940GZZDLLCA", "940GZZDLKGV", "940GZZDLWLA"])
        let chainage = seq.stations.compactMap(\.chainage)
        #expect(chainage.count == seq.stations.count && zip(chainage, chainage.dropFirst()).allSatisfy { $0 < $1 })
    }

    @Test func withNothingToFallBackOnAFailureIsRefusedNeverEmpty() async {
        for (status, code) in [(502, "upstream"), (503, "upstream"), (429, "rateLimited"), (418, "http")] {
            let p = provider(FakeTransport { _ in (status, Data()) })
            guard case .refused(let reason) = await p.vehicleCalls(vehicleID: "305", line: "jubilee") else { Issue.record("\(status) was not refused"); continue }
            #expect(reason.code == code)
        }
        let timeout = provider(FakeTransport { _ in throw URLError(.timedOut) })
        #expect(await timeout.railCalls(rid: "R", upcoming: [], passed: []) == .refused(Reason("timedOut")))
        // A captive-portal page is not a list of calls.
        let portal = provider(FakeTransport { _ in (200, Data("<html>sign in</html>".utf8)) })
        guard case .refused(let r) = await portal.stationArrivals(stationID: "CTN", modes: nil) else { Issue.record("portal read as an answer"); return }
        #expect(r.code == "decoding")
    }

    // The broker saying "no" (404, 422) must not be papered over by an older answer.
    @Test func aRefusalBeatsAnOlderAnswer() async throws {
        let clock = TestClock()
        let status = LockedBox(200)
        let body = try brokerFixture("vehicle-calls")
        let t = FakeTransport { _ in (status.value, status.value == 200 ? body : Data()) }
        let p = provider(t, clock: clock)
        _ = await p.vehicleCalls(vehicleID: "305", line: "jubilee")
        clock.advance(30)
        status.value = 404
        #expect(await p.vehicleCalls(vehicleID: "305", line: "jubilee") == .refused(Reason("notFound")))
    }

    @Test func aGoodAnswerWithinItsTTLIsFreshAndNotRefetched() async throws {
        let clock = TestClock()
        let body = try brokerFixture("vehicle-calls")
        let t = FakeTransport { _ in (200, body) }
        let p = provider(t, clock: clock)
        guard case .fresh(_, let first) = await p.vehicleCalls(vehicleID: "305", line: "jubilee") else { Issue.record("not fresh"); return }
        clock.advance(4)
        guard case .fresh(_, let second) = await p.vehicleCalls(vehicleID: "305", line: "jubilee") else { Issue.record("not fresh"); return }
        #expect(t.requests.count == 1 && first == second)
    }

    @Test func idsThatCouldReachAnotherRouteAreRefusedWithoutARequest() async {
        let t = FakeTransport { _ in (200, Data("[]".utf8)) }
        let p = provider(t)
        #expect(await p.vehicleCalls(vehicleID: "../status", line: "x") == .refused(Reason("badRequest", detail: "bad vehicle id")))
        #expect(await p.railCalls(rid: "", upcoming: [], passed: []) == .refused(Reason("badRequest", detail: "bad service id")))
        #expect(t.requests.isEmpty)
    }

    // A pull to refresh that then fails still has the last good answer to fall back on.
    @Test func invalidatingKeepsTheLastGoodAnswer() async throws {
        let clock = TestClock()
        let cache = ResponseCache(now: { clock.now })
        _ = try await cache.value(for: "k", ttl: .seconds(5)) { 7 }
        await cache.invalidate("k")
        let last = await cache.lastGood(for: "k", as: Int.self)
        #expect(last?.value == 7 && last?.storedAt == clock.now)
        // ... but it is no longer served as fresh.
        let (v, outcome, _) = try await cache.value(for: "k", ttl: .seconds(5)) { 8 }
        #expect(v == 8 && outcome == .fetched)
    }

    @Test func fetchResultMapsToTheScreenStates() {
        let at = Date(timeIntervalSince1970: 0)
        #expect(FetchResult.fresh(1, asOf: at).loadState(now: at) == .loaded(1))
        #expect(FetchResult.stale(1, age: .seconds(5), because: Reason("x")).loadState(now: at) == .stale(1, age: .seconds(5)))
        #expect(FetchResult<Int>.refused(Reason("no_journey")).loadState(now: at) == .failed(Reason("no_journey")))
        #expect(FetchResult<Int>.offline(lastGood: nil, since: nil).loadState(now: at) == .offline(lastGood: nil, since: at))
        #expect(FetchResult.offline(lastGood: 1, since: Date(timeIntervalSince1970: 5)).loadState(now: at) == .offline(lastGood: 1, since: Date(timeIntervalSince1970: 5)))
        #expect(FetchResult.fresh([Int](), asOf: at).value == [])
        #expect(FetchResult<[Int]>.refused(Reason("x")).value == nil)
        #expect(FetchResult.fresh(2, asOf: at).map { $0 * 2 } == .fresh(4, asOf: at))
    }
}

@Suite("Unreadable boards through the feed")
struct UnreadableBoardFeedTests {
    private func feed(_ transport: some HTTPTransport, clock: TestClock) -> BoardFeed {
        BoardFeed(request: BoardRequest(stationID: "CTN"), provider: provider(transport, clock: clock), now: { clock.now }, sleep: never)
    }

    // R24 / P1-14: a board the app cannot read is a failure on screen, never "No departures".
    @Test func anAllUnreadableBoardIsFailedNotLoadedEmpty() async {
        let clock = TestClock()
        let json = #"{"board":"departures","generatedAt":"2026-10-14T08:00:00+01:00","rows":[{"line":1},{"mode":2}],"messages":[]}"#
        let f = feed(FakeTransport { _ in (200, Data(json.utf8)) }, clock: clock)
        await f.refresh()
        #expect(await f.current == .failed(Reason("decoding", detail: "all 2 rows unreadable")))
    }

    @Test func aGoodBoardThenAnUnreadableOneKeepsTheGoodOneMarkedStale() async throws {
        let clock = TestClock()
        let good = boardJSON([("R1", "1")])
        let bad = Data(#"{"board":"departures","generatedAt":"2026-10-14T08:00:00+01:00","rows":[{"line":1}],"messages":[]}"#.utf8)
        let serve = LockedBox(good)
        let f = feed(FakeTransport { _ in (200, serve.value) }, clock: clock)
        await f.refresh()
        guard case .loaded = await f.current else { Issue.record("not loaded"); return }
        clock.advance(30)
        serve.value = bad
        await f.refresh()
        let shown = await f.current
        guard case .stale(let d, let age) = shown else { Issue.record("\(shown)"); return }
        #expect(d.board.rows.count == 1 && age == .seconds(30))
    }
}

/// A value a test changes between calls.
final class LockedBox<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var _value: T
    init(_ value: T) { _value = value }
    var value: T {
        get { lock.withLock { _value } }
        set { lock.withLock { _value = newValue } }
    }
}

