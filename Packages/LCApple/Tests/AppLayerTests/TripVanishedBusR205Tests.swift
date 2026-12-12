@testable import Domain
@testable import Presentation
@testable import Application
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// Change 198 (R205, P1). I's S2 run, 16 Oct 09:44-09:49 (`.qa/tonight-2026-10-15/s2-486-jubilee/drive-log.txt`): TfL's
// predictions for the 486 LJ61NUW went EMPTY 09:44:24-09:47:10 while its last estimate at Nadine St M was ~09:48:35, and
// came back at 09:47:26 with the stop 59 s ahead (it called ~09:48:50). Two empty answers made the trip say "09:47 didn't
// show · next 10:03" 40 s into the gap, 3.5 min before the bus was due, and the trip never looked at that bus again: the
// rider was told to wait 16 min for a bus 1 min away.
// Here: the bus (YX61DPF) is due at Stop 1 at 08:13 (T.at(8)); the next one (YX62ABC) at 08:21.

@MainActor
@Suite struct TripVanishedBusR205Tests {
    static let next = T.row(line: "486", mode: .bus, at: T.at(16), platform: "M", vehicle: "YX62ABC")
    static func ours(at t: Date) -> Departure { T.row(line: "486", mode: .bus, at: t, platform: "M", vehicle: "YX61DPF") }

