@testable import Domain
@testable import Application
@testable import Presentation
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// Change 189 (R156, P1): the order-break hazard ON BOARD. Change 176 stopped an out-of-order call from passing the rider's
// stop before boarding; once riding, one TfL answer listing Victoria a second before St James's Park still cut the calls
// at that break ("beyond" the rider's stop, and not it) and the trip said "arrived" up to 16 minutes early on the tube:
// a wrong answer shown as right. A tube or rail stop is now passed by its absence only when it was listed and its last
// time is near (as trams, Change 151), or when two fresh answers in a row both go beyond it.

@Suite("Change 189: an out-of-order call on board never passes the rider's stop early (R156)")
@MainActor
struct TripOrderBreakOnBoardR156Tests {
    typealias C = TripCircleAlightLoopTests

    /// Board at Aldgate as in Change 176, then ride: Tower Hill (19) next from +2.5. St James's Park (27) is 8 stations,
    /// about 16 minutes, ahead.
    static func onBoard() async throws -> (Rig, CallsBox, ReplayFixture.Leg) {
        let (rig, calls, leg) = try await C.atThePlatform()
        calls.calls = C.calls(leg, from: 19, first: T.at(4))
        for m in [2.5, 3.0] { await rig.at(T.at(m)) }
        #expect(rig.phase == .onBoard, "\(String(describing: rig.phase))")
        return (rig, calls, leg)
    }

    /// The calls from station `k`, with the stop after `stopId` listed a second before it (TfL's order break, g080).
    static func swapped(_ leg: ReplayFixture.Leg, from k: Int, first: Date, before stopId: String) -> [VehicleCall] {
        var list = C.calls(leg, from: k, first: first)
        guard let s = list.firstIndex(where: { $0.stopId == stopId }), list.indices.contains(s + 1),
              let at = ReplayCorpus.date(list[s].expectedAt) else { return list }
        let next = list[s + 1]
        list[s + 1] = list[s]
        list[s] = VehicleCall(stopId: next.stopId, stopName: next.stopName, expectedAt: T.iso(at.addingTimeInterval(-1)))
        return list
    }

    @Test func oneOutOfOrderAnswerOnBoardNeverPassesTheRidersStop() async throws {
        let (rig, calls, leg) = try await Self.onBoard()
        // +3.5: still near Tower Hill; one answer lists Victoria a second before St James's Park (~16 min away).
        calls.calls = Self.swapped(leg, from: 19, first: T.at(4), before: "940GZZLUSJP")
        await rig.at(T.at(3.5))
        #expect(rig.session.engine?.live.reading?.alightReached == false, "one out-of-order answer is not a pass")
        #expect(rig.session.engine?.arrivedAt == nil)
        #expect(rig.phase == .onBoard, "\(String(describing: rig.phase))")
        // TfL's next answer is in order again: still riding, the stop still ahead.
        calls.calls = C.calls(leg, from: 20, first: T.at(5))
        await rig.at(T.at(4.0))
        #expect(rig.session.engine?.arrivedAt == nil)
        #expect(rig.session.current?.leg.alight?.id == "940GZZLUSJP")
    }

    @Test func theSameOrderBreakTwiceInARowStillNeverPassesIt() async throws {
        // TfL's caches can repeat a bad list: St James's Park is still in the answer (after Victoria), so it is still
        // predicted, however many answers cut "beyond" it.
        let (rig, calls, leg) = try await Self.onBoard()
        for (m, first) in [(3.5, 4.0), (4.0, 4.5), (4.5, 5.0)] {
            calls.calls = Self.swapped(leg, from: 19, first: T.at(first), before: "940GZZLUSJP")
            await rig.at(T.at(m))
        }
        #expect(rig.session.engine?.live.reading?.alightReached == false)
        #expect(rig.session.engine?.arrivedAt == nil)
    }

    @Test func answersThatEndBeforeTheStopDoNotCountTowardsPassingIt() async throws {
        // Review 1 (B1): the stop is beyond TfL's horizon, so answers end before it (Tower Hill to Temple, 19-24) for
        // many polls. They must not count as "not listing it": then ONE omitting answer going beyond it would pass it at
        // once (District, Upminster to Westminster: "arrived" ~8 min early).
        let (rig, calls, leg) = try await Self.onBoard()
        for m in [3.5, 4.0, 4.5, 5.0] {
            calls.calls = Array(C.calls(leg, from: 19, first: T.at(m + 0.5)).prefix(6))
            await rig.at(T.at(m))
        }
        func skipping(_ first: Date) -> [VehicleCall] { C.calls(leg, from: 25, first: first).filter { $0.stopId != "940GZZLUSJP" } }
        calls.calls = skipping(T.at(6))
        await rig.at(T.at(5.5))
        #expect(rig.session.engine?.live.reading?.alightReached != true, "one answer beyond it after answers short of it")
        calls.calls = skipping(T.at(6.5))
        await rig.at(T.at(6.0))
        #expect(rig.session.engine?.live.reading?.alightReached == true, "two answers in a row go beyond it: passed")
    }

