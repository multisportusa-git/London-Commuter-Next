@testable import Domain
@testable import Application
@testable import Presentation
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// Change 197 (R203). Replayed from the 14-15 Oct corpus (max/x1-circle-ou, 21:39:57 and 21:40:17): between normal answers
// listing Tower Hill, Monument and Cannon Street (due 21:46), TfL answered twice with ONE call, Westminster, five stops
// beyond the rider's stop and 13 minutes away. Change 189 counted both as "beyond it without listing it" and the trip said
// "arrived" ~5.5 min early. An answer beyond the stop now counts only when it lists one of the next two stops after it, or
// the stop is due within 3 min; a glitch neither counts nor clears the streak. The real pass (max/x2-piccadilly-in: answers
// starting at Russell Square right after King's Cross) still counts.

@Suite("Change 197: a one-call glitch far beyond the rider's stop never passes it (R203)")
@MainActor
struct TripAbsentGlitchR203Tests {
    typealias C = TripCircleAlightLoopTests
    typealias B = TripOrderBreakOnBoardR156Tests

    /// St James's Park, the rider's stop, on the test's Circle line.
    static func sjp(_ leg: ReplayFixture.Leg) throws -> Int { try #require(leg.stations.firstIndex { $0.id == "940GZZLUSJP" }) }

    /// TfL's glitch: one call only, five stops beyond the rider's stop (or the last station), far ahead in time.
    static func glitch(_ leg: ReplayFixture.Leg, at first: Date) throws -> [VehicleCall] {
        let k = min(try sjp(leg) + 5, leg.stations.count - 1)
        return [try #require(C.calls(leg, from: k, first: first).first)]
    }

    /// A real pass: the stops from just after the rider's stop.
    static func beyond(_ leg: ReplayFixture.Leg, first: Date) throws -> [VehicleCall] {
        C.calls(leg, from: try sjp(leg) + 1, first: first)
    }

    @Test func twoGlitchAnswersThenNormalNeverPassTheStop() async throws {
        let (rig, calls, leg) = try await B.onBoard()                  // near Tower Hill, St James's Park ~16 min ahead
        for m in [3.5, 4.0] {
            calls.calls = try Self.glitch(leg, at: T.at(m + 13))
            await rig.at(T.at(m))
        }
        #expect(rig.session.engine?.live.reading?.alightReached != true, "a one-call glitch far beyond passed the stop")
        #expect(rig.session.engine?.arrivedAt == nil)
        calls.calls = C.calls(leg, from: 20, first: T.at(5))          // normal again
        await rig.at(T.at(4.5))
        #expect(rig.phase == .onBoard, "\(String(describing: rig.phase))")
        #expect(rig.session.engine?.arrivedAt == nil)
    }

    /// Review (L) B1: on the glitch poll the stops shown keep their last state (carried, as an empty answer's do, R36);
    /// rebuilt from the glitch every stop through the rider's would be ticked for that poll (and a snapshot would keep it).
    @Test func aGlitchPollTicksNoStop() async throws {
        let (rig, calls, leg) = try await B.onBoard()
        let before = try #require(rig.session.current?.progress?.stops)
        calls.calls = try Self.glitch(leg, at: T.at(16.5))
        await rig.at(T.at(3.5))
        let stops = try #require(rig.session.current?.progress?.stops)
        let alight = try #require(stops.first { $0.id == "940GZZLUSJP" })
        #expect(alight.status != .passed, "the rider's stop ticked by a glitch")
        #expect(stops.filter { $0.status == .passed }.count == before.filter { $0.status == .passed }.count,
                "stops ticked by a glitch: \(stops.map(\.status))")
    }

    @Test func normalThenGlitchThenNormalStillRides() async throws {
        let (rig, calls, leg) = try await B.onBoard()
        calls.calls = C.calls(leg, from: 20, first: T.at(4))
        await rig.at(T.at(3.5))
        calls.calls = try Self.glitch(leg, at: T.at(17))
        await rig.at(T.at(4.0))
        calls.calls = C.calls(leg, from: 20, first: T.at(4.5))
        await rig.at(T.at(4.5))
        #expect(rig.session.engine?.arrivedAt == nil, "a glitch between normal answers passed the stop")
        #expect(rig.phase == .onBoard)
    }

    /// Review (L) 2: the train already well past the rider's stop and the stop never listed (it was beyond TfL's horizon,
    /// or a resume long after): answers start several stops beyond it, their first call due within minutes (the train's
    /// real next stop). Two in a row still pass it (Change 189's intent); the guard must not strand the leg.
    @Test func answersWellBeyondWithTheirNextStopDueSoonStillPassIt() async throws {
        let (rig, calls, leg) = try await B.onBoard()
        let s = try Self.sjp(leg)
        for m in [3.5, 4.0] {
            calls.calls = Array(C.calls(leg, from: 19, first: T.at(m + 0.5)).prefix(4))   // the stop beyond TfL's horizon
            await rig.at(T.at(m))
        }
        // T+10: St James's Park's last time (~T+20) is not near and these answers list nothing beside it, so only their
        // first call being due soon can count them.
        for m in [10.0, 10.5] {
            calls.calls = C.calls(leg, from: min(s + 4, leg.stations.count - 2), first: T.at(m + 1))
            await rig.at(T.at(m))
        }
        #expect(rig.session.engine?.live.reading?.alightReached == true, "a train well past the stop never passed it")
    }

    /// Regression (max/x2-piccadilly-in): answers that start right after the rider's stop are the train leaving it, and
    /// a glitch between two of them neither counts nor clears the streak: the second real one passes it.
    @Test func aRealPassStillCountsAndAGlitchBetweenDoesNotClearIt() async throws {
        let (rig, calls, leg) = try await B.onBoard()
        calls.calls = try Self.beyond(leg, first: T.at(4))
        await rig.at(T.at(3.5))
        #expect(rig.session.engine?.live.reading?.alightReached != true, "one answer beyond it is not yet a pass")
        calls.calls = try Self.glitch(leg, at: T.at(17))
        await rig.at(T.at(4.0))
        #expect(rig.session.engine?.live.reading?.alightReached != true)
        calls.calls = try Self.beyond(leg, first: T.at(5))
        await rig.at(T.at(4.5))
        #expect(rig.session.engine?.live.reading?.alightReached == true, "two real answers beyond it, a glitch between: passed")
    }
}