    func rig(walk: Double? = nil) throws -> BrokerRig {
        let r = BrokerRig()
        try r.sequence("486", T.busSequence)
        try r.arrivals("S1", [Self.ours(at: T.at(8)), Self.next])
        try r.vehicle("YX61DPF", T.busCalls(from: 0, first: T.at(6)))
        try r.vehicle("YX62ABC", T.busCalls(from: 0, first: T.at(14)))
        r.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: walk)])))
        return r
    }

    /// TfL loses the bus: no calls, no row at the stop.
    func vanish(_ r: BrokerRig) throws {
        try r.arrivals("S1", [Self.next])
        try r.vehicle("YX61DPF", [VehicleCall]())
    }

    /// The same bus is listed again at the stop, due at `t`.
    func reappear(_ r: BrokerRig, at t: Date) throws {
        try r.arrivals("S1", [Self.ours(at: t), Self.next])
        try r.vehicle("YX61DPF", T.busCalls(from: 1, first: t))
    }

    /// I's timeline: gone 4.5 min before it was due, back 1 min before. Never "didn't show"; still the rider's bus.
    @Test func aBusLostByTfLWellBeforeItsTimeIsNotAGhostAndIsFollowedWhenItComesBack() async throws {
        let r = try rig()
        await r.at(T.t0)
        #expect(r.now?.vehicle?.run?.vehicle == "YX61DPF", "precondition")
        try vanish(r)
        for m in [3.5, 3.75, 4.0, 4.5, 5.0, 5.5, 6.0, 6.5, 6.75] {
            await r.at(T.at(m))
            #expect(r.issue(.ghost) == nil, "at +\(m) min (due at +8): empty answers are no data, not a bus that didn't show")
            #expect(r.now?.vehicle?.run?.vehicle == "YX61DPF", "at +\(m) min: still the rider's bus")
        }
        try reappear(r, at: T.at(8))
        await r.at(T.at(7))
        #expect(r.issue(.ghost) == nil)
        #expect(r.now?.vehicle?.run?.vehicle == "YX61DPF")
        #expect(r.text == "486 in 1 min · Stop M")
        #expect(r.now?.freshness.kind == .live, "back in a fresh answer: live again")
        #expect(r.now?.vehicle?.departs?.basis == .live)
    }

    /// J's condition (a): while TfL has lost the bus, its time is the last good answer, shown with its age, never as live.
    @Test func whileTheBusIsLostItsTimeIsTheLastGoodAnswerWithItsAgeNotLive() async throws {
        let r = try rig()
        await r.at(T.t0)
        await r.at(T.at(3))
        #expect(r.now?.freshness.kind == .live, "precondition: last seen live at +3")
        try vanish(r)
        await r.at(T.at(3.5))
        await r.at(T.at(4))
        let m = try #require(r.now)
        #expect(m.freshness.kind == .stale, "a bus TfL lost is not shown live")
        #expect(m.freshness.reasonCode == TripFreshness.lostTrackReason)
        #expect(m.freshness.asOf == T.at(3), "lost since the last answer that had it")
        #expect(m.vehicle?.departs?.basis != .live, "its time is carried, not live")
        #expect(m.vehicle?.departs?.best == T.at(8), "the last good estimate is kept")
        let line = TripScreenModel.make(m).stateLine(now: T.at(4))
        #expect(line?.text() == "Lost track of this bus since 08:08")
    }

    /// A real no-show: lost and never back. It is a ghost at its own time, and the next bus becomes the plan.
    @Test func aBusThatNeverComesBackIsAGhostAtItsTime() async throws {
        let r = try rig()
        await r.at(T.t0)
        try vanish(r)
        await r.at(T.at(3.5))
        await r.at(T.at(4))
        await r.at(T.at(6.5))
        #expect(r.issue(.ghost) == nil, "1.5 min before its time: not yet")
        await r.at(T.at(7.1))
        #expect(r.text == "08:13 didn't show · next 08:21")
        #expect(r.issue(.ghost)?.severity == .warning)
        #expect(r.now?.vehicle?.run?.vehicle == "YX62ABC", "the next bus is now the plan")
    }

    /// J's condition (b): a ghost whose bus comes back with the stop still ahead is the rider's bus again, even when it
    /// comes back LATE, after its old time.
    @Test func aGhostThatComesBackLateWithTheStopAheadIsTheRidersBusAgain() async throws {
        let r = try rig()
        await r.at(T.t0)
        try vanish(r)
        await r.at(T.at(7))
        await r.at(T.at(7.5))
        #expect(r.text == "08:13 didn't show · next 08:21", "precondition")
        #expect(r.now?.vehicle?.run?.vehicle == "YX62ABC")
        try reappear(r, at: T.at(10))
        await r.at(T.at(8.5))
        #expect(r.issue(.ghost) == nil, "it came back: no 'didn't show'")
        #expect(r.now?.vehicle?.run?.vehicle == "YX61DPF", "the rider's bus again, not the one 8 min later")
        #expect(r.now?.vehicle?.departs?.best == T.at(10))
        #expect(r.now?.vehicle?.departs?.basis == .live)
    }

    /// The same bus listed again with a time the rider can no longer make (TfL still listing it 42 s after it was due) is
    /// not taken back: the next bus stays the plan.
    @Test func aGhostListedAgainOutOfReachIsNotTakenBack() async throws {
        let r = try rig()
        await r.at(T.t0)
        try vanish(r)
        await r.at(T.at(7))
        await r.at(T.at(7.5))
        #expect(r.now?.vehicle?.run?.vehicle == "YX62ABC", "precondition: ghost, next bus planned")
        try reappear(r, at: T.at(7.8))
        await r.at(T.at(8.5))
        #expect(r.now?.vehicle?.run?.vehicle == "YX62ABC", "listed 42 s after its time: out of reach, still the next bus")
    }

    /// R206 (L's review of Change 197, S1): before boarding, a TfL glitch answer listing ONE stop far beyond the rider's
    /// (Stop 6, 13 min away) while the bus is still 5 min from the stop is no data: it never says the bus left.
    @Test func aGlitchAnswerFarBeyondTheStopBeforeBoardingNeverSaysTheBusLeft() async throws {
        let r = try rig()
        await r.at(T.t0)
        try r.vehicle("YX61DPF", [T.call("S6", "Stop 6", T.at(16))])
        await r.at(T.at(3))
        #expect(r.issue(.didYouBoard) == nil, "one glitch answer: the bus has not left")
        #expect(r.now?.phase == .planned)
        #expect(r.now?.vehicle?.run?.vehicle == "YX61DPF")
        try r.vehicle("YX61DPF", T.busCalls(from: 0, first: T.at(6)))
        await r.at(T.at(3.5))
        #expect(r.issue(.didYouBoard) == nil)
        #expect(r.text == "486 in 4 min · Stop M", "its own time again, not left")
    }

    /// Review 1 of Change 198 (L) B1: the glitch must not move the tracker on either. The next real answer is read (the
    /// boarding time comes from the bus's own calls, not the board row), and a real departure afterwards still leaves.
    @Test func afterAGlitchBeforeBoardingTheBusIsStillFollowedByItsOwnCalls() async throws {
        let r = try rig()
        await r.at(T.t0)
        try r.vehicle("YX61DPF", [T.call("S6", "Stop 6", T.at(16))])
        await r.at(T.at(3))
        try r.vehicle("YX61DPF", T.busCalls(from: 0, first: T.at(6)))
        await r.at(T.at(3.5))
        let reading = try #require(r.session.engine?.live.reading)
        #expect(reading.boardingTime != nil, "the real answer after a glitch was cut as the bus's next trip")
        #expect(reading.lostSince == nil)
        try r.arrivals("S1", [Self.next])
        try r.vehicle("YX61DPF", T.busCalls(from: 2, first: T.at(10)))
        await r.at(T.at(8.5))
        await r.at(T.at(9))
        #expect(r.issue(.didYouBoard) != nil, "a real departure after the glitch still leaves")
    }

    /// Review 1 of Change 198 (L) B1, on board: a one-call glitch between the bus and the rider's stop (Stop 5, 13 min
    /// away; the rider gets off at Stop 6) never blinds the tracker: the next real answer is followed, nothing is "lost",
    /// the arrival time is the calls' own.
    @Test func onBoardAGlitchBeforeTheRidersStopNeverBlindsTheTracker() async throws {
        let loc = FakeLocation(status: .authorized)
        let r = BrokerRig(location: loc)
        try r.sequence("486", T.busSequence)
        try r.arrivals("S1", [Self.ours(at: T.at(8)), Self.next])
        try r.vehicle("YX61DPF", T.busCalls(from: 0, first: T.at(6)))
        var leg = T.busLeg(walk: nil, arrival: T.at(18))
        leg.alight = StopRef(id: "S6", name: "Stop 6", point: "F", pointKind: .stopLetter, latitude: T.busStops[6].lat, longitude: T.busStops[6].lon)
        r.session.start(TripStartRequest(plan: T.plan([leg])))
        loc.put(T.busStops[1].lat, T.busStops[1].lon, at: T.t0)
        await r.at(T.t0)
        try r.arrivals("S1", [Self.next])
        try r.vehicle("YX61DPF", T.busCalls(from: 2, first: T.at(10)))
        await r.at(T.at(9))
        #expect(r.now?.phase == .onBoard, "precondition: on board")
        try r.vehicle("YX61DPF", [T.call("S5", "Stop 5", T.at(22.5))])
        await r.at(T.at(9.5))
        try r.vehicle("YX61DPF", T.busCalls(from: 2, first: T.at(10.2)))
        await r.at(T.at(10))
        let reading = try #require(r.session.engine?.live.reading)
        #expect(reading.lostSince == nil, "the real answer after a glitch was cut: 'Lost track' for the whole ride")
        #expect(reading.alightTime != nil, "the rider's stop has its time from the calls")
        #expect(r.now?.freshness.kind == .live)
    }

    /// A bus that really left (its calls show it past the stop) still leaves: "did you get on?", not held as lost.
    @Test func aBusThatReallyLeftIsNotHeldAsLost() async throws {
        let r = try rig()
        await r.at(T.t0)
        try r.arrivals("S1", [Self.next])
        try r.vehicle("YX61DPF", T.busCalls(from: 2, first: T.at(10)))
        await r.at(T.at(8.5))
        await r.at(T.at(9))
        #expect(r.issue(.ghost) == nil)
        #expect(r.now?.freshness.reasonCode != TripFreshness.lostTrackReason, "it left; it isn't lost")
        #expect(r.issue(.didYouBoard) != nil, "no fix: the rider is asked, nothing assumed")
    }
}
