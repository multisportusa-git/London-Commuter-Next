@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// L2 defect C (phone recheck, build 59 c5da2ea4, 25 Oct 22:13-22:19): a bus trip opened from a board row (the 54 from
// Wyndcliff Road towards "Woolwich", the 53 from Charlton House towards "Lambeth North, Lower Marsh") showed NO direction
// and NO stop list before boarding, for minutes; after "I'm on" the 54 showed EB + needle and the whole list. Cause: the
// leg's way along the line (`VehicleRunTracker.legDirection`) came only from the alighting stop, a stop named exactly like
// the front display, or a sign word. A bus front display often names an area, not a stop ("Woolwich": the route ends at
// Plumstead Road / Burrage Road), a board-row trip has no alighting stop and a bus has no sign word, so before boarding the
// way was unknown: `HeldRunTracker.route` was nil (no list), the worked-out bound was nil (no EB, no needle), and the run's
// own calls were not read either ("before boarding no direction is learnt"). On board the calls taught it.
// The broker gives a bus the route its stop is on, in the order the bus runs (bus stops are one side of the road; the
// broker never turns a bus route round: internal/arrivals/linesequence.go pickBranch), so the stops after the boarding
// stop ARE the bus's way (as `TripEngine.reconcileAlight` already says: "a bus's sequence is one-way"). Standing rules:
// every destination carries its 8-point direction; a bus route is built from the data there is.

/// The 54's route as the broker recorded it on JB's ride of 15 Oct 10:40 (eastbound side), Blackheath to the end.
private let route54: [(id: String, name: String, lat: Double, lon: Double)] = [
    ("490004065BC", "Blackheath / Royal Standard", 51.47839, 0.02129),
    ("490014978E1", "Wyndcliff Road", 51.47953, 0.02656),
    ("490014075E", "Charlton Road / Victoria Way", 51.47981, 0.03296),
    ("490005015R", "Charlton Village", 51.48213, 0.03808),
    ("490005013E", "Charlton Park Road", 51.48203, 0.04123),
    ("490004916E", "Cemetery Lane", 51.48251, 0.04603),
    ("490006632N", "Erwood Road", 51.48531, 0.04958),
    ("490006981E", "Artillery Place / Frances Street", 51.48746, 0.0574),
    ("490008574P", "The Woolwich Centre", 51.48918, 0.06435),
    ("490001344S", "Woolwich Arsenal Station", 51.48972, 0.06734),
    ("490001344G", "Vincent Road / Woolwich Arsenal Station", 51.48978, 0.06913),
    ("490004624N1", "Burrage Road", 51.49038, 0.0729),
    ("490014934ZA", "Plumstead Road / Burrage Road", 51.49101, 0.07207),
]

/// The 53's route from JB's ride of 12 Oct 23:15 (westbound side), a few stops before Charlton House to the end.
private let route53: [(id: String, name: String, lat: Double, lon: Double)] = [
    ("490005013Q", "Charlton Park Road", 51.48199, 0.04004),
    ("490005007P", "Charlton House", 51.48086, 0.03588),
    ("490014075W", "Charlton Road / Victoria Way", 51.47952, 0.0309),
    ("490014978W1", "Wyndcliff Road", 51.47939, 0.02541),
    ("490009755Q", "Maze Hill", 51.47415, 0.00983),
    ("490000155W", "New Cross Station", 51.47568, -0.03122),
    ("490000073M", "Elephant & Castle / New Kent Road", 51.49476, -0.09797),
    ("490000132B", "Lambeth North Station", 51.49856, -0.11182),
    ("490009420W", "Lower Marsh", 51.4994, -0.11377),
]

private func sequence(_ line: String, _ stops: [(id: String, name: String, lat: Double, lon: Double)], board: String) -> LineSequence {
    LineSequence(lineId: line, lineName: line, direction: "\(stops[0].name) ↔ \(stops[stops.count - 1].name)",
                 stations: stops.map { LineStation(id: $0.id, name: $0.name, lat: $0.lat, lon: $0.lon) },
                 stationIndex: stops.firstIndex { $0.id == board } ?? -1)
}

