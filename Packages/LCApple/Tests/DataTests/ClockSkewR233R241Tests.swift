@testable import Domain
@testable import Application
@testable import Device
import Foundation
import Testing

// L0 phase 3, lane D.
// R233: the phone clock stepped back. `ResponseCache` treated a negative age as fresh and `BoardFeed.initialWait` slept the
// whole jump: the board froze labelled live until the clock caught up.
// R241: the phone clock fast (or slow). The broker's response `Date` header is read; the offset moves the board's own
// time onto the phone's clock, so a clock two minutes fast no longer marks every board stale (R160's 120 s rule).

private final class DatedTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var _server: Date
    private var _dateHeader: Bool = true
    private var _count = 0
    private var _body: (Date) -> Data
    init(server: Date, body: @escaping (Date) -> Data) { _server = server; _body = body }
    var server: Date { get { lock.withLock { _server } } set { lock.withLock { _server = newValue } } }
    var dateHeader: Bool { get { lock.withLock { _dateHeader } } set { lock.withLock { _dateHeader = newValue } } }
    var count: Int { lock.withLock { _count } }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        lock.withLock { _count += 1 }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "GMT")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        var headers: [String: String] = [:]
        if dateHeader { headers["Date"] = f.string(from: server) }
        return (_body(server), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: headers)!)
    }
}

private let iso: @Sendable (Date) -> String = { d in
    let f = ISO8601DateFormatter()
    return f.string(from: d)
}

