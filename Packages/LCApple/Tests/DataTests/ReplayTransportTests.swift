#if DEBUG
@testable import Domain
@testable import Application
@testable import Device
import Foundation
import Testing

// The replay transport (D7, A6): recorded broker answers, moved in time, with failures injected.

@Suite("Replay transport")
struct ReplayTransportTests {
    private func replay(_ extra: [ReplayTransport.Recording] = [], offset: TimeInterval = 0) throws -> ReplayTransport {
        ReplayTransport([
            .init(path: "/v1/stations/CTN/board", body: try brokerFixture("board-rail")),
            .init(path: "/v1/stations/940GZZLUNGW/board", body: try brokerFixture("board-tfl")),
            .init(path: "/v1/vehicles/LJ15JWK/calls", query: ["line": "422"], body: try brokerFixture("vehicle-calls")),
            .init(path: "/v1/lines/422/sequence", status: 422, body: try brokerFixture("journey-no-journey")),
        ] + extra, timeOffset: offset)
    }

    @Test func answersFromRecordingsByPathAndQuery() async throws {
        let t = try replay()
        let p = provider(t)
        #expect(try await p.board(BoardRequest(stationID: "CTN")).value.rows.count == 5)
        #expect(await p.vehicleCalls(vehicleID: "LJ15JWK", line: "422").value?.count == 2)
        // A different query does not match a recording made with one; nothing recorded is loud.
        let other = await p.vehicleCalls(vehicleID: "LJ15JWK", line: "999")
        #expect(other == .refused(Reason("notFound")))
        #expect(t.unmatched == ["/v1/vehicles/LJ15JWK/calls?line=999"])
        #expect(t.requests.count == 3)
        // R127 (Change 162): a placeholder train number ("000") is never asked for: TfL answers with every "000" train.
        #expect(await p.vehicleCalls(vehicleID: "000", line: "metropolitan") == .refused(Reason("badRequest", detail: "placeholder vehicle id")))
        #expect(t.requests.count == 3)
        // A recorded refusal replays as one.
        guard case .refused(let r) = await p.lineSequence(lineID: "422", stationID: "x", towards: nil) else { Issue.record("not refused"); return }
        #expect(r.code == "no_journey")
    }

    @Test func aPathOnlyRecordingMatchesAnyQueryAndTheLatestWins() async throws {
        let t = ReplayTransport([
            .init(path: "v1/stations/search", json: #"[{"id":"A","name":"First"}]"#),
            .init(path: "v1/stations/search", json: #"[{"id":"B","name":"Second"}]"#),
        ])
        #expect(try await provider(t).searchStations("anything").map(\.id) == ["B"])
    }

    @Test func movesEveryTimestampKeepingItsForm() async throws {
        let json = #"{"a":"2026-10-14T08:13:00+01:00","b":"2026-10-14T07:13:00Z","c":"2026-10-14T08:13:00","d":"2026-10-14T07:13:00.250Z","e":"not a time"}"#
        let t = ReplayTransport([.init(path: "/x", json: json)], timeOffset: 3600)
        var req = URLRequest(url: URL(string: "https://broker.test/x")!)
        req.httpMethod = "GET"
        let (data, _) = try await t.data(for: req)
        let moved = try #require(try JSONSerialization.jsonObject(with: data) as? [String: String])
        #expect(moved["a"] == "2026-10-14T09:13:00+01:00")
        #expect(moved["b"] == "2026-10-14T08:13:00Z")
        #expect(moved["c"] == "2026-10-14T09:13:00")
        #expect(moved["d"] == "2026-10-14T08:13:00.250Z")
        #expect(moved["e"] == "not a time")
    }

    @Test func replayedTimesCanBeMovedToNow() async throws {
        let t = try replay(offset: 24 * 3600)
        let p = provider(t)
        let b = try await p.board(BoardRequest(stationID: "CTN")).value
        #expect(b.generatedAt == "2026-10-13T08:00:02+01:00")
        #expect(b.rows[0].expectedAt == "2026-10-13T08:04:00+01:00")
    }

    @Test func injectedFailuresCome() async throws {
        let t = try replay()
        let p = provider(t)
        let req = BoardRequest(stationID: "CTN")

        t.inject(.status(502), on: "/board", times: 1)
        await #expect(throws: ProviderError.upstream(status: 502)) { try await p.board(req) }
        await p.invalidate(req)
        #expect(try await p.board(req).value.rows.count == 5) // the fault was for one request only

        t.inject(.offline)
        await p.invalidate(req)
        await #expect(throws: ProviderError.offline) { try await p.board(req) }
        t.clearFaults()

        t.inject(.timeout)
        await p.invalidate(req)
        await #expect(throws: ProviderError.timedOut) { try await p.board(req) }
        t.clearFaults()

        t.inject(.truncated)
        await p.invalidate(req)
        do {
            _ = try await p.board(req)
            Issue.record("a truncated body decoded")
        } catch {
            guard case .decoding = error else { Issue.record("\(error)"); return }
        }
        t.clearFaults()

        t.inject(.html)
        await p.invalidate(req)
        do {
            _ = try await p.board(req)
            Issue.record("a portal page decoded")
        } catch {
            guard case .decoding = error else { Issue.record("\(error)"); return }
        }
    }

    // "Drop etd": Darwin loses the estimate and the board still decodes, with no estimate.
    @Test func droppedAndNulledFieldsDoNotBreakTheBoard() async throws {
        let t = try replay()
        let p = provider(t)
        t.inject(.dropField("expectedAt"), on: "/board", times: 1)
        let dropped = try await p.board(BoardRequest(stationID: "CTN")).value
        #expect(dropped.rows.count == 5 && dropped.droppedRows == 0 && dropped.rows.allSatisfy { $0.expectedAt.isEmpty })

        await p.invalidate(BoardRequest(stationID: "CTN"))
        t.inject(.nullField("platform"), on: "/board", times: 1)
        let nulled = try await p.board(BoardRequest(stationID: "CTN")).value
        #expect(nulled.rows.count == 5 && nulled.rows.allSatisfy { $0.platform.isEmpty })
    }

    // The whole chain: a good answer, then the broker failing, reads as stale with its age.
    @Test func aBrokerFaultAfterAGoodAnswerIsStaleThroughTheProvider() async throws {
        let clock = TestClock()
        let t = try replay()
        let p = provider(t, clock: clock)
        guard case .fresh(let good, _) = await p.vehicleCalls(vehicleID: "LJ15JWK", line: "422") else { Issue.record("not fresh"); return }
        clock.advance(45)
        t.inject(.status(502))
        #expect(await p.vehicleCalls(vehicleID: "LJ15JWK", line: "422") == .stale(good, age: .seconds(45), because: Reason("upstream", detail: "HTTP 502")))
        t.clearFaults()
        t.inject(.offline)
        let r = await p.vehicleCalls(vehicleID: "LJ15JWK", line: "422")
        guard case .offline(let last, _) = r else { Issue.record("\(r)"); return }
        #expect(last == good)
    }
}

#endif
