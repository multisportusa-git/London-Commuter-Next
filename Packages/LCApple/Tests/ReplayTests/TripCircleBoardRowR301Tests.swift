@testable import Presentation
@testable import Application
@testable import Domain
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// Change 206 (R301, R302, P1). D on JB's phone, 16 Oct 10:48-10:56 (build 2a5ce9e+, -labs newBoard,newTrip): a new-board row
// tap at Aldgate (Circle, train 205, "Eastbound", towards Edgware Road) opened a trip that stayed "Circle in 0 min ·
// Platform 1 · Live" after the train had left, then "Now 10:52, was 10:50 · Live" two stations on, and never offered
// "I'm on" (`.qa/postinstall-2026-10-16/circle-ald-sjp/`). A board-row trip has no alighting stop, so Change 176's fix (the
// stop decides the way) does not apply: the tracker took the way from the nearer "Edgware Road" (behind Aldgate, R151's
// guess), read every forward answer as "the other way for now", and returned an empty reading whose `directionKnown`
// (true by default) closed the engine's board-row fallback too. Nothing could ever say the train left.

@Suite("Change 206: a Circle train from a board row with no stop leaves, and the rider is asked (R301, R302)")
@MainActor
struct TripCircleBoardRowR301Tests {
    typealias C = TripCircleAlightLoopTests

    /// D's case: "Track" from the Aldgate board row, no alighting stop (`TripBridge.trackFromBoard`). `located`: the board
    /// station has coordinates and the rider's fix is at Aldgate (else, as on the phone, no coordinates and no fix).
    static func fromTheBoardRow(located: Bool) async throws -> (Rig, CallsBox, ReplayFixture.Leg) {
        let leg = try C.leg()
        let seq = C.sequence(leg)
        let ald = try #require(leg.stations.first { $0.id == "940GZZLUALD" })
        let board = located ? Station(id: ald.id, name: ald.name, lat: ald.lat, lon: ald.lon) : Station(id: ald.id, name: ald.name)
        let calls = CallsBox()
        let location = FakeLocation(status: located ? .authorized : .denied)
        let rig = Rig(now: T.t0, location: location)
        let clock = rig.clock
        rig.provider.sequence = { _, _ in .fresh(seq, asOf: clock.now) }
        rig.provider.vehicle = { _, _ in .fresh(calls.calls, asOf: clock.now) }
        rig.provider.arrivals = { id in
            let rows = calls.calls.filter { $0.stopId == id }.compactMap { c in ReplayCorpus.date(c.expectedAt).map(C.row) }
            return .fresh(rows, asOf: clock.now)
        }
        let plan = TripBridge.plan(station: board, departure: C.row(T.at(2)), lineID: "circle", origin: .newBoard, now: T.t0,
                                   id: "c206", alight: nil)
        rig.session.start(TripStartRequest(plan: plan, alreadyOnBoard: false))
        for m in stride(from: 0.0, through: 2.0, by: 0.5) {
            calls.calls = C.calls(leg, from: 18, first: T.at(m).addingTimeInterval(30))
            if located { location.put(ald.lat ?? 0, ald.lon ?? 0, at: T.at(m)) }
            await rig.at(T.at(m))
        }
        return (rig, calls, leg)
    }

    @Test func theNearerNameStillGuessesBackwardsAtAldgate() throws {
        // Documents the guess the tracker must no longer trust (R151): Edgware Road 9 back is nearer than 36 forward.
        let leg = try C.leg()
        let seq = C.sequence(leg)
        var order: [String: Int] = [:]
        for (i, s) in seq.stations.enumerated() where order[s.id] == nil { order[s.id] = i }
        let circle = TripPlanLeg(id: "c", mode: .tube, line: LineRef(id: "circle", name: "Circle"),
                                 board: StopRef(id: "940GZZLUALD", name: "Aldgate Underground Station"), alight: nil, towards: C.towards)
        #expect(VehicleRunTracker.legDirection(circle, sequence: seq, order: order, sign: "Eastbound") == -1)
        #expect(VehicleRunTracker.wayIsNearerNameGuess(circle, sequence: seq, sign: "Eastbound"))
    }

