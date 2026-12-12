import Device
@testable import Domain
@testable import Application
@testable import Presentation
@testable import LookFeature
@testable import Composition
import Foundation
import Testing

// Defect V (V6, JB 26 Oct Q7-A): the National Rail train coming to the boarding stop is placed from Darwin's calls. Darwin names its
// calls by station code with times and no places, so the map places them on London's shipped rail network and runs the line through
// them in the train's order. Never a made-up place: no network, no placed stops, or the boarding stop not among them gives no run line
// (the leg's own stops draw the map, as before).

@Suite("Defect V (V6): the National Rail run")
struct NationalRailGlyphTests {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private func iso(_ minutes: Double) -> String { VehicleRunTracker.iso(t0.addingTimeInterval(minutes * 60)) }

    @Test func onlyLiveEstimatesForStopsStillToBeCalledAtAreTheMapsCallsAndTheLastCalledStopIsKept() {
        let calls = [
            RailCall(name: "Gone", crs: "GON", actualDeparture: iso(-5)),
            RailCall(name: "Just called", crs: "JCT", actualArrival: iso(-2), actualDeparture: iso(-1)),
            RailCall(name: "Next", crs: "NXT", scheduledArrival: iso(2), expectedArrival: iso(3)),
            RailCall(name: "No code", crs: nil, expectedArrival: iso(4)),
            RailCall(name: "Cancelled", crs: "CXL", cancelled: true, expectedArrival: iso(5)),
            RailCall(name: "No time", crs: "NOT"),
            RailCall(name: "Timetable only", crs: "TTO", scheduledDeparture: iso(8)),
            RailCall(name: "Next again", crs: "NXT", expectedArrival: iso(9)),
            RailCall(name: "Later", crs: "LTR", expectedDeparture: iso(10)),
        ]
        let m = RailRunTracker.railMapCalls(calls)
        #expect(m.calls.map(\.stopId) == ["NXT", "LTR"], "called-at, cancelled, code-less, time-less and timetable-only stops, and a repeated code, are left out (review: never a timetable guess)")
        #expect(m.predicted["NXT"] == t0.addingTimeInterval(3 * 60), "the live estimate")
        #expect(m.called?.stopId == "JCT", "the last stop the train called at is where it was last seen (review finding 1)")
        #expect(m.called?.expectedAt == iso(-1), "with the time it left")
        #expect(RailRunTracker.railMapCalls([]).calls.isEmpty)
        #expect(RailRunTracker.railMapCalls([]).called == nil)
    }

    @Test func aTrainStandingAtAPlatformStillHasThatStopToCallAt() {
        // Darwin has the arrival at the stop and no departure yet: the train is there, so the stop stays the next one (review finding 3).
        let calls = [
            RailCall(name: "Gone", crs: "GON", actualDeparture: iso(-5)),
            RailCall(name: "Here", crs: "HER", expectedArrival: iso(-1), actualArrival: iso(-1), expectedDeparture: iso(2)),
            RailCall(name: "Later", crs: "LTR", expectedArrival: iso(6)),
        ]
        let m = RailRunTracker.railMapCalls(calls)
        #expect(m.called?.stopId == "GON")
        #expect(m.calls.map(\.stopId) == ["HER", "LTR"])
        #expect(m.predicted["HER"] == t0.addingTimeInterval(2 * 60), "it leaves at its departure estimate")
    }

    @Test func aFreshAnswerWithNothingLeftToCallAtClearsTheOldCalls() {
        var t = RailRunTracker()
        let leg = leg(board: "NXT")
        let ctx = RunContext(now: t0, leg: leg, run: nil, sequence: nil, departure: nil)
        _ = t.read(.rail(.fresh([RailCall(name: "Next", crs: "NXT", expectedArrival: iso(3)), RailCall(name: "Later", crs: "LTR", expectedArrival: iso(6))], asOf: t0)), ctx)
        #expect(t.mapCalls.count == 2)
        let later = RunContext(now: t0.addingTimeInterval(60), leg: leg, run: nil, sequence: nil, departure: nil)
        _ = t.read(.rail(.fresh([RailCall(name: "Next", crs: "NXT", cancelled: true), RailCall(name: "Later", crs: "LTR", cancelled: true)], asOf: t0.addingTimeInterval(60))), later)
        #expect(t.mapCalls.isEmpty, "a cancelled train must not keep approaching on the last answer (review finding 6)")
        #expect(t.mapCalled == nil)
    }

    private func leg(board: String, mode: WireMode = .nationalRail) -> TripPlanLeg {
        TripPlanLeg(id: "leg-1", mode: mode, line: LineRef(id: "SE", name: "Southeastern"),
                    board: StopRef(id: board, name: "Board"), alight: nil, towards: "London Cannon Street")
    }

    private func called(_ id: String, at minutes: Double) -> VehicleCall { VehicleCall(stopId: id, stopName: "S", expectedAt: iso(minutes)) }