private let wyndcliff = Station(id: "490014978E1", name: "Wyndcliff Road", lat: 51.47953, lon: 0.02656)
private let charltonHouse = Station(id: "490005007P", name: "Charlton House", lat: 51.48086, lon: 0.03588)

/// The board row as the replay corpus had it (and as a live board row may have it when the broker can't work a heading
/// out): no sign word, no stop flag, no direction label.
private func row54() -> Departure { T.row(line: "54", mode: .bus, at: T.at(2), destination: "Woolwich", vehicle: "YW68PAO") }
private func row53() -> Departure {
    T.row(line: "53", mode: .bus, at: T.at(8), destination: "Lambeth North, Lower Marsh", vehicle: "YX16OGE")
}

@MainActor
private func boardRowTrip(station: Station, row: Departure, line: String, seq: LineSequence,
                          calls: [VehicleCall]? = nil) async -> Rig {
    let rig = Rig(now: T.t0)
    let clock = rig.clock
    rig.provider.sequence = { _, _ in .fresh(seq, asOf: clock.now) }
    rig.provider.arrivals = { _ in .fresh([row], asOf: clock.now) }
    if let calls { rig.provider.vehicle = { _, _ in .fresh(calls, asOf: clock.now) } }
    rig.session.start(TripStartRequest(plan: TripBridge.plan(station: station, departure: row, lineID: line, origin: .newBoard,
                                                             now: T.t0, id: "l2c-\(line)", direction: nil),
                                       alreadyOnBoard: false))
    await rig.at(T.at(0.5))
    return rig
}

@Suite("L2 C: a bus trip opened from a board row has its direction and its stops before boarding")
@MainActor
struct BusPreBoardDirectionL2CTests {
    @Test func the54ToWoolwichShowsItsBoundBeforeBoarding() async throws {
        let rig = await boardRowTrip(station: wyndcliff, row: row54(), line: "54", seq: sequence("54", route54, board: wyndcliff.id))
        let now = try #require(rig.session.current)
        #expect(now.phase.isPreBoard, "still before boarding: \(now.phase)")
        let s = TripScreenModel.make(now)
        let direction = try #require(s.header?.direction, "every destination carries its 8-point direction, before boarding too")
        #expect(direction.text() == "EB" && direction.headingPoint == .e, "\(direction.text())")
        #expect(s.spoken(.tripHeader, now: T.at(0.5)).contains("worked out by the app"), "the app's bound, never as signed")
        #expect(now.leg.direction?.sign == nil, "a worked-out bound is never a sign word")
    }

    @Test func the54ToWoolwichListsItsStopsBeforeBoarding() async throws {
        let rig = await boardRowTrip(station: wyndcliff, row: row54(), line: "54", seq: sequence("54", route54, board: wyndcliff.id))
        let stops = try #require(rig.session.current?.progress?.stops, "the route is built from the line before boarding")
        #expect(stops.first?.id == wyndcliff.id && stops.first?.isBoarding == true, "starts at the boarding stop")
        #expect(stops.map(\.id) == Array(route54.dropFirst().map(\.id)), "the bus's way, nothing behind the boarding stop")
        #expect(stops.allSatisfy { $0.status == .upcoming }, "nothing places the rider before boarding")
        #expect(stops.allSatisfy { !$0.isAlighting }, "no alighting stop is claimed for a board-row trip")
    }

    @Test func the54sOwnCallsAreReadBeforeBoarding() async throws {
        // The recorded first answer: the bus one stop before the rider (Blackheath / Royal Standard), then on to the end.
        let calls = route54.enumerated().map { i, s in T.call(s.id, s.name, T.at(1 + Double(i))) }
        let rig = await boardRowTrip(station: wyndcliff, row: row54(), line: "54", seq: sequence("54", route54, board: wyndcliff.id),
                                     calls: calls)
        let now = try #require(rig.session.current)
        #expect(now.phase.isPreBoard, "\(now.phase)")
        let stops = try #require(now.progress?.stops)
        #expect(stops.first?.id == wyndcliff.id, "cut at the boarding stop: \(stops.map(\.name))")
        #expect(stops.count == route54.count - 1)
        #expect(stops.dropFirst().contains { $0.time != nil }, "the bus's own predicted times")
        #expect(TripScreenModel.make(now).header?.direction?.headingPoint == .e)
    }

