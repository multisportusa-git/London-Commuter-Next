@testable import Domain
@testable import Application
@testable import Device
import Foundation
import Testing

// L2R (25 Oct ride replay on the phone): a `-replay` corpus held ONE answer per request, so a recorded ride's vehicle
// calls never moved and the trip's stops stayed at the boarding stop for the whole replayed ride (486, N472 on JB's
// phone). A recording may now carry `at` (seconds after the corpus starts, i.e. app launch): the answer due by the
// transport's clock is the one with the latest `at` not after it, so the ride's calls play back in step with its GPS.

@Suite("L2R replay: timed recordings play back in order")
struct ReplayTimedRecordingsL2RTests {
    final class Ticker: @unchecked Sendable {
        var now: Date
        init(_ now: Date) { self.now = now }
    }

    static func request(_ path: String) -> URLRequest { URLRequest(url: URL(string: "https://broker.test" + path)!) }

    static func body(_ replay: ReplayTransport, _ path: String) async throws -> String {
        let (data, _) = try await replay.data(for: request(path))
        return String(decoding: data, as: UTF8.self)
    }

    @Test func theAnswerDueByTheClockIsServed() async throws {
        let t = Ticker(Date(timeIntervalSince1970: 1_000_000))
        let replay = ReplayTransport([
            .init(path: "/v1/vehicles/V1/calls", at: 0, json: #"["a"]"#),
            .init(path: "/v1/vehicles/V1/calls", at: 30, json: #"["b"]"#),
            .init(path: "/v1/vehicles/V1/calls", at: 60, json: #"["c"]"#),
        ], now: { t.now })
        #expect(try await Self.body(replay, "/v1/vehicles/V1/calls") == #"["a"]"#)
        t.now += 29
        #expect(try await Self.body(replay, "/v1/vehicles/V1/calls") == #"["a"]"#)
        t.now += 1
        #expect(try await Self.body(replay, "/v1/vehicles/V1/calls") == #"["b"]"#)
        t.now += 500
        #expect(try await Self.body(replay, "/v1/vehicles/V1/calls") == #"["c"]"#)
    }

    @Test func beforeTheFirstTimedAnswerTheEarliestIsServedNever404() async throws {
        let t = Ticker(Date(timeIntervalSince1970: 1_000_000))
        let replay = ReplayTransport([
            .init(path: "/v1/x", at: 20, json: #"["late"]"#),
            .init(path: "/v1/x", at: 10, json: #"["early"]"#),
        ], now: { t.now })
        let (data, response) = try await replay.data(for: Self.request("/v1/x"))
        #expect((response as? HTTPURLResponse)?.statusCode == 200)
        #expect(String(decoding: data, as: UTF8.self) == #"["early"]"#)
    }

    @Test func untimedRecordingsKeepTheLaterOneWins() async throws {
        let replay = ReplayTransport([.init(path: "/v1/x", json: #"[1]"#), .init(path: "/v1/x", json: #"[2]"#)])
        #expect(try await Self.body(replay, "/v1/x") == "[2]")
    }

    @Test func aQueryMatchStillBeatsAPathOnlyMatchAmongDueAnswers() async throws {
        let t = Ticker(Date(timeIntervalSince1970: 1_000_000))
        let replay = ReplayTransport([
            .init(path: "/v1/s", query: ["q": "a"], at: 0, json: #"["qa0"]"#),
            .init(path: "/v1/s", at: 5, json: #"["any5"]"#),
            .init(path: "/v1/s", query: ["q": "a"], at: 10, json: #"["qa10"]"#),
        ], now: { t.now })
        t.now += 6
        #expect(try await Self.body(replay, "/v1/s?q=a") == #"["qa0"]"#)
        #expect(try await Self.body(replay, "/v1/s?q=b") == #"["any5"]"#)
        t.now += 10
        #expect(try await Self.body(replay, "/v1/s?q=a") == #"["qa10"]"#)
    }

    @Test func theCorpusLoaderReadsAt() throws {
        let ok = try #require(ReplayCorpus.recording(["path": "/v1/x", "at": 42.5, "body": [1]]))
        #expect(ok.at == 42.5)
        #expect(ReplayCorpus.recording(["path": "/v1/x", "body": [1]])?.at == nil)
        // A bad `at` (not a finite number >= 0) is not a recording: the file is listed as skipped, never a crash.
        #expect(ReplayCorpus.recording(["path": "/v1/x", "at": "soon", "body": [1]]) == nil)
        #expect(ReplayCorpus.recording(["path": "/v1/x", "at": -1, "body": [1]]) == nil)
    }

    // Review of #494 (K85): the `at` timeline runs on the wall clock, never the app Clock (frozen by -now / -qaHour).
    @Test func timedAnswersAdvanceThroughAppTransportEvenUnderNow() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("l2r-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(#"[{"path": "/v1/v", "at": 0, "body": ["a"]}, {"path": "/v1/v", "at": 30, "body": ["b"]}]"#.utf8)
            .write(to: dir.appendingPathComponent("v.json"))
        let t = Ticker(Date(timeIntervalSince1970: 2_000_000))
        let transport = AppTransport.make(launch: DebugLaunch(arguments: ["-replay", dir.path, "-now", "2026-10-25T08:00:00Z"]),
                                          documents: nil, wallClock: { t.now })
        let replay = try #require(transport as? ReplayTransport)
        #expect(try await Self.body(replay, "/v1/v") == #"["a"]"#)
        t.now += 31
        #expect(try await Self.body(replay, "/v1/v") == #"["b"]"#)
    }

    @Test func aMalformedAtInACorpusFileIsListedAsSkipped() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("l2r-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(#"[{"path": "/v1/v", "at": "soon", "body": []}, {"path": "/v1/w", "at": 5, "body": []}]"#.utf8)
            .write(to: dir.appendingPathComponent("bad.json"))
        try Data(#"[]"#.utf8).write(to: dir.appendingPathComponent("empty.json"))
        try Data(#"{"path": "/v1/x", "at": true, "body": []}"#.utf8).write(to: dir.appendingPathComponent("bool.json"))
        let corpus = try ReplayCorpus.load(directory: dir)
        #expect(Set(corpus.skipped) == ["bad.json", "empty.json", "bool.json"])
        #expect(corpus.recordings.map(\.path) == ["/v1/w"])
    }

    @Test func booleanNaNAndHugeAtAreNotRecordings() {
        #expect(ReplayCorpus.recording(["path": "/v1/x", "at": true, "body": [1]]) == nil)
        #expect(ReplayCorpus.recording(["path": "/v1/x", "at": NSNumber(value: Double.nan), "body": [1]]) == nil)
        #expect(ReplayCorpus.recording(["path": "/v1/x", "at": NSNumber(value: Double.infinity), "body": [1]]) == nil)
        // More than a week after launch can never be a replayed ride's moment: not a recording.
        #expect(ReplayCorpus.recording(["path": "/v1/x", "at": 1e300, "body": [1]]) == nil)
        let week: Double = 7 * 24 * 3600
        let atWeek = ReplayCorpus.recording(["path": "/v1/x", "at": week, "body": [1]])
        #expect(atWeek?.at == week)
        #expect(ReplayCorpus.recording(["path": "/v1/x", "at": week + 1, "body": [1]]) == nil)
    }

    @Test func aClockThatGoesBackKeepsTheStartAnswer() async throws {
        let t = Ticker(Date(timeIntervalSince1970: 1_000_000))
        let replay = ReplayTransport([.init(path: "/v1/x", json: #"["u"]"#), .init(path: "/v1/x", at: 10, json: #"["t"]"#)],
                                     now: { t.now })
        t.now -= 3600
        #expect(try await Self.body(replay, "/v1/x") == #"["u"]"#)
        t.now += 3600 + 10
        #expect(try await Self.body(replay, "/v1/x") == #"["t"]"#)
    }

    @Test func noneDueFallsBackToTheEarliestTimedAnswerForThatQuery() async throws {
        let t = Ticker(Date(timeIntervalSince1970: 1_000_000))
        let replay = ReplayTransport([
            .init(path: "/v1/s", query: ["q": "b"], at: 5, json: #"["b5"]"#),
            .init(path: "/v1/s", query: ["q": "a"], at: 40, json: #"["a40"]"#),
            .init(path: "/v1/s", query: ["q": "a"], at: 20, json: #"["a20"]"#),
        ], now: { t.now })
        #expect(try await Self.body(replay, "/v1/s?q=a") == #"["a20"]"#)
        let (_, r) = try await replay.data(for: Self.request("/v1/s?q=c"))
        #expect((r as? HTTPURLResponse)?.statusCode == 404)
    }
}