/// A board the broker generated `age` seconds before `server`.
private func body(server: Date, age: Double) -> Data {
    Data(#"{"board":"departures","generatedAt":"\#(iso(server.addingTimeInterval(-age)))","rows":[],"messages":[]}"#.utf8)
}

@Suite("Clock steps and skew (R233, R241)")
struct ClockSkewR233R241Tests {
    // MARK: R233

    /// F1: a clock stepped back makes every stored age negative: nothing is served as fresh from it.
    @Test func aStoredAnswerFromTheFutureIsNotFresh() async throws {
        let clock = TestClock()
        let cache = ResponseCache(now: { clock.now })
        let calls = CallCount()
        _ = try await cache.value(for: "k", ttl: .seconds(10)) { calls.bump() }
        clock.advance(-3600)
        let (_, outcome, _) = try await cache.value(for: "k", ttl: .seconds(10)) { calls.bump() }
        #expect(outcome == .fetched, "an answer stored an hour in the future was served as a cache hit")
        #expect(calls.value == 2)
    }

    /// F2: a feed restarted after the clock stepped back polls within an interval, never sleeps the jump.
    @Test func aFeedRestartedAfterTheClockSteppedBackPollsWithinOneInterval() async throws {
        let clock = TestClock()
        let p = ScriptedProvider([.success(try wire([("R1", "1")]))], clock: clock)
        let slept = Sleeps()
        let feed = BoardFeed(request: BoardRequest(stationID: "CTN"), provider: p, interval: .seconds(10), now: { clock.now },
                             sleep: { d in slept.add(d); throw CancellationError() })
        await feed.refresh()
        clock.advance(-3600)
        let updates = await feed.updates()   // held to the end: a dropped stream unsubscribes and stops the loop
        try await Task.sleep(for: .milliseconds(200))
        let first = try #require(slept.first)
        #expect(first <= .seconds(10), "slept \(first) after a clock step of an hour")
        withExtendedLifetime(updates) {}
    }

    /// F3: the board on screen after the step is not labelled live.
    @Test func aBoardFetchedInTheFutureIsNotShownLive() async throws {
        let clock = TestClock()
        let p = ScriptedProvider([.success(try wire([("R1", "1")]))], clock: clock)
        let feed = BoardFeed(request: BoardRequest(stationID: "CTN"), provider: p, now: { clock.now }, sleep: never)
        await feed.refresh()
        clock.advance(-3600)
        if case .loaded = await feed.current { Issue.record("a board from an hour in the future is live") }
    }

    // MARK: R241

    @Test func theOffsetRule() {
        let phone = Date(timeIntervalSince1970: 1_791_000_000)
        #expect(ClockOffset.estimate(serverDate: phone.addingTimeInterval(-180), phoneNow: phone) == -180, "phone 3 min fast")
        #expect(ClockOffset.estimate(serverDate: phone.addingTimeInterval(240), phoneNow: phone) == 240, "phone 4 min slow")
        #expect(ClockOffset.estimate(serverDate: phone.addingTimeInterval(-3), phoneNow: phone) == 0, "noise is no skew")
        #expect(ClockOffset.estimate(serverDate: phone.addingTimeInterval(14), phoneNow: phone) == 0)
        #expect(ClockOffset.estimate(serverDate: phone.addingTimeInterval(-7200), phoneNow: phone) == nil, "two hours is no reading to trust")
        #expect(ClockOffset.estimate(serverDate: nil, phoneNow: phone) == nil)
    }

    @Test func dataAsOfIsOnThePhonesClock() throws {
        let phone = Date(timeIntervalSince1970: 1_791_000_000)
        let server = phone.addingTimeInterval(-180)       // the phone is 3 min fast
        let wire = try JSONDecoder().decode(BoardWire.self, from: body(server: server, age: 30))
        var data = BoardData(board: wire, source: .liveTfL, fetchedAt: phone, platformChanges: [:])
        #expect(data.wasStaleAtFetch, "precondition: without the offset the board looks 210 s old")
        data.clockOffset = -180
        #expect(!data.wasStaleAtFetch)
        #expect(abs(data.ageAtFetch - 30) < 1.5, "age \(data.ageAtFetch)")
    }

    /// F4: the whole path: a fast phone clock, data 30 s old by the broker's clock: live, not stale.
    @Test func aFastPhoneClockDoesNotMakeTheBoardStale() async throws {
        let clock = TestClock()
        let server = clock.now.addingTimeInterval(-180)
        let t = DatedTransport(server: server) { body(server: $0, age: 30) }
        let p = BrokerProvider(endpoint: endpoint, transport: t, now: { clock.now })
        let feed = BoardFeed(request: BoardRequest(stationID: "CTN"), provider: p, now: { clock.now }, sleep: never)
        await feed.refresh()
        guard case .loaded(let d) = await feed.current else { Issue.record("a fast phone clock made the board stale: \(await feed.current)"); return }
        #expect(abs(d.clockOffset + 180) < 2)
    }

    /// F5: a slow phone clock: data 130 s old by the broker's clock is stale, as it should be.
    @Test func aSlowPhoneClockStillFlagsOldData() async throws {
        let clock = TestClock()
        let server = clock.now.addingTimeInterval(240)
        let t = DatedTransport(server: server) { body(server: $0, age: 130) }
        let p = BrokerProvider(endpoint: endpoint, transport: t, now: { clock.now })
        let feed = BoardFeed(request: BoardRequest(stationID: "CTN"), provider: p, now: { clock.now }, sleep: never)
        await feed.refresh()
        guard case .stale = await feed.current else { Issue.record("old data on a slow clock was shown live: \(await feed.current)"); return }
    }

    /// F6: no Date header: no offset, the board as before.
    @Test func noDateHeaderMeansNoOffset() async throws {
        let clock = TestClock()
        let server = clock.now
        let t = DatedTransport(server: server) { body(server: $0, age: 30) }
        t.dateHeader = false
        let p = BrokerProvider(endpoint: endpoint, transport: t, now: { clock.now })
        _ = try await p.board(BoardRequest(stationID: "CTN"))
        #expect(p.clockOffset == 0)
        #expect(!p.clockUnknown)
    }

    /// F7 (review B1): a readable Date header two hours off is a clock nobody can trust: said so, and carried to the board.
    @Test func aClockTwoHoursOutIsUnknownNotGuessed() async throws {
        let clock = TestClock()
        let server = clock.now.addingTimeInterval(-7200)
        let t = DatedTransport(server: server) { body(server: $0, age: 30) }
        let p = BrokerProvider(endpoint: endpoint, transport: t, now: { clock.now })
        let feed = BoardFeed(request: BoardRequest(stationID: "CTN"), provider: p, now: { clock.now }, sleep: never)
        await feed.refresh()
        #expect(p.clockUnknown)
        guard case .loaded(let d) = await feed.current else { return }
        #expect(d.clockUnknown)
    }

    /// F8: a later good reading makes the clock known again; a missing header changes nothing.
    @Test func aGoodReadingAfterAnUnknownOneIsKnownAgain() async throws {
        let clock = TestClock()
        let t = DatedTransport(server: clock.now.addingTimeInterval(-7200)) { body(server: $0, age: 30) }
        let p = BrokerProvider(endpoint: endpoint, transport: t, now: { clock.now })
        _ = try await p.board(BoardRequest(stationID: "CTN"))
        #expect(p.clockUnknown)
        clock.advance(600)
        t.dateHeader = false
        _ = try await p.board(BoardRequest(stationID: "CTN"))
        #expect(p.clockUnknown, "a missing header is no reading")
        clock.advance(600)
        t.dateHeader = true
        t.server = clock.now.addingTimeInterval(-180)
        _ = try await p.board(BoardRequest(stationID: "CTN"))
        #expect(!p.clockUnknown)
        #expect(p.clockOffset == -180)
    }
}

private final class CallCount: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    var value: Int { lock.withLock { n } }
    func bump() -> Int { lock.withLock { n += 1; return n } }
}

private final class Sleeps: @unchecked Sendable {
    private let lock = NSLock()
    private var all: [Duration] = []
    func add(_ d: Duration) { lock.withLock { all.append(d) } }
    var first: Duration? { lock.withLock { all.first } }
}