    @Test func the53ToLambethNorthLowerMarshShowsItsBoundAndStops() async throws {
        let rig = await boardRowTrip(station: charltonHouse, row: row53(), line: "53",
                                     seq: sequence("53", route53, board: charltonHouse.id))
        let now = try #require(rig.session.current)
        let s = TripScreenModel.make(now)
        #expect(s.header?.direction?.text() == "WB" && s.header?.direction?.headingPoint == .w,
                "\(String(describing: s.header?.direction?.text()))")
        let stops = try #require(now.progress?.stops)
        #expect(stops.map(\.id) == Array(route53.dropFirst().map(\.id)))
    }

    @Test func aBusWhoseStopIsNotOnTheLineStillShowsNothingMadeUp() async throws {
        // The broker found no route through the stop: nothing to build from, no guessed list or bound.
        let other = Station(id: "490099999X", name: "Somewhere Else", lat: 51.47, lon: 0.0)
        let rig = await boardRowTrip(station: other, row: row54(), line: "54", seq: sequence("54", route54, board: other.id))
        let now = try #require(rig.session.current)
        #expect(now.progress == nil)
        #expect(TripScreenModel.make(now).header?.direction?.headingPoint == nil)
    }

    @Test func aTubeWithAnUnmatchedFrontDisplayAndNoSignIsStillUnknown() {
        // The rule is for a bus only: a tube station has one id both ways, so its sequence order says nothing about the way.
        let stations = route54.map { LineStation(id: $0.id, name: $0.name, lat: $0.lat, lon: $0.lon) }
        let seq = LineSequence(lineId: "x", lineName: "X", direction: "", stations: stations, stationIndex: 1)
        var order: [String: Int] = [:]
        for (i, s) in stations.enumerated() where order[s.id] == nil { order[s.id] = i }
        var leg = T.busLeg(alight: false)
        leg.board = StopRef(id: wyndcliff.id, name: wyndcliff.name)
        leg.towards = "Woolwich"
        leg.direction = nil
        #expect(VehicleRunTracker.legDirection(leg, sequence: seq, order: order) == nil, "nothing names the way")
        #expect(VehicleRunTracker.preBoardBusWay(leg, order: order, riding: false) == 1, "a bus before boarding: the sequence's own way")
        #expect(VehicleRunTracker.preBoardBusWay(leg, order: order, riding: true) == nil, "on board the bus's calls say the way")
        leg.mode = .tube
        #expect(VehicleRunTracker.preBoardBusWay(leg, order: order, riding: false) == nil, "a tube: unknown, never a guess")
    }

    @Test func theSequencesOrderNeverReplacesADirectionTheRiderSaw() async throws {
        // R76 after a relaunch before boarding: the direction shown when the app was killed stays; the bus sequence's own
        // order is an assumption, not data that says the way afresh.
        let rig = await boardRowTrip(station: wyndcliff, row: row54(), line: "54", seq: sequence("54", route54, board: wyndcliff.id))
        #expect(TripScreenModel.make(rig.session.current).header?.direction?.headingPoint == .e, "worked out before the kill")
        var snap = try #require(rig.store.snapshot)
        snap.lastNow?.leg.direction = DirectionLabel(sign: nil, heading: .se, basis: .endpoints, bearing: 135)
        var engine = TripEngine(resuming: snap)
        #expect(engine.displayDirection?.heading == .se, "carried before the line is known")
        var o = TripObservation(now: T.at(3))
        o.sequence = .fresh(sequence("54", route54, board: wyndcliff.id), asOf: T.at(3))
        engine.ingest(o, rider: RiderContext(fix: nil, status: .denied, now: T.at(3)))
        #expect(engine.displayDirection?.heading == .se, "kept: \(String(describing: engine.displayDirection))")
    }
}