    @Test func alternatingCachesStillArriveOnTimeThroughTheNearRule() async throws {
        // Review 1: TfL's caches alternate; A omits the stop (going beyond it), B lists it with a near time. The first A
        // after B passes it through the near rule, not the streak.
        let (rig, calls, leg) = try await Self.onBoard()
        // A: the omitting cache, Westminster then Victoria (St James's Park left out). It never skips the stops before it:
        // a list starting past them would move the run on and every later answer would read as behind it.
        func a(_ first: Date) -> [VehicleCall] { C.calls(leg, from: 26, first: first).filter { $0.stopId != "940GZZLUSJP" } }
        calls.calls = a(T.at(10.5))
        await rig.at(T.at(10.0))
        #expect(rig.session.engine?.live.reading?.alightReached != true, "one A, the stop's last time far off")
        calls.calls = C.calls(leg, from: 26, first: T.at(10.75))   // B: Westminster, then St James's Park at +12.75
        await rig.at(T.at(10.5))
        #expect(rig.session.engine?.live.reading?.alightReached != true)
        calls.calls = a(T.at(12.0))
        await rig.at(T.at(11.5))
        #expect(rig.session.engine?.live.reading?.alightReached == true, "dropped within 90 s of its last time: reached")
    }

    @Test func anAnswerListingTheStopBetweenOmittingOnesResetsTheCount() async throws {
        // Re-review (G): A omits the stop (going beyond it), B lists it more than 90 s away. B resets the count, so the
        // next A is one in a row (not passed); only the A after that is two.
        let (rig, calls, leg) = try await Self.onBoard()
        func a(_ first: Date) -> [VehicleCall] { C.calls(leg, from: 26, first: first).filter { $0.stopId != "940GZZLUSJP" } }
        calls.calls = a(T.at(10.5))
        await rig.at(T.at(10.0))
        calls.calls = C.calls(leg, from: 26, first: T.at(12))   // B: St James's Park at +14, over 90 s away
        await rig.at(T.at(10.5))
        calls.calls = a(T.at(11.0))
        await rig.at(T.at(10.75))
        #expect(rig.session.engine?.live.reading?.alightReached != true, "B reset the count: one A in a row")
        calls.calls = a(T.at(11.25))
        await rig.at(T.at(11.0))
        #expect(rig.session.engine?.live.reading?.alightReached == true, "two A answers in a row go beyond it: passed")
    }

    // Guards: real passes still end the leg.

    @Test func theRidersStopDroppedWhenItsTimeHasComeIsStillReached() async throws {
        let (rig, calls, leg) = try await Self.onBoard()
        // Ride on to Westminster (26), the stop before St James's Park (27): St James's Park at +12.5.
        calls.calls = C.calls(leg, from: 26, first: T.at(10.5))
        for m in stride(from: 3.5, through: 10.0, by: 0.5) { await rig.at(T.at(m)) }
        #expect(rig.session.engine?.arrivedAt == nil, "not there yet")
        // TfL drops St James's Park as the train reaches it: Victoria (28) next. Its last time (+12.5) is within 90 s.
        calls.calls = C.calls(leg, from: 28, first: T.at(13))
        await rig.at(T.at(11.5))
        await rig.at(T.at(12.0))
        #expect(rig.session.engine?.live.reading?.alightReached == true, "dropped as its time came: reached")
    }

    @Test func aStopNeverListedIsPassedOnceTwoAnswersGoBeyondIt() async throws {
        let (rig, calls, leg) = try await Self.onBoard()
        // The train runs through St James's Park without stopping: TfL never lists it, and every answer (from Embankment,
        // 25) goes on past it.
        func skipping(_ first: Date) -> [VehicleCall] { C.calls(leg, from: 25, first: first).filter { $0.stopId != "940GZZLUSJP" } }
        calls.calls = skipping(T.at(8))
        await rig.at(T.at(6.0))
        #expect(rig.session.engine?.live.reading?.alightReached != true, "one answer is not enough")
        calls.calls = skipping(T.at(8.5))
        await rig.at(T.at(6.5))
        #expect(rig.session.engine?.live.reading?.alightReached == true, "two answers in a row go beyond it: passed")
    }
}
