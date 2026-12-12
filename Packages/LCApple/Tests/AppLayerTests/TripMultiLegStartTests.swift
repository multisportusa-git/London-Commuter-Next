@testable import Domain
@testable import Application
@testable import Device
@testable import Presentation
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// Change 168 (part 2): a commute or one-off trip on a multi-ride route starts as a multi-leg PlannedTrip (TripBridge),
// the engine never asks for a stop with no code, a planner leg the board can't match stays the plan's (timetable), and a
// replan mid-trip keeps what was already ridden. Red against the skeleton first.

enum MultiLeg {
    /// The bus to North Greenwich (Stop 1 → Stop 5 of `T.busStops`), a 5-minute walk, the Jubilee to West Ham.
    static func route() -> JourneyRoute {
        JourneyRoute(durationMinutes: 30, departureTime: T.iso(T.at(4)), arrivalTime: T.iso(T.at(29)), legs: [
            JourneyLeg(label: "Walk", color: "#000", mode: "walking", from: "Home", to: "Stop 1", durationMinutes: 4, toId: "S1"),
            JourneyLeg(label: "486", color: "#f00", mode: "bus", from: "Stop 1", to: "Stop 5", departureTime: T.iso(T.at(8)),
                       arrivalTime: T.iso(T.at(17)), lineId: "486", lineName: "486", directions: ["North Greenwich"], fromId: "S1", toId: "S5",
                       fromLat: T.busStops[1].lat, fromLon: T.busStops[1].lon, toLat: T.busStops[5].lat, toLon: T.busStops[5].lon),
            JourneyLeg(label: "Walk", color: "#000", mode: "walking", from: "Stop 5", to: "North Greenwich", durationMinutes: 5),
            JourneyLeg(label: "Jubilee", color: "#888", mode: "tube", from: "North Greenwich", to: "West Ham",
                       departureTime: T.iso(T.at(23)), arrivalTime: T.iso(T.at(29)), lineId: "jubilee", lineName: "Jubilee",
                       directions: ["Stratford"], fromId: "940GZZLUNGW", toId: "940GZZLUWHM", fromLat: 51.5005, fromLon: 0.0039),
        ], transferNote: "1 change")
    }

    static let stop1 = Station(id: "S1", name: "Stop 1", lat: T.busStops[1].lat, lon: T.busStops[1].lon)
    static let row = T.row(line: "486", mode: .bus, at: T.at(9), scheduled: T.at(8), vehicle: "YX61DPF")
}

@MainActor
@Suite struct TripMultiLegStartTests {
    @Test func trackingARowOnAMultiRideRouteStartsTheWholeTrip() throws {
        let plan = TripBridge.plan(station: MultiLeg.stop1, departure: MultiLeg.row, lineID: "486", origin: .legacyTrack,
                                   now: T.t0, id: "t", route: MultiLeg.route(), context: nil)
        try #require(plan.legs.count == 2, "bus, then the Jubilee: not a one-leg trip that ends at Stop 5")
        let bus = plan.legs[0], jub = plan.legs[1]
        #expect(bus.board.id == "S1" && bus.alight?.id == "S5", "the alighting stop is known (it was nil from a board row)")
        #expect(bus.run?.vehicle == "YX61DPF", "the row's own bus is the run")
        #expect(bus.plannedDeparture == T.at(8))
        #expect(bus.walkSeconds == nil, "tracked from the board: where the rider is is not claimed")
        #expect(jub.board.id == "940GZZLUNGW" && jub.walkSeconds == 300 && jub.line?.id == "jubilee")
        #expect(plan.origin == .legacyTrack)
    }

    @Test func aRowNotOnTheRoutesFirstRideStaysAOneLegTrip() throws {
        // A 380 row on the 486's route (the board's other buses): the route is not this row's, so no legs are invented.
        let other = T.row(line: "380", mode: .bus, at: T.at(9), vehicle: "LX11AAA")
        let plan = TripBridge.plan(station: MultiLeg.stop1, departure: other, lineID: "380", origin: .legacyTrack, now: T.t0, id: "t",
                                   route: MultiLeg.route(), context: nil)
        #expect(plan.legs.count == 1 && plan.legs[0].alight == nil)
    }

