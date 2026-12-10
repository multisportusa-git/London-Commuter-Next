@testable import Domain
@testable import Application
@testable import Device
@testable import Presentation
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Observation
import Testing

// L2 follow-up (review of #497): a start the root reports `.started` but which leaves no trip to show (the session has no
// `current`, or it is already `.abandoned`) draws nothing: still a silent tap. The root checks right after `session.start`
// (in `start` and in `confirmReplacement`) and says "Couldn't start this trip". And the message never outlives Labs
// `newTrip` being switched off.

/// A session whose start yields `after` (nil = no trip at all).
@MainActor
@Observable
private final class NothingStartsSession: TripSessionProviding {
    var current: NowModel?
    let after: NowModel?
    init(current: NowModel? = nil, after: NowModel?) { self.current = current; self.after = after }
    func start(_ request: TripStartRequest) { current = after }
    func send(_ intent: TripIntent) {}
    func replan(with route: JourneyRoute) -> Bool { false }
    func resumeIfNeeded() async {}
    func end() { current = nil }
}

@MainActor
@Suite struct TripStartNeverSilentL2bTests {
    let request = TripStartRequest(plan: T.plan([T.busLeg(walk: nil)]))

    @Test(arguments: [false, true])
    func aStartThatLeavesNothingToShowSaysSo(abandoned: Bool) {
        let s = NothingStartsSession(after: abandoned ? TripFixtures.make(.abandoned) : nil)
        let root = TripRoot(session: { s }, lock: AppLock(locked: false), isEnabled: { true }, now: { Date() })
        let outcome = root.start(request)
        #expect(!root.showsTripScreen, "precondition: nothing to show")
        #expect(root.startFailed, "a .started that shows nothing was silent")
        #expect(outcome == .couldNotStart)
        #expect(!root.isTripOpen)
    }

    @Test(arguments: [false, true])
    func aReplacementThatLeavesNothingToShowSaysSo(abandoned: Bool) {
        let s = NothingStartsSession(current: TripFixtures.make(.onBoard), after: abandoned ? TripFixtures.make(.abandoned) : nil)
        let root = TripRoot(session: { s }, lock: AppLock(locked: false), isEnabled: { true }, now: { Date() })
        #expect(root.start(request) == .awaitingReplacementConfirm, "precondition")
        root.confirmReplacement()
        #expect(root.pendingStart == nil)
        #expect(!root.showsTripScreen)
        #expect(root.startFailed, "an \"End trip\" answer that started nothing was silent")
    }

    @Test func switchingNewTripOffTakesTheMessageAway() {
        let flag = FlagBox(true)
        let s = NothingStartsSession(after: nil)
        let root = TripRoot(session: { s }, lock: AppLock(locked: false), isEnabled: { flag.on }, now: { Date() })
        _ = root.start(TripStartRequest(plan: PlannedTrip(id: "e", legs: [], origin: .newBoard, createdAt: T.t0)))
        #expect(root.startFailed, "precondition")
        flag.on = false
        root.flagTurnedOff()
        #expect(!root.startFailed, "the couldn't-start message outlived the flag")
    }
}