    @Test func aBoardRowCircleTrainFromAldgateWithNoStopLeaves() async throws {
        let (rig, calls, leg) = try await Self.fromTheBoardRow(located: true)
        #expect(rig.session.current?.leg.alight == nil, "a board-row trip has no stop")
        #expect(rig.phase?.isPreBoard == true, "at the platform: \(String(describing: rig.phase))")
        // The train has called at Aldgate: Tower Hill (19) next.
        calls.calls = C.calls(leg, from: 19, first: T.at(4))
        for m in [2.5, 3.0] { await rig.at(T.at(m)) }
        #expect(rig.session.engine?.live.reading?.leftBoarding == true, "the run's own calls through Aldgate say the way")
        #expect(rig.phase == .onBoard, "the rider was at the platform when it left: \(String(describing: rig.phase))")
    }

    /// R302: no coordinates for the board station and no fix (underground): the rider is asked "Did you get on?" once the
    /// train is seen to leave, with "I'm on".
    @Test func noFixNoCoordinatesAsksAndOffersImOn() async throws {
        let (rig, calls, leg) = try await Self.fromTheBoardRow(located: false)
        calls.calls = C.calls(leg, from: 19, first: T.at(4))
        for m in [2.5, 3.0, 3.5, 4.0] { await rig.at(T.at(m)) }
        #expect(rig.session.engine?.live.asked != nil, "never asked: \(String(describing: rig.phase))")
        #expect(rig.phase == .atStop, "\(String(describing: rig.phase))")
        #expect(TripScreenModel.make(rig.session.current).now.actions.contains(.imOn))
    }

    /// Review 1 (L, S1): one answer's NEXT call after Aldgate is not enough: a TfL order break listing Liverpool Street (17)
    /// before Tower Hill (19) would latch the way backwards for the whole trip. The way is the majority of the later calls.
    @Test func anOrderBreakRightAfterTheStopNeverTurnsTheWay() throws {
        let leg = try C.leg()
        let seq = C.sequence(leg)
        var order: [String: Int] = [:]
        for (i, s) in seq.stations.enumerated() where order[s.id] == nil { order[s.id] = i }
        var list = C.calls(leg, from: 18, first: T.at(1))
        let lvt = T.call(leg.stations[17].id, leg.stations[17].name, T.at(1.5))
        list.insert(lvt, at: 1)
        #expect(VehicleRunTracker.wayThrough("940GZZLUALD", list, order: order) == 1)
        #expect(VehicleRunTracker.wayThrough("940GZZLUALD", Array(list.prefix(2)), order: order) == nil,
                "one call the other way alone says nothing for sure")
    }

    /// J: an answer read as "the other way" must never block "left" for good: the way is then not known, so the board
    /// row's absence (two fresh boards, 90 s past its time) can still say it left.
    @Test func anOtherWayOnlyAnswerLeavesTheWayUnknown() throws {
        let leg = try C.leg()
        let seq = C.sequence(leg)
        // A leg whose way is known (St James's Park, +1) and a run seen only the other way (Liverpool Street back to Moorgate).
        let circle = TripPlanLeg(id: "c", mode: .tube, line: LineRef(id: "circle", name: "Circle"),
                                 board: StopRef(id: "940GZZLUALD", name: "Aldgate Underground Station"),
                                 alight: StopRef(id: "940GZZLUSJP", name: "St. James's Park Underground Station"), towards: C.towards)
        let ctx = RunContext(now: T.at(1), leg: circle, run: nil, sequence: seq, departure: T.at(2))
        let back = [17, 16, 15].map { i in T.call(leg.stations[i].id, leg.stations[i].name, T.at(Double(18 - i) * 2)) }
        var t = VehicleRunTracker(mode: .tube)
        let r = t.read(.vehicle(.fresh(back, asOf: T.at(1))), ctx)
        #expect(!r.leftBoarding)
        #expect(r.directionKnown == false, "an empty 'other way' reading said the way was known")
    }
}
