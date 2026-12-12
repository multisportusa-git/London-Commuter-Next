@testable import Domain
import Foundation

// The 14 Oct harness recording (`CommuterCoreTests/Fixtures/live-journey-2026-10-14.json`, Change 101) as the app-layer replay
// suites read it. It moved here from TripSessionReplayTests (K16, Change 257) because TripSessionReplayTests now lives in
// CommuterReplayTests while TripReviewFollowUpTests (CommuterAppLayerTests) still reads one leg.

struct HarnessFixture: Decodable {
    struct Station: Decodable { let id: String?; let name: String; let lat: Double?; let lon: Double? }
    struct Call: Decodable { let stopId: String; let stopName: String; let expectedAt: String }
    struct Poll: Decodable { let t: String; let calls: [Call] }
    struct Leg: Decodable {
        let name: String, mode: String, lineId: String, board: String, alight: String
        let due: String, arrived: String?
        let stations: [Station]
        let path: [[Double]]?
        let polls: [Poll]
    }
    let legs: [Leg]

    static let shared: HarnessFixture? = {
        guard let data = try? Data(contentsOf: coreFixtureURL("live-journey-2026-10-14", "json")) else { return nil }
        return try? JSONDecoder().decode(HarnessFixture.self, from: data)
    }()

    static func date(_ s: String) -> Date { DepartureFormatting.date(fromISO8601: s) ?? .distantPast }
}

extension HarnessFixture.Leg {
    var sequence: LineSequence {
        let stations = self.stations.map { LineStation(id: $0.id ?? $0.name, name: $0.name, lat: $0.lat, lon: $0.lon) }
        return LineSequence(lineId: lineId, lineName: lineId, direction: "", stations: stations,
                            stationIndex: stations.firstIndex { $0.id == board } ?? 0, path: path)
    }
    func stop(_ id: String) -> StopRef {
        let s = stations.first { $0.id == id }
        return StopRef(id: id, name: s?.name ?? id, latitude: s?.lat, longitude: s?.lon)
    }
    func poll(at t: Date) -> HarnessFixture.Poll? { polls.last { HarnessFixture.date($0.t) <= t } }
    func calls(at t: Date) -> [VehicleCall] {
        (poll(at: t)?.calls ?? []).map { VehicleCall(stopId: $0.stopId, stopName: $0.stopName, expectedAt: $0.expectedAt) }
    }
}
