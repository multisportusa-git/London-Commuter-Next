@testable import Domain
@testable import Application
@testable import Device
@testable import Presentation
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// Ledger R58 (Change 139): the trip asked the broker for a tube train's calls with the planner's line ID
// ("hammersmith-city", "waterloo-city"), but the broker filters `/v1/vehicles/{id}/calls?line=` by TfL's line NAME
// ("Hammersmith & City", "Waterloo & City"; `internal/arrivals/handler.go` vehicleCalls, matched case-insensitively).
// A single-word line (jubilee / Jubilee) matched by luck, so only the multi-word lines got `[]` and a blank trip.
// The broker is emulated here exactly: the calls come back only for the line NAME, anything else answers `[]`.

@Suite("R58: a tube train's calls are asked for with the line name the broker filters on")
@MainActor
struct TripVehicleLineFilterTests {
    struct Case: Sendable, CustomTestStringConvertible {
        let id: String, name: String
        var testDescription: String { id }
    }
    nonisolated static let cases = [Case(id: "hammersmith-city", name: "Hammersmith & City"), Case(id: "waterloo-city", name: "Waterloo & City"),
                        Case(id: "jubilee", name: "Jubilee"), Case(id: "central", name: "Central"),
                        Case(id: "elizabeth", name: "Elizabeth line")]

    static func sequence(_ c: Case) -> LineSequence {
        LineSequence(lineId: c.id, lineName: c.name, direction: "outbound",
                     stations: [LineStation(id: "A", name: "Alpha", lat: 51.50, lon: -0.10), LineStation(id: "B", name: "Bravo", lat: 51.51, lon: -0.10),
                                LineStation(id: "C", name: "Charlie", lat: 51.52, lon: -0.10), LineStation(id: "D", name: "Delta", lat: 51.53, lon: -0.10)],
                     stationIndex: 1)
    }

    /// An on-board tube leg Bravo -> Delta on `c`'s line, the planner's line reference carrying `planName`.
    static func leg(_ c: Case, planName: String? = nil) -> TripPlanLeg {
        TripPlanLeg(id: "tube", mode: .tube, line: LineRef(id: c.id, name: planName ?? c.name),
                    board: StopRef(id: "B", name: "Bravo", point: "1", pointKind: .platform),
                    alight: StopRef(id: "D", name: "Delta"), towards: "Delta",
                    plannedDeparture: T.at(-1), plannedArrival: T.at(8), walkSeconds: 0, run: .tube(line: c.id, train: "403"))
    }

    /// The broker's behaviour: calls only when `line` (case-insensitive) is TfL's name, `[]` for any other filter.
    func rig(_ c: Case) throws -> BrokerRig {
        let r = BrokerRig()
        try r.sequence(c.id, Self.sequence(c))
        let calls = [T.call("C", "Charlie", T.at(3)), T.call("D", "Delta", T.at(6))]
        r.replay.record(ReplayTransport.Recording(path: "v1/vehicles/403/calls", body: Data("[]".utf8)))
        for spelling in Set([c.name, c.name.lowercased(), c.name.uppercased()]) {
            r.replay.record(ReplayTransport.Recording(path: "v1/vehicles/403/calls", query: ["line": spelling], body: try JSONEncoder().encode(calls)))
        }
        return r
    }

    func lineQuery(_ r: BrokerRig) -> String? {
        guard let url = r.replay.requests.compactMap(\.url).last(where: { $0.path == "/v1/vehicles/403/calls" }) else { return nil }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "line" }?.value
    }

    @Test(arguments: cases)
    func aTubeTrainsCallsAreAskedForByTheLineNameAndTheTripGetsThem(c: Case) async throws {
        let r = try rig(c)
        r.session.start(TripStartRequest(plan: T.plan([Self.leg(c)]), alreadyOnBoard: true))
        await r.at(T.t0)
        await r.at(T.at(0.25))
        #expect(lineQuery(r)?.lowercased() == c.name.lowercased(), "asked with line=\(lineQuery(r) ?? "nil"); the broker filters on \(c.name)")
        let m = try #require(r.now)
        #expect(m.freshness.kind == .live, "\(m.freshness)")
        let delta = m.progress?.stops.first { $0.name == "Delta" }
        #expect(delta?.time != nil, "the trip got no calls (TfL's time at the alighting stop is missing): \(String(describing: m.progress?.stops))")
    }

    /// The planner may spell the line its own way ("Hammersmith and City"): the line ID is the stable key, so the
    /// name sent is still TfL's.
    @Test func aPlannersOwnSpellingOfTheLineNameIsNotWhatIsSent() async throws {
        let c = Self.cases[0]
        let r = try rig(c)
        r.session.start(TripStartRequest(plan: T.plan([Self.leg(c, planName: "Hammersmith and City")]), alreadyOnBoard: true))
        await r.at(T.t0)
        #expect(lineQuery(r) == "Hammersmith & City", "\(lineQuery(r) ?? "nil")")
        #expect(r.now?.progress?.stops.first { $0.name == "Delta" }?.time != nil)
    }

    /// Pure: the name for every multi-word tube line, a bus number, a row's own line and a missing run line.
    @Test func theFilterNameForEachKindOfLine() {
        let hc = Self.leg(Self.cases[0])
        #expect(VehicleLineFilter.name(runLine: "hammersmith-city", leg: hc) == "Hammersmith & City")
        #expect(VehicleLineFilter.name(runLine: "waterloo-city", leg: Self.leg(Self.cases[1])) == "Waterloo & City")
        #expect(VehicleLineFilter.name(runLine: "jubilee", leg: Self.leg(Self.cases[2])) == "Jubilee")
        #expect(VehicleLineFilter.name(runLine: "elizabeth", leg: Self.leg(Self.cases[4])) == "Elizabeth line")
        // A tube train listed under another line keeps that line's own (TfL) name.
        #expect(VehicleLineFilter.name(runLine: "Metropolitan", leg: hc) == "Metropolitan")
        #expect(VehicleLineFilter.name(runLine: "Hammersmith & City", leg: hc) == "Hammersmith & City")
        // A bus number is both id and name.
        #expect(VehicleLineFilter.name(runLine: "486", leg: T.busLeg()) == "486")
        // No run line: the leg's own line.
        #expect(VehicleLineFilter.name(runLine: nil, leg: hc) == "Hammersmith & City")
        #expect(VehicleLineFilter.name(runLine: "  ", leg: T.busLeg()) == "486")
    }
}
