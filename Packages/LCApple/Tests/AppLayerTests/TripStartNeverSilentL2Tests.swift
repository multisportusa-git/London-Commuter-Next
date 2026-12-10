@testable import Domain
@testable import Application
@testable import Device
@testable import Presentation
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// L2 run 6 (25 Oct): a Jubilee row tap at North Greenwich opened no trip and said nothing. Robustness rule: a tap that
// cannot start a trip is never silent. A plan with no legs used to report `.started` and open a screen with no trip
// (nothing drawn); now it says so and opens nothing.

@MainActor
@Suite struct TripStartNeverSilentL2Tests {
    @Test func aPlanWithNoLegsIsNeverReportedStartedAndIsNeverSilent() async throws {
        let r = Rig()
        let root = TripRoot(session: { r.session }, lock: AppLock(locked: false), isEnabled: { true }, now: { Date() })
        let empty = PlannedTrip(id: "board-empty", legs: [], origin: .newBoard, createdAt: T.t0)
        let outcome = root.start(TripStartRequest(plan: empty))
        #expect(outcome != .started, "an empty plan was reported started (the screen opened with nothing on it)")
        #expect(!root.isTripOpen, "the trip screen was opened for a trip that never started")
        #expect(!root.showsTripScreen)
        #expect(outcome == .couldNotStart)
        #expect(root.startFailed, "nothing told the rider the tap did nothing")
        root.dismissStartFailed()
        #expect(!root.startFailed)
    }

    /// With a trip already running, an empty plan never puts up "End this trip?" (that would end a real trip for nothing):
    /// the running trip carries on and the rider is told the new one could not start.
    @Test func anEmptyPlanNeverAsksToReplaceTheRunningTrip() async throws {
        let r = Rig()
        r.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil)]), alreadyOnBoard: true))
        let root = TripRoot(session: { r.session }, lock: AppLock(locked: false), isEnabled: { true }, now: { Date() })
        #expect(r.session.isActive, "precondition")
        let outcome = root.start(TripStartRequest(plan: PlannedTrip(id: "board-empty", legs: [], origin: .newBoard, createdAt: T.t0)))
        #expect(outcome == .couldNotStart)
        #expect(root.pendingStart == nil)
        #expect(root.startFailed)
        #expect(r.session.isActive && r.session.current != nil, "the running trip was touched")
    }

    /// A real start clears an earlier couldn't-start message.
    @Test func aGoodStartClearsTheMessage() async throws {
        let r = Rig()
        let root = TripRoot(session: { r.session }, lock: AppLock(locked: false), isEnabled: { true }, now: { Date() })
        _ = root.start(TripStartRequest(plan: PlannedTrip(id: "e", legs: [], origin: .newBoard, createdAt: T.t0)))
        #expect(root.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil)]))) == .started)
        #expect(!root.startFailed)
        #expect(root.isTripOpen)
    }
}
