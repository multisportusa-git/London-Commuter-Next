@testable import Domain
@testable import Application
@testable import Device
import Foundation
import Testing
import TestSupport

// K84-Q3: the committed Charlton rail-board corpus (docs/qa/replay-rail-board-ctn/) loads under `-replay`, and answers a
// non-empty board whose calling points all have coordinates, so QA need not hand-build one for night or empty boards.

@Suite("K84-Q3: Charlton rail-board replay corpus")
struct ReplayRailBoardCorpusTests {
    private static let dir = TestFixtures.qa("replay-rail-board-ctn", isDirectory: true)
    private static let now = "2026-10-25T03:00:00Z"

    private func get(_ path: String) async throws -> Data {
        let transport = AppTransport.make(launch: DebugLaunch(arguments: ["-replay", Self.dir.path, "-now", Self.now]), documents: nil)
        let (data, response) = try await transport.data(for: AppTransportKGTests.request(path))
        #expect((response as? HTTPURLResponse)?.statusCode == 200, "\(path)")
        return data
    }

    @Test func corpusLoadsWithNothingSkipped() throws {
        let corpus = try ReplayCorpus.load(directory: Self.dir)
        #expect(corpus.skipped.isEmpty, "skipped: \(corpus.skipped)")
        #expect(corpus.recordedAt != nil)
    }

    @Test func boardIsNonEmptyAndFollowsTheAppClock() async throws {
        let board = try JSONDecoder().decode(BoardWire.self, from: try await get("/v1/stations/CTN/board"))
        #expect(board.rows.count >= 6)
        for row in board.rows { #expect(!(row.callingPoints ?? []).isEmpty, "\(row.serviceId ?? "?") has no calling points") }
        let now = try #require(DepartureFormatting.date(fromISO8601: Self.now))
        let first = try #require(board.rows.first.flatMap { DepartureFormatting.date(fromISO8601: $0.expectedAt) })
        #expect(first == now.addingTimeInterval(4 * 60))
    }

    @Test func everyCallingPointHasCoordinatesAndEveryServiceHasCalls() async throws {
        let board = try JSONDecoder().decode(BoardWire.self, from: try await get("/v1/stations/CTN/board"))
        let stations = try JSONDecoder().decode([Station].self, from: try await get("/v1/stations/nearby?lat=51.4868&lon=0.0314"))
        let located = Set(stations.filter { $0.coordinate != nil }.map(\.id))
        #expect(located.contains("CTN"))
        for row in board.rows {
            for point in row.callingPoints ?? [] { #expect(located.contains(point.crs ?? ""), "no coordinates for \(point.name)") }
            let calls = try JSONDecoder().decode([RailCall].self, from: try await get("/v1/rail/services/\(row.serviceId ?? "")/calls"))
            #expect(calls.count >= 3)
        }
    }

    // Failure modes: a corpus folder without the file answers 404 (never the live broker); a bad -now does not crash the replay.
    @Test func aFolderWithoutTheBoardAnswers404() async throws {
        let empty = FileManager.default.temporaryDirectory.appendingPathComponent("k84-empty-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        let transport = AppTransport.make(launch: DebugLaunch(arguments: ["-replay", empty.path]), documents: nil)
        let (_, response) = try await transport.data(for: AppTransportKGTests.request("/v1/stations/CTN/board"))
        #expect((response as? HTTPURLResponse)?.statusCode == 404)
    }

    @Test func aBadNowStillAnswersTheBoard() async throws {
        let transport = AppTransport.make(launch: DebugLaunch(arguments: ["-replay", Self.dir.path, "-now", "not-a-time"]), documents: nil)
        let (data, response) = try await transport.data(for: AppTransportKGTests.request("/v1/stations/CTN/board"))
        #expect((response as? HTTPURLResponse)?.statusCode == 200)
        #expect(!(try JSONDecoder().decode(BoardWire.self, from: data)).rows.isEmpty)
    }
}