    @Test func aStartedMultiLegTripHandsOverOnTheRealEngine() async throws {
        let plan = TripBridge.plan(station: MultiLeg.stop1, departure: MultiLeg.row, lineID: "486", origin: .legacyImOnThis,
                                   now: T.t0, id: "t", route: MultiLeg.route(), context: nil)
        let r = Rig()
        r.provider.sequence = { line, _ in line == "486" ? .fresh(T.busSequence, asOf: T.t0) : .refused(Reason("notFound")) }
        r.provider.vehicle = { id, _ in id == "YX61DPF" ? .fresh(T.busCalls(from: 2, first: T.at(11)), asOf: T.t0) : .refused(Reason("notFound")) }
        r.session.start(TripStartRequest(plan: plan, alreadyOnBoard: true))
        await r.at(T.t0)
        r.provider.vehicle = { id, _ in id == "YX61DPF" ? .fresh([T.call("S6", "Stop 6", T.at(19))], asOf: T.at(17.5)) : .refused(Reason("notFound")) }
        await r.at(T.at(17.5))
        #expect(r.session.current?.legIndex == 1 && r.phase == .interchange)
    }

    // MARK: No stop code

    @Test func aLegWithNoStopCodeIsNeverAskedForByAnEmptyID() async throws {
        let leg = TripPlanLeg(id: "leg-1", mode: .bus, line: LineRef(id: "N1", name: "N1"), board: StopRef(id: "", name: "Somewhere"),
                              alight: StopRef(id: "", name: "Elsewhere"), plannedDeparture: T.at(10), plannedArrival: T.at(20), walkSeconds: 120)
        let r = Rig()
        r.provider.arrivals = { _ in .fresh([], asOf: T.t0) }
        r.session.start(TripStartRequest(plan: T.plan([leg])))
        await r.at(T.t0)
        await r.at(T.at(5))
        #expect(!r.provider.log.contains("arrivals:"), "no request with an empty stop id")
        #expect(!r.provider.log.contains { $0.hasPrefix("sequence:") }, "nor a line sequence from nowhere")
        #expect(r.session.current?.vehicle?.departs?.basis == .timetable, "the plan's time, said as such")
    }

    // MARK: A planner leg the board can't match

    @Test func aPlannerLegTheBoardCantMatchNeverAdoptsAnotherLinesTrain() async throws {
        let legs = TripLegBuilder.legs(from: JourneyRoute(durationMinutes: 10, departureTime: T.iso(T.at(0)), arrivalTime: T.iso(T.at(10)), legs: [
            JourneyLeg(label: "IFS Cloud Cable Car", color: "#000", mode: "gondola", from: "Royal Docks", to: "Greenwich Peninsula",
                       departureTime: T.iso(T.at(6)), arrivalTime: T.iso(T.at(16)), fromId: "940GZZIFSCD", toId: "940GZZIFSGP"),
        ], transferNote: ""))
        let r = Rig()
        r.provider.arrivals = { _ in .fresh([T.row(line: "DLR", mode: .dlr, at: T.at(7), destination: "Beckton")], asOf: T.t0) }
        r.session.start(TripStartRequest(plan: T.plan(legs)))
        await r.at(T.t0)
        await r.at(T.at(1))
        let now = try #require(r.session.current)
        #expect(now.vehicle?.run == nil, "a DLR train is not the cable car")
        #expect(now.vehicle?.departs?.basis == .timetable && now.vehicle?.departs?.best == T.at(6))
    }

    // MARK: Replan mid-trip

