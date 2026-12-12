@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
import Foundation

// Shared by the unit and snapshot tests (moved verbatim from BoardModelTests.swift and BoardStopAndDirectionTests.swift, B3 / Change 233).

/// A provider the store tests script.
actor StubProvider: TransitProvider {
    var boards: [BoardKind: BoardWire]
    let caps: BrokerStatus
    /// Every board asked for, in order; a test can wait on it.
    nonisolated let asked = Watched<[BoardRequest]>([])
    var requests: [BoardRequest] { asked.value }
    init(boards: [BoardKind: BoardWire], caps: BrokerStatus) {
        self.boards = boards
        self.caps = caps
    }
    func capabilities() async -> BrokerStatus { caps }
    func invalidate(_ request: BoardRequest) async {}
    var stations: [Station] = [Station(id: "LBG", name: "London Bridge Rail Station", modes: ["national-rail"])]
    /// Every search fails offline from now on (Change 229: a test can go offline under a query that still matches).
    private var isOffline = false
    func goOffline() { isOffline = true }
    func searchStations(_ query: String) async throws(ProviderError) -> [Station] {
        if query == "offline" || isOffline { throw .offline }
        return stations.filter { $0.name.lowercased().contains(query.lowercased()) }
    }
    func nearbyStations(lat: Double, lon: Double) async throws(ProviderError) -> [Station] {
        [Station(id: "CTN", name: "Charlton", modes: ["national-rail"], distanceM: 320)]
    }
    func board(_ request: BoardRequest) async throws(ProviderError) -> Sourced<BoardWire> {
        asked.update { $0.append(request) }
        await letTheQuestionBeSeen()
        guard let b = boards[request.kind] else { throw .notFound }
        return Sourced(b, source: .liveNationalRail, asOf: Date())
    }
}

func goldenBoard(_ name: String) throws -> BoardWire {
    let url = TestFixtures.core("broker/\(name).json")
    return try JSONDecoder().decode(BoardWire.self, from: Data(contentsOf: url))
}

/// 08:00:30 London on the fixtures' day (they were generated for 08:00).
let fixtureNow = ISO8601DateFormatter().date(from: "2026-10-12T07:00:30Z")!
let fetched = ISO8601DateFormatter().date(from: "2026-10-12T07:00:00Z")!

func data(_ board: BoardWire, source: Source = .liveNationalRail, changes: [String: PlatformChange] = [:]) -> BoardData {
    BoardData(board: board, source: source, fetchedAt: fetched, platformChanges: changes)
}

func model(
    _ state: LoadState<BoardData>, nr: Bool = true, caps: BrokerStatus = .baseline,
    tab: BoardTab = .departures, filter: BoardFilter = .all
) -> BoardModel {
    BoardModel.make(stationName: "Charlton", isNationalRail: nr, state: state, capabilities: caps, tab: tab, filter: filter, expandedRowID: nil)
}

/// One board decoded from rows written as the broker sends them.
func busBoard(_ rows: String) throws -> BoardModel {
    let json = #"{"board":"departures","generatedAt":"2026-10-12T08:00:02+01:00","messages":[],"rows":[\#(rows)]}"#
    let board = try JSONDecoder().decode(BoardWire.self, from: Data(json.utf8))
    return model(.loaded(data(board, source: .liveTfL)), nr: false)
}

/// The 486 at Nadine Street stop M, as `/v1/stations/{id}/board` serves it since Change 105.
let nadine486 = #"""
{"line":"486","mode":"bus","platform":"M","destination":"North Greenwich","expectedAt":"2026-10-12T07:03:00Z",
 "scheduledAt":"2026-10-12T07:03:00Z","secondsToArrive":180,"vehicleId":"YX61DPF","stopLetter":"M","towards":"Charlton",
 "stopId":"490010146N","lineId":"486",
 "directionLabel":{"sign":null,"heading":"NW","headingBasis":"destination","bearingDeg":312}}
"""#
let nadine380 = #"""
{"line":"380","mode":"bus","platform":"M","destination":"Belmarsh","expectedAt":"2026-10-12T07:06:00Z",
 "scheduledAt":"2026-10-12T07:06:00Z","secondsToArrive":360,"vehicleId":"LX11AAA","stopLetter":"M","towards":"Charlton",
 "stopId":"490010146N","lineId":"380",
 "directionLabel":{"sign":null,"heading":"SW","headingBasis":"destination","bearingDeg":225}}
"""#
let jubileeEastbound = #"""
{"line":"Jubilee","mode":"tube","platform":"2","direction":"Eastbound","destination":"Stratford Underground Station",
 "expectedAt":"2026-10-12T07:04:00Z","scheduledAt":"2026-10-12T07:04:00Z","secondsToArrive":240,"vehicleId":"361",
 "directionLabel":{"sign":"Eastbound","heading":"N","headingBasis":"destination","bearingDeg":353}}
"""#

