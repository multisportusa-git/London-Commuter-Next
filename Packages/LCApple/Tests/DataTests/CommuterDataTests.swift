@testable import Domain
@testable import Application
@testable import Device
@testable import TestSupport
import Foundation
import Testing

// S3.1: the data layer, with the network replaced by FakeTransport.

/// A transport that answers from a handler and records every request. A
/// gate can hold responses back, so concurrent callers overlap.
final class FakeTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var _requests: [URLRequest] = []
    private let handler: @Sendable (URLRequest) throws -> (Int, Data)
    private let gate: AsyncStream<Void>?

    init(gate: AsyncStream<Void>? = nil, handler: @escaping @Sendable (URLRequest) throws -> (Int, Data)) {
        self.handler = handler
        self.gate = gate
    }

    var requests: [URLRequest] { lock.withLock { _requests } }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        lock.withLock { _requests.append(request) }
        if let gate {
            for await _ in gate { break }
        }
        let (status, body) = try handler(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        return (body, response)
    }
}

/// A clock tests move by hand.
final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var t = Date(timeIntervalSince1970: 1_791_000_000)
    var now: Date { lock.withLock { t } }
    func advance(_ seconds: Double) { lock.withLock { t = t.addingTimeInterval(seconds) } }
}

let endpoint = BrokerEndpoint(baseURL: URL(string: "https://broker.test")!, apiKeyHeader: "X-API-Key", apiKey: "test-key")