    @Test func aReplanOnBoardKeepsTheRideAndItsMemoryAndReplacesWhatIsAhead() async throws {
        let plan = TripBridge.plan(station: MultiLeg.stop1, departure: MultiLeg.row, lineID: "486", origin: .legacyImOnThis,
                                   now: T.t0, id: "t", route: MultiLeg.route(), context: nil)
        let r = Rig()
        r.provider.sequence = { line, _ in line == "486" ? .fresh(T.busSequence, asOf: T.t0) : .refused(Reason("notFound")) }
        r.provider.vehicle = { id, _ in id == "YX61DPF" ? .fresh(T.busCalls(from: 2, first: T.at(11)), asOf: T.t0) : .refused(Reason("notFound")) }
        r.session.start(TripStartRequest(plan: plan, alreadyOnBoard: true))
        await r.at(T.t0)
        // The Jubilee is suspended: the planner's new way on from Stop 5 is the 129 from the same stop.
        let rest = JourneyRoute(durationMinutes: 15, departureTime: T.iso(T.at(18)), arrivalTime: T.iso(T.at(33)), legs: [
            JourneyLeg(label: "129", color: "#f00", mode: "bus", from: "Stop 5", to: "Greenwich", departureTime: T.iso(T.at(19)),
                       arrivalTime: T.iso(T.at(33)), lineId: "129", lineName: "129", fromId: "S5", toId: "GRN"),
        ], transferNote: "")
        #expect(r.session.replan(with: rest))
        let e = try #require(r.session.engine)
        #expect(e.legIndex == 0 && e.phase == .onBoard, "still on the bus")
        #expect(e.plan.legs.map(\.id) == ["leg-1", "leg-3"], "the dropped Jubilee leg's id is never reused")
        #expect(e.memory.userConfirmedBoarded && e.memory.boardedAt == T.t0, "the ride's memory is kept")
        #expect(e.nextLeg?.line?.id == "129" && e.nextLeg?.walkSeconds == 0)
        #expect(r.store.snapshot?.plan.legs.count == 2, "written at once")
        // The handover goes to the new leg.
        r.provider.vehicle = { id, _ in id == "YX61DPF" ? .fresh([T.call("S6", "Stop 6", T.at(19))], asOf: T.at(17.5)) : .refused(Reason("notFound")) }
        await r.at(T.at(17.5))
        #expect(r.session.current?.leg.id == "leg-3" && r.phase == .interchange)
    }

    @Test func aReplanOnTheWayToAChangeReplacesTheLegNotYetBoardedAndKeepsTheWalkFromGettingOff() async throws {
        let plan = TripBridge.plan(station: MultiLeg.stop1, departure: MultiLeg.row, lineID: "486", origin: .legacyImOnThis,
                                   now: T.t0, id: "t", route: MultiLeg.route(), context: nil)
        let r = Rig()
        r.provider.sequence = { line, _ in line == "486" ? .fresh(T.busSequence, asOf: T.t0) : .refused(Reason("notFound")) }
        r.provider.vehicle = { id, _ in id == "YX61DPF" ? .fresh(T.busCalls(from: 2, first: T.at(11)), asOf: T.t0) : .refused(Reason("notFound")) }
        r.session.start(TripStartRequest(plan: plan, alreadyOnBoard: true))
        await r.at(T.t0)
        r.provider.vehicle = { id, _ in id == "YX61DPF" ? .fresh([T.call("S6", "Stop 6", T.at(19))], asOf: T.at(17.5)) : .refused(Reason("notFound")) }
        await r.at(T.at(17.5))
        #expect(r.session.current?.leg.id == "leg-2")
        let rest = JourneyRoute(durationMinutes: 15, departureTime: T.iso(T.at(18)), arrivalTime: T.iso(T.at(33)), legs: [
            JourneyLeg(label: "Walk", color: "#000", mode: "walking", from: "Stop 5", to: "Stop G", durationMinutes: 3, toId: "G"),
            JourneyLeg(label: "129", color: "#f00", mode: "bus", from: "Stop G", to: "Greenwich", departureTime: T.iso(T.at(21)),
                       arrivalTime: T.iso(T.at(33)), lineId: "129", lineName: "129", fromId: "G", toId: "GRN"),
        ], transferNote: "")
        #expect(r.session.replan(with: rest))
        let e = try #require(r.session.engine)
        #expect(e.plan.legs.map(\.id) == ["leg-1", "leg-3"], "the Jubilee (not boarded) is replaced")
        #expect(e.legIndex == 1 && e.phase == .interchange && e.leg.id == "leg-3")
        #expect(e.memories[0].phase == .arrived && e.memories[0].alightedAt == T.at(17), "the bus ride is kept")
        #expect(e.interchangeReadyAt == T.at(20), "the new walk counts from getting off the bus")
    }

    @Test func aReplanWithNothingToRideOrAfterTheTripChangesNothing() async throws {
        let r = Rig()
        #expect(!r.session.replan(with: MultiLeg.route()), "no trip")
        r.session.start(TripStartRequest(plan: T.plan([T.busLeg()])))
        let walkOnly = JourneyRoute(durationMinutes: 9, departureTime: T.iso(T.t0), arrivalTime: T.iso(T.at(9)), legs: [
            JourneyLeg(label: "Walk", color: "#000", mode: "walking", from: "A", to: "B", durationMinutes: 9),
        ], transferNote: "")
        #expect(!r.session.replan(with: walkOnly))
        #expect(r.session.engine?.plan.legs.count == 1)
    }
}
