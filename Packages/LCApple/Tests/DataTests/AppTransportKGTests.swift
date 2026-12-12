@testable import Domain
@testable import Application
@testable import Device
import Foundation
import Testing

// KG (D1, D6, D7): the app's one transport under the DEBUG launch options, and recorded response headers.

@Suite("KG app transport: -replay, -qaOffline, recorded headers")
struct AppTransportKGTests {
    static func request(_ path: String) -> URLRequest { URLRequest(url: URL(string: "https://broker.test" + path)!) }

    static func corpus(_ files: [String: String]) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("kg-corpus-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (name, value) in files {
            try Data(value.utf8).write(to: dir.appendingPathComponent(name))
        }
        return dir
    }

    // D7
    @Test func aRecordedHeaderIsReturnedWithTheAnswer() async throws {
        let replay = ReplayTransport([.init(path: "v1/stations/CTN/arrivals", headers: ["X-Unavailable-Stops": "490001,490002"], json: "[]")])
        let (_, response) = try await replay.data(for: Self.request("/v1/stations/CTN/arrivals"))
        let http = try #require(response as? HTTPURLResponse)
        #expect(http.value(forHTTPHeaderField: "X-Unavailable-Stops") == "490001,490002")
        #expect(http.value(forHTTPHeaderField: "Content-Type") == "application/json")
    }

    @Test func anInjectedFaultDoesNotCarryTheRecordedHeaders() async throws {
        let replay = ReplayTransport([.init(path: "v1/x", headers: ["X-Unavailable-Stops": "1"], json: "[]")])
        replay.inject(.status(502))
        let (_, response) = try await replay.data(for: Self.request("/v1/x"))
        #expect((response as? HTTPURLResponse)?.value(forHTTPHeaderField: "X-Unavailable-Stops") == nil)
    }

    // D6
    @Test func qaOfflineFailsEveryCallAsNoNetworkEvenWithAReplay() async throws {
        for args in [["-qaOffline"], ["-qaOffline", "-replay", "/nonexistent"]] {
            let transport = AppTransport.make(launch: DebugLaunch(arguments: args), documents: nil)
            for path in ["/v1/stations/CTN/arrivals", "/v1/search?q=charlton", "/status"] {
                await #expect(throws: URLError(.notConnectedToInternet)) { _ = try await transport.data(for: Self.request(path)) }
            }
        }
    }

    @Test func noOptionIsTheSharedURLSession() {
        #expect(AppTransport.make(launch: DebugLaunch(arguments: []), documents: nil) as? URLSession === URLSession.shared)
        #expect(AppTransport.make(launch: DebugLaunch(arguments: ["-qaOffline", "no"]), documents: nil) as? URLSession === URLSession.shared)
    }

    // D1
    @Test func replayAnswersFromTheCorpusWithHeadersAndTimesMovedToNow() async throws {
        let dir = try Self.corpus([
            "replay.json": #"{"recordedAt": "2026-10-14T08:00:00Z"}"#,
            "arrivals.json": #"{"path": "/v1/stations/CTN/arrivals", "headers": {"X-Unavailable-Stops": "490001"}, "body": [{"line": "486", "expectedAt": "2026-10-14T08:05:00Z"}]}"#,
            "many.json": #"[{"path": "/v1/search", "query": {"q": "charlton"}, "body": ["hit"]}, {"path": "/v1/fail", "status": 503, "bodyText": "down"}]"#,
            "broken.json": "{not json",
        ])
        let now = try #require(ISO8601DateFormatter().date(from: "2026-10-20T22:00:00Z"))
        let launch = DebugLaunch(arguments: ["-replay", dir.path, "-now", "2026-10-20T22:00:00Z"])
        let transport = AppTransport.make(launch: launch, documents: nil)
        let (body, response) = try await transport.data(for: Self.request("/v1/stations/CTN/arrivals"))
        let http = try #require(response as? HTTPURLResponse)
        #expect(http.statusCode == 200)
        #expect(http.value(forHTTPHeaderField: "X-Unavailable-Stops") == "490001")
        let row = try #require((try JSONSerialization.jsonObject(with: body) as? [[String: Any]])?.first)
        #expect((row["expectedAt"] as? String).flatMap(DepartureFormatting.date(fromISO8601:)) == now.addingTimeInterval(300))
        let (hit, _) = try await transport.data(for: Self.request("/v1/search?q=charlton"))
        #expect(String(decoding: hit, as: UTF8.self) == #"["hit"]"#)
        let (down, failed) = try await transport.data(for: Self.request("/v1/fail"))
        #expect((failed as? HTTPURLResponse)?.statusCode == 503 && String(decoding: down, as: UTF8.self) == "down")
        let corpus = try ReplayCorpus.load(directory: dir)
        #expect(corpus.skipped == ["broken.json"])
    }

    @Test func aCallNothingWasRecordedForIs404AndAMissingCorpusNeverReachesTheNetwork() async throws {
        let docs = try Self.corpus(["unused.json": #"{"path": "/v1/x", "body": []}"#])
        for args in [["-replay", "missing-folder"], ["-replay", ""]] {
            let transport = AppTransport.make(launch: DebugLaunch(arguments: args), documents: docs)
            let replay = try #require(transport as? ReplayTransport, "a -replay launch never falls back to the live broker")
            let (_, response) = try await replay.data(for: Self.request("/v1/stations/CTN/board"))
            #expect((response as? HTTPURLResponse)?.statusCode == 404)
            #expect(replay.unmatched == ["/v1/stations/CTN/board"])
        }
    }

    @Test func aRelativeCorpusIsUnderDocuments() async throws {
        let docs = try Self.corpus([:])
        let sub = docs.appendingPathComponent("rides-a", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        try Data(#"{"path": "/status", "body": {"ok": true}}"#.utf8).write(to: sub.appendingPathComponent("s.json"))
        let transport = AppTransport.make(launch: DebugLaunch(arguments: ["-replay", "rides-a"]), documents: docs)
        let (_, response) = try await transport.data(for: Self.request("/status"))
        #expect((response as? HTTPURLResponse)?.statusCode == 200)
    }
}

// KG review (REVIEW-KG.md findings 1, 4, 8): -replay times follow the app's clock, odd corpus values are read or the file is
// listed as skipped (never a silent mismatch), and `-replay ""` is an empty corpus, not the whole Documents folder.
@Suite("KG review: -replay clock, corpus values, empty -replay")
struct AppTransportKGReviewTests {
    @Test func replayTimesFollowTheAppClockIncludingQaHour() async throws {
        let dir = try AppTransportKGTests.corpus([
            "replay.json": #"{"recordedAt": "2026-10-14T08:00:00Z"}"#,
            "arrivals.json": #"{"path": "/v1/stations/CTN/arrivals", "body": [{"line": "486", "expectedAt": "2026-10-14T08:05:00Z"}]}"#,
        ])
        let pinned = try #require(ISO8601DateFormatter().date(from: "2026-10-20T12:00:00Z"))
        let transport = AppTransport.make(launch: DebugLaunch(arguments: ["-replay", dir.path, "-now", "2026-10-20T12:00:00Z", "-qaHour", "18"]),
                                          documents: nil)
        let (body, _) = try await transport.data(for: AppTransportKGTests.request("/v1/stations/CTN/arrivals"))
        let row = try #require((try JSONSerialization.jsonObject(with: body) as? [[String: Any]])?.first)
        let appNow = Clock(fixed: pinned, hourOverride: 18).now()
        #expect((row["expectedAt"] as? String).flatMap(DepartureFormatting.date(fromISO8601:)) == appNow.addingTimeInterval(300),
                "the recorded morning is moved to the app's now (18:00 under -qaHour), as the trip's clock reads it")
    }

    @Test func oddCorpusValuesAreReadOrTheFileIsListedAsSkipped() async throws {
        let dir = try AppTransportKGTests.corpus([
            "mixed.json": #"[{"path": "/v1/a", "query": {"n": 3}, "headers": {"X-Count": 2, "X-Live": true}, "body": []}, {"path": "/v1/b", "query": ["x"], "body": []}, {"path": "/v1/c", "headers": {"X-Bad": {"nested": 1}}, "body": []}, {"path": "/v1/d?q=1", "body": []}]"#,
        ])
        let corpus = try ReplayCorpus.load(directory: dir)
        #expect(corpus.recordings.map(\.path) == ["/v1/a"], "a query or header that is not flat, or a path with a query in it, is not a recording")
        #expect(corpus.skipped == ["mixed.json"])
        #expect(corpus.recordings.first?.query == ["n": "3"])
        let transport = AppTransport.make(launch: DebugLaunch(arguments: ["-replay", dir.path]), documents: nil)
        let (_, response) = try await transport.data(for: AppTransportKGTests.request("/v1/a?n=3"))
        let http = try #require(response as? HTTPURLResponse)
        #expect(http.statusCode == 200)
        #expect(http.value(forHTTPHeaderField: "X-Count") == "2")
        #expect(http.value(forHTTPHeaderField: "X-Live") == "true")
    }

    @Test func anEmptyReplayValueIsAnEmptyCorpusNotTheDocumentsFolder() async throws {
        let docs = try AppTransportKGTests.corpus(["stray.json": #"{"path": "/v1/x", "body": []}"#])
        for raw in ["", "  "] {
            let replay = try #require(AppTransport.make(launch: DebugLaunch(arguments: ["-replay", raw]), documents: docs) as? ReplayTransport)
            let (_, response) = try await replay.data(for: AppTransportKGTests.request("/v1/x"))
            #expect((response as? HTTPURLResponse)?.statusCode == 404)
        }
    }
}