func boardJSON(_ rows: [(id: String, platform: String)] = [("R1", "1")], unavailable: Bool = false) -> Data {
    let r = rows.map { """
        {"line":"Southeastern","mode":"national-rail","platform":"\($0.platform)","destination":"London Cannon Street",
         "expectedAt":"2026-10-12T08:04:00+01:00","scheduledAt":"2026-10-12T08:04:00+01:00","secondsToArrive":240,
         "serviceId":"\($0.id)","directionEstimate":"Westbound"}
        """ }.joined(separator: ",")
    let flag = unavailable ? #","servicesUnavailable":true"# : ""
    return Data(#"{"board":"departures","generatedAt":"2026-10-12T08:00:02+01:00","rows":[\#(r)],"messages":[]\#(flag)}"#.utf8)
}

@Suite("Broker provider", .endsAHang)
struct BrokerProviderTests {
    @Test func boardRequestShapeAndKey() async throws {
        let t = FakeTransport { _ in (200, boardJSON()) }
        let p = BrokerProvider(endpoint: endpoint, transport: t)
        let b = try await p.board(BoardRequest(stationID: "CTN", kind: .arrivals, modes: "tube,bus"))
        #expect(b.value.rows.count == 1 && b.source == .liveNationalRail)
        #expect(try await p.board(BoardRequest(stationID: "940GZZLUNGW")).source == .liveTfL)
        let r = try #require(t.requests.first)
        #expect(r.url?.path == "/v1/stations/CTN/board")
        #expect(r.url?.query == "board=arrivals&modes=tube,bus")
        #expect(r.value(forHTTPHeaderField: "X-API-Key") == "test-key")
    }

    @Test func statusIsKeylessAndFallsBackToBaseline() async {
        let json = FakeTransport { _ in (200, Data(#"{"status":"ok","apiVersion":"1","capabilities":["arrivals","board","coaches"]}"#.utf8)) }
        let s = await BrokerProvider(endpoint: endpoint, transport: json).capabilities()
        #expect(s.has(.board) && s.has(.coaches) && !s.has(.reasons))
        #expect(json.requests.first?.value(forHTTPHeaderField: "X-API-Key") == nil)

        // A rollback broker answers plain "ok"; an unreachable one fails. Neither means "no capabilities".
        let plain = FakeTransport { _ in (200, Data("ok".utf8)) }
        #expect(await BrokerProvider(endpoint: endpoint, transport: plain).capabilities() == .baseline)
        let down = FakeTransport { _ in throw URLError(.notConnectedToInternet) }
        #expect(await BrokerProvider(endpoint: endpoint, transport: down).capabilities() == .baseline)
    }

    @Test func failuresAreTyped() async {
        let cases: [(Int, ProviderError)] = [
            (400, .badRequest), (401, .unauthorized), (404, .notFound), (429, .rateLimited),
            (502, .upstream(status: 502)), (418, .http(status: 418)),
        ]
        for (status, want) in cases {
            let p = BrokerProvider(endpoint: endpoint, transport: FakeTransport { _ in (status, Data()) })
            await #expect(throws: want) { try await p.board(BoardRequest(stationID: "CTN")) }
        }
        let offline = BrokerProvider(endpoint: endpoint, transport: FakeTransport { _ in throw URLError(.notConnectedToInternet) })
        await #expect(throws: ProviderError.offline) { try await offline.board(BoardRequest(stationID: "CTN")) }
        let timeout = BrokerProvider(endpoint: endpoint, transport: FakeTransport { _ in throw URLError(.timedOut) })
        await #expect(throws: ProviderError.timedOut) { try await timeout.board(BoardRequest(stationID: "CTN")) }
        // Phone online, broker unreachable: the broker's fault, not "Offline".
        let down = BrokerProvider(endpoint: endpoint, transport: FakeTransport { _ in throw URLError(.cannotConnectToHost) })
        await #expect(throws: ProviderError.transport("broker unreachable")) { try await down.board(BoardRequest(stationID: "CTN")) }
    }

    @Test func decodingFailureNamesTheField() async {
        let p = BrokerProvider(endpoint: endpoint, transport: FakeTransport { _ in (200, Data(#"{"board":"departures"}"#.utf8)) })
        do {
            _ = try await p.board(BoardRequest(stationID: "CTN"))
            Issue.record("decoded a board with no rows")
        } catch {
            guard case .decoding(let detail) = error else { Issue.record("\(error)"); return }
            #expect(detail.contains("generatedAt") || detail.contains("rows"))
        }
        let counts = await p.counter.snapshot().byEndpoint["board"]
        #expect(counts?.failures == 1 && counts?.lastError?.hasPrefix("decoding") == true)
    }

    // Two screens asking for the same board at once make one request; within
    // the TTL the next ask is a cache hit; after it, a new request.
    @Test func coalescingAndTTL() async throws {
        let (gate, open) = AsyncStream<Void>.makeStream()
        let t = FakeTransport(gate: gate) { _ in (200, boardJSON()) }
        let clock = TestClock()
        let p = BrokerProvider(endpoint: endpoint, transport: t, now: { clock.now })
        let req = BoardRequest(stationID: "LBG")
        async let a = p.board(req)
        async let b = p.board(req)
        // Open the gate only once one request is out and the other caller waits on it.
        while true {
            let waiting = await p.cache.waiting["board:\(req)"] ?? 0
            if t.requests.count >= 1 && waiting >= 1 { break }
            await Task.yield()
        }
        open.yield(); open.yield()
        let (ra, rb) = try await (a, b)
        #expect(t.requests.count == 1 && ra.asOf == rb.asOf)

        clock.advance(3)
        open.yield()
        let hit = try await p.board(req)
        #expect(t.requests.count == 1 && hit.asOf == ra.asOf) // cache hit keeps its fetch time
        clock.advance(3)
        open.yield()
        _ = try await p.board(req)
        #expect(t.requests.count == 2)

        let c = try #require(await p.counter.snapshot().byEndpoint["board"])
        #expect(c.requests == 2 && c.coalesced == 1 && c.cacheHits == 1)
    }
}

/// A provider whose answers a test scripts.
actor ScriptedProvider: TransitProvider {
    var answers: [Result<BoardWire, ProviderError>]
    private(set) var calls = 0
    private(set) var invalidations = 0
    let clock: TestClock?
    /// Calls whose answer waits for `release(call:)`.
    private var held: Set<Int> = []
    private var releases: [Int: CheckedContinuation<Void, Never>] = [:]
    /// The calls that have come and are held.
    nonisolated let heldNow = Watched<Set<Int>>([])
    init(_ answers: [Result<BoardWire, ProviderError>], clock: TestClock? = nil, hold: Set<Int> = []) {
        self.answers = answers
        self.clock = clock
        self.held = hold
    }
    func capabilities() async -> BrokerStatus { .baseline }
    func invalidate(_ request: BoardRequest) async { invalidations += 1 }
    func searchStations(_ query: String) async throws(ProviderError) -> [Station] { [] }
    func nearbyStations(lat: Double, lon: Double) async throws(ProviderError) -> [Station] { [] }
    func board(_ request: BoardRequest) async throws(ProviderError) -> Sourced<BoardWire> {
        calls += 1
        let call = calls
        let next = answers.count > 1 ? answers.removeFirst() : answers[0]
        if held.contains(call) {
            await withCheckedContinuation { releases[call] = $0; heldNow.update { _ = $0.insert(call) } }
        }
        return Sourced(try next.get(), source: .liveNationalRail, asOf: clock?.now ?? Date())
    }
    func release(call: Int) {
        releases.removeValue(forKey: call)?.resume()
    }
}

func wire(_ rows: [(id: String, platform: String)]) throws -> BoardWire {
    try JSONDecoder().decode(BoardWire.self, from: boardJSON(rows))
}

/// Sleeps until cancelled: the feed's timer never fires on its own, the
/// test drives polls with refresh().
let never: @Sendable (Duration) async throws -> Void = { _ in
    await Gate().wait()   // never opened
    throw CancellationError()
}

@Suite("Board feed", .endsAHang)
struct BoardFeedTests {
    @Test func offlineKeepsLastGoodWithItsTime() async throws {
        let clock = TestClock()
        let good = try wire([("R1", "1")])
        let p = ScriptedProvider([.success(good), .failure(.offline), .failure(.upstream(status: 502))], clock: clock)
        let feed = BoardFeed(request: BoardRequest(stationID: "CTN"), provider: p, now: { clock.now }, sleep: never)
        await feed.refresh()
        let fetched = clock.now
        #expect(await p.invalidations == 1) // pull to refresh bypasses the cache
        guard case .loaded(let d) = await feed.current else { Issue.record("not loaded"); return }
        #expect(d.board == good)

        clock.advance(60)
        await feed.refresh()
        guard case .offline(let last, let since) = await feed.current else { Issue.record("not offline"); return }
        #expect(last?.board == good && since == fetched)

        clock.advance(30)
        await feed.refresh()
        guard case .stale(let s, let age) = await feed.current else { Issue.record("not stale"); return }
        #expect(s.board == good && age == .seconds(90))
    }

    @Test func failureWithNothingToShowSaysWhy() async {
        let p = ScriptedProvider([.failure(.upstream(status: 502))])
        let feed = BoardFeed(request: BoardRequest(stationID: "CTN"), provider: p, now: { Date() }, sleep: never)
        await feed.refresh()
        #expect(await feed.current == .failed(Reason("upstream", detail: "HTTP 502")))
        let noNet = BoardFeed(request: BoardRequest(stationID: "CTN"), provider: ScriptedProvider([.failure(.offline)]), now: { Date() }, sleep: never)
        await noNet.refresh()
        guard case .offline(nil, _) = await noNet.current else { Issue.record("offline with nothing"); return }
    }

    @Test func platformChangeIsSeenAndKept() async throws {
        let clock = TestClock()
        let p = ScriptedProvider([
            .success(try wire([("R1", "1"), ("R2", "")])),
            .success(try wire([("R1", "4"), ("R2", "2")])), // R1 moved; R2 announced (not a change)
            .success(try wire([("R1", "4"), ("R2", "2")])),
            .success(try wire([("R2", "2")])),              // R1 gone
        ], clock: clock)
        let feed = BoardFeed(request: BoardRequest(stationID: "LBG"), provider: p, now: { clock.now }, sleep: never)
        await feed.refresh()
        clock.advance(10)
        await feed.refresh()
        let seen = clock.now
        #expect(await feed.current.value?.platformChanges == ["R1": PlatformChange(from: "1", to: "4", seenAt: seen)])
        clock.advance(10)
        await feed.refresh()
        #expect(await feed.current.value?.platformChanges["R1"]?.seenAt == seen)
        await feed.refresh()
        #expect(await feed.current.value?.platformChanges.isEmpty == true)
    }

    // One poller however many screens watch; none without a subscriber or in
    // the background.
    @Test func pollsOnlyWhileWatchedAndInForeground() async throws {
        let p = ScriptedProvider([.success(try wire([("R1", "1")]))])
        let feed = BoardFeed(request: BoardRequest(stationID: "CTN"), provider: p, now: { Date() }, sleep: never)
        #expect(await !feed.isPolling)
        let s1 = await feed.updates()
        let s2 = await feed.updates()
        let polling = await feed.isPolling
        let count = await feed.subscriberCount
        #expect(polling && count == 2)
        var it1 = s1.makeAsyncIterator()
        _ = await it1.next() // current state (loading)
        let first = await it1.next()
        #expect(first?.value != nil)
        #expect(await p.calls == 1) // two subscribers, one request

        await feed.setActive(false)
        #expect(await !feed.isPolling)
        await feed.setActive(true)
        #expect(await feed.isPolling)

        // The last subscriber leaving stops polling.
        _ = s2
        _ = s1
        _ = it1
    }

    @Test func lastUnsubscribeStopsPolling() async throws {
        let p = ScriptedProvider([.success(try wire([("R1", "1")]))])
        let feed = BoardFeed(request: BoardRequest(stationID: "CTN"), provider: p, now: { Date() }, sleep: never)
        let loop: Task<Void, Never>?
        do {
            let stream = await feed.updates()
            #expect(await feed.isPolling)
            loop = await feed.loop
            _ = stream
        }
        // The stream is released; its termination unsubscribes asynchronously, and that ends the loop.
        await loop?.value
        let polling = await feed.isPolling
        let count = await feed.subscriberCount
        #expect(!polling && count == 0)
    }

    // A slow poll that ends after a newer one must not overwrite it.
    @Test func olderResultIsDropped() async throws {
        let clock = TestClock()
        let p = ScriptedProvider([.success(try wire([("R1", "1")])), .success(try wire([("R1", "4")]))], clock: clock, hold: [1])
        let feed = BoardFeed(request: BoardRequest(stationID: "LBG"), provider: p, now: { clock.now }, sleep: never)
        async let slow: Void = feed.refresh()          // call 1, held
        await waitUntil { p.heldNow.value.contains(1) }
        await feed.refresh()                           // call 2, newer, publishes "4"
        await p.release(call: 1)
        await slow
        #expect(await feed.current.value?.board.rows.first?.platform == "4")
    }

    // Back from the background, an old board is shown as stale, not live.
    @Test func oldBoardIsStaleOnResume() async throws {
        let clock = TestClock()
        let p = ScriptedProvider([.success(try wire([("R1", "1")]))], clock: clock)
        let feed = BoardFeed(request: BoardRequest(stationID: "CTN"), provider: p, now: { clock.now }, sleep: never)
        await feed.refresh()
        await feed.setActive(false)
        clock.advance(3600)
        await feed.setActive(true)
        guard case .stale(_, let age) = await feed.current else { Issue.record("old board shown live"); return }
        #expect(age == .seconds(3600))
    }

    // A failure polling cannot fix stops the timer; refresh tries again.
    @Test func unauthorizedHaltsPolling() async throws {
        let p = ScriptedProvider([.failure(.unauthorized)])
        let feed = BoardFeed(request: BoardRequest(stationID: "CTN"), provider: p, now: { Date() }, sleep: { _ in })
        let stream = await feed.updates()
        await feed.loop?.value
        let polling = await feed.isPolling
        let calls = await p.calls
        #expect(!polling && calls == 1)
        _ = stream
    }

    @Test func hubSharesOneFeedPerBoard() async {
        let hub = BoardFeedHub(provider: ScriptedProvider([.failure(.offline)]), now: { Date() })
        async let x = hub.feed(for: BoardRequest(stationID: "CTN"))
        async let y = hub.feed(for: BoardRequest(stationID: "CTN"))
        let (a, b) = await (x, y)
        let c = await hub.feed(for: BoardRequest(stationID: "CTN", kind: .arrivals))
        #expect(a === b && a !== c)
    }
}

// R22: the feed keeps the last real estimate of each service across a poll that lost it ("Delayed").
@Suite("Board feed: last expected (R22)")
struct BoardFeedLastExpectedTests {
    private func row(estimate: String?, status: String) -> BoardWire {
        let json = """
        {"board":"departures","generatedAt":"2026-10-12T08:00:02+01:00","messages":[],"rows":[
         {"line":"Southeastern","mode":"national-rail","platform":"1","destination":"Cannon Street",
          "expectedAt":"\(estimate ?? "")","scheduledAt":"2026-10-12T08:04:00+01:00","secondsToArrive":240,
          "status":"\(status)","serviceId":"R1","directionEstimate":"Westbound"}]}
        """
        return try! JSONDecoder().decode(BoardWire.self, from: Data(json.utf8))
    }

    @Test func theLastEstimateSurvivesAPollThatLostIt() async {
        let clock = TestClock()
        let p = ScriptedProvider([
            .success(row(estimate: "2026-10-12T08:09:00+01:00", status: "Delayed")),
            .success(row(estimate: nil, status: "Delayed")),
            .failure(.offline),
            .success(row(estimate: nil, status: "Delayed")),
        ], clock: clock)
        let feed = BoardFeed(request: BoardRequest(stationID: "CTN"), provider: p, now: { clock.now }, sleep: never)
        let expected = DepartureFormatting.date(fromISO8601: "2026-10-12T08:09:00+01:00")
        await feed.refresh()
        #expect(await feed.current.value?.lastExpected["R1"] == expected)
        await feed.refresh()
        #expect(await feed.current.value?.lastExpected["R1"] == expected, "Darwin dropped the estimate; the app keeps the last one")
        await feed.refresh()    // offline: the last good board stays, with its memory
        #expect(await feed.current.value?.lastExpected["R1"] == expected)
        await feed.refresh()
        #expect(await feed.current.value?.lastExpected["R1"] == expected)
    }

    @Test func aServiceThatLeavesTheBoardIsForgotten() async throws {
        let p = ScriptedProvider([.success(row(estimate: "2026-10-12T08:09:00+01:00", status: "Delayed")), .success(try wire([("R2", "1")]))])
        let feed = BoardFeed(request: BoardRequest(stationID: "CTN"), provider: p, now: { Date() }, sleep: never)
        await feed.refresh()
        await feed.refresh()
        #expect(await feed.current.value?.lastExpected["R1"] == nil)
    }
}

// R11: "Platform Unknown" turning into a platform is an announcement, not a platform change.
@Suite("Board feed: placeholder platforms (R11)")
struct BoardFeedPlaceholderTests {
    @Test func aPlaceholderBecomingAPlatformIsNotAChange() async throws {
        let p = ScriptedProvider([
            .success(try wire([("R1", "Platform Unknown"), ("R2", "null"), ("R3", "2")])),
            .success(try wire([("R1", "4"), ("R2", "5"), ("R3", "6")])),
        ])
        let feed = BoardFeed(request: BoardRequest(stationID: "HHY"), provider: p, now: { Date() }, sleep: never)
        await feed.refresh()
        await feed.refresh()
        let changes = await feed.current.value?.platformChanges ?? [:]
        #expect(changes.keys.sorted() == ["R3"], "only the train that really moved platform: \(changes)")
    }
}

// R12: a tube time that flips +-60 s every poll is shown once; a real move shows at the next poll.
@Suite("Board feed: steady times (R12)")
struct BoardFeedSteadyTests {
    private func tube(_ expected: String) -> BoardWire {
        let json = """
        {"board":"departures","generatedAt":"2026-10-12T08:00:02+01:00","messages":[],"rows":[
         {"line":"Jubilee","mode":"tube","platform":"3","destination":"Stanmore","expectedAt":"\(expected)",
          "scheduledAt":"\(expected)","secondsToArrive":100,"vehicleId":"361"}]}
        """
        return try! JSONDecoder().decode(BoardWire.self, from: Data(json.utf8))
    }

    @Test func aFlippingMinuteIsShownOnceARealMoveOnTheNextPoll() async {
        let p = ScriptedProvider([
            .success(tube("2026-10-12T07:41:19Z")), .success(tube("2026-10-12T07:42:19Z")),
            .success(tube("2026-10-12T07:41:23Z")), .success(tube("2026-10-12T07:42:19Z")),
            .success(tube("2026-10-12T07:42:21Z")),
        ])
        let feed = BoardFeed(request: BoardRequest(stationID: "NGW"), provider: p, now: { Date() }, sleep: never)
        var shown: [Date?] = []
        for _ in 0..<5 {
            await feed.refresh()
            shown.append(await feed.current.value?.steadyExpected["Jubilee/361"])
        }
        let first = DepartureFormatting.date(fromISO8601: "2026-10-12T07:41:19Z")
        #expect(shown[0] == first && shown[1] == first && shown[2] == first && shown[3] == first, "the flip never showed: \(shown)")
        #expect(shown[4] == DepartureFormatting.date(fromISO8601: "2026-10-12T07:42:21Z"), "two polls running agree: it moved")
    }
}