    @Test func theRunLineStartsAtTheLastCalledStopAndNamesTheBoardingStop() throws {
        let network = try #require(RailNetwork.shared, "the shipped rail network")
        let ids = Array(network.stations.map(\.id).prefix(4))
        try #require(ids.count == 4)
        let calls = ids.dropFirst().enumerated().map { VehicleCall(stopId: $1, stopName: "S\($0 + 1)", expectedAt: iso(Double($0 + 1) * 4)) }
        let seq = try #require(TripMapBuilder.railRunSequence(leg(board: ids[2]), calls: calls, called: called(ids[0], at: -2), network: RailNetwork.shared))
        #expect(seq.stations.map(\.id) == ids, "the train's order, from where it was last seen, with the upstream stop before the boarding stop")
        #expect(seq.stationIndex == 2)
        #expect(seq.stations.allSatisfy { $0.lat != nil && $0.lon != nil }, "each stop has a place from the network")
    }

    @Test func theGlyphIsBetweenTheLastCalledStopAndTheNextNeverAtTheNextOne() throws {
        // Review finding 1: the next not-yet-called stop is the boarding stop, 8 min away. The train must be on the way to it,
        // not at its platform.
        let network = try #require(RailNetwork.shared)
        let ids = Array(network.stations.map(\.id).prefix(3))
        try #require(ids.count == 3)
        let rail = [RailCall(name: "S0", crs: ids[0], actualDeparture: iso(-4)),
                    RailCall(name: "S1", crs: ids[1], expectedArrival: iso(8)),
                    RailCall(name: "S2", crs: ids[2], expectedArrival: iso(12))]
        let m = RailRunTracker.railMapCalls(rail)
        let seq = try #require(TripMapBuilder.railRunSequence(leg(board: ids[1]), calls: m.calls, called: m.called, network: RailNetwork.shared))
        let dep = Departure(line: "Southeastern", mode: "national-rail", platform: "", direction: "", destination: "", expectedAt: iso(8),
                            scheduledAt: "", secondsToArrive: 0, operatorName: nil, status: nil)
        let track = RouteTrack(sequence: seq, calls: m.calls, lastPredicted: m.predicted, departure: dep, monitoredId: ids[1],
                               monitoredName: "Board", isBus: false, now: t0)
        let s = try #require(track.vehicleChainage)
        #expect(track.isLive)
        #expect(s > track.chainage[0] + 1, "past the stop it called at")
        #expect(s < track.chainage[1] - 1, "and still short of the boarding stop it is 8 minutes from")
    }

    @Test func aTrainAtTheBoardingPlatformIsHeldAtItNotDrawnPastIt() throws {
        // Review finding 3: arrival recorded at the boarding stop, departure not yet.
        let network = try #require(RailNetwork.shared)
        let ids = Array(network.stations.map(\.id).prefix(3))
        try #require(ids.count == 3)
        let rail = [RailCall(name: "S0", crs: ids[0], actualDeparture: iso(-4)),
                    RailCall(name: "S1", crs: ids[1], expectedArrival: iso(-1), actualArrival: iso(-1), expectedDeparture: iso(2)),
                    RailCall(name: "S2", crs: ids[2], expectedArrival: iso(6))]
        let m = RailRunTracker.railMapCalls(rail)
        let seq = try #require(TripMapBuilder.railRunSequence(leg(board: ids[1]), calls: m.calls, called: m.called, network: RailNetwork.shared))
        let dep = Departure(line: "Southeastern", mode: "national-rail", platform: "", direction: "", destination: "", expectedAt: iso(2),
                            scheduledAt: "", secondsToArrive: 0, operatorName: nil, status: nil)
        let track = RouteTrack(sequence: seq, calls: m.calls, lastPredicted: m.predicted, departure: dep, monitoredId: ids[1],
                               monitoredName: "Board", isBus: false, now: t0)
        let s = try #require(track.vehicleChainage)
        #expect(s <= track.chainage[1] + 1, "at the platform, not past it")
    }

    @Test func noRunLineWhenItCannotBePlacedOrIsNotARailLeg() throws {
        let network = try #require(RailNetwork.shared)
        let ids = Array(network.stations.map(\.id).prefix(3))
        let calls = ids.dropFirst().enumerated().map { VehicleCall(stopId: $1, stopName: "S\($0)", expectedAt: iso(Double($0 + 1) * 4)) }
        let from = called(ids[0], at: -2)
        #expect(TripMapBuilder.railRunSequence(leg(board: ids[1], mode: .bus), calls: calls, called: from, network: RailNetwork.shared) == nil)
        #expect(TripMapBuilder.railRunSequence(leg(board: "ZZZ"), calls: calls, called: from, network: RailNetwork.shared) == nil, "the boarding stop is not among the calls")
        #expect(TripMapBuilder.railRunSequence(leg(board: ids[1]), calls: calls, called: nil, network: RailNetwork.shared) == nil, "a train not yet seen anywhere has no place to start from: no glyph, never a guess")
        #expect(TripMapBuilder.railRunSequence(leg(board: ids[1]), calls: calls, called: called("QQQ", at: -2), network: RailNetwork.shared) == nil, "a last stop the network does not know is never guessed")
        #expect(TripMapBuilder.railRunSequence(leg(board: ids[1]), calls: Array(calls.prefix(0)), called: from, network: RailNetwork.shared) == nil, "one stop is not a line")
    }
}
