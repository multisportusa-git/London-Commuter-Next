import Domain
import Foundation
import Testing

// Change 236 (R173): the trip's key moments ("leave now", "get off next stop", "change here") alert the rider once, on
// the moment they begin, never again on a re-tick, a flap or a relaunch. The detector is pure: the session feeds it each
// published state and delivers what it returns.

@Suite("Change 236: trip nudges fire once per moment (R173)")
struct TripNudgeDetectorTests {
    static let t0 = Date(timeIntervalSince1970: 1_792_000_000)

    static func line(_ phase: LegPhase) -> TripLine {
        switch phase {
        case .planned: TripLine(.leaveBy, TripLineArgs(time: t0.addingTimeInterval(60), stop: "Stop 1"))
        case .walking: TripLine(.walkMakeIt, TripLineArgs(time: t0.addingTimeInterval(300), point: "M", pointKind: .stopLetter))
        case .approaching: TripLine(.getOffNext, TripLineArgs(stop: "Stop 5"))
        case .interchange: TripLine(.walkMakeIt, TripLineArgs(time: t0.addingTimeInterval(900), point: "3", pointKind: .platform))
        default: TripLine(.rideTo, TripLineArgs(count: 3, stop: "Stop 5"))
        }
    }

    func input(_ phase: LegPhase, leg: String = "L1", index: Int = 0, trip: String = "trip", alert: TripLine? = nil,
               at seconds: TimeInterval) -> TripNudgeInput {
        TripNudgeInput(tripID: trip, legID: leg, legIndex: index, phase: phase, line: Self.line(phase), alertLine: alert,
                       now: Self.t0.addingTimeInterval(seconds))
    }

    @Test func getOffNextFiresOnceOnEnteringTheApproach() throws {
        var d = TripNudgeDetector()
        #expect(d.observe(input(.onBoard, at: 0)) == nil, "the first state is the baseline")
        let nOpt = d.observe(input(.approaching, at: 15))
        let n = try #require(nOpt)
        #expect(n.kind == .getOffNext)
        #expect(n.line.kind == .getOffNext && n.line.args.stop == "Stop 5")
        for t in [30.0, 45, 60] { #expect(d.observe(input(.approaching, at: t)) == nil, "a re-tick never repeats it") }
        // A flap (the run's calls answered late) back to on board and into the approach again: still once.
        #expect(d.observe(input(.onBoard, at: 75)) == nil)
        #expect(d.observe(input(.approaching, at: 90)) == nil)
    }

    @Test func changeHereFiresOncePerChangeAndEachLegHasItsOwnApproach() throws {
        var d = TripNudgeDetector()
        _ = d.observe(input(.onBoard, at: 0))
        #expect(d.observe(input(.approaching, at: 10))?.kind == .getOffNext)
        // During the interchange the leg in hand is the NEXT one.
        let changeOpt = d.observe(input(.interchange, leg: "L2", index: 1, at: 20))
        let change = try #require(changeOpt)
        #expect(change.kind == .changeHere)
        #expect(d.observe(input(.interchange, leg: "L2", index: 1, at: 30)) == nil)
        _ = d.observe(input(.atStop, leg: "L2", index: 1, at: 40))
        _ = d.observe(input(.onBoard, leg: "L2", index: 1, at: 50))
        #expect(d.observe(input(.approaching, leg: "L2", index: 1, at: 60))?.kind == .getOffNext, "the second leg's own approach")
        #expect(d.observe(input(.interchange, leg: "L3", index: 2, at: 70))?.kind == .changeHere, "the second change")
    }

    @Test func leaveNowFiresWhenTheClockMovesTheRiderFromPlannedToWalking() throws {
        var d = TripNudgeDetector()
        #expect(d.observe(input(.planned, at: 0)) == nil)
        #expect(d.observe(input(.planned, at: 30)) == nil)
        let nOpt = d.observe(input(.walking, at: 60))
        let n = try #require(nOpt)
        #expect(n.kind == .leaveNow)
        #expect(n.line.kind == .leaveBy, "the words the rider was shown: Leave by {time} · {stop}")
        #expect(d.observe(input(.walking, at: 90)) == nil)
    }

    @Test func leaveNowAfterARelaunchPastTheLeaveByTimeIsNotSent() {
        // Review (Opus): the app was killed while "Leave by" showed (t0+60) and reopened 25 minutes later; the first tick is the
        // baseline and the clock then moves planned -> walking seconds later. The rider must not be told to leave at 25 minutes late.
        var d = TripNudgeDetector()
        #expect(d.observe(input(.planned, at: 1500)) == nil, "the relaunch baseline")
        #expect(d.observe(input(.walking, at: 1510)) == nil, "the leave-by time passed long ago: no 'leave now'")
    }

    @Test func leaveNowSeenLateOrSkippedIsNotSent() {
        var late = TripNudgeDetector()
        _ = late.observe(input(.planned, at: 0))
        #expect(late.observe(input(.walking, at: TripNudgeDetector.leaveNowWindow + 1)) == nil,
                "the app was suspended: a 'leave now' minutes late is not sent")
        var atStop = TripNudgeDetector()
        _ = atStop.observe(input(.planned, at: 0))
        #expect(atStop.observe(input(.atStop, at: 30)) == nil, "already at the stop: nothing to leave for")
        var back = TripNudgeDetector()
        _ = back.observe(input(.planned, at: 100))
        #expect(back.observe(input(.walking, at: 50)) == nil, "a clock that moved back is not a moment")
    }

    @Test func theStateAtStartOrRelaunchNeverAlerts() {
        for phase in [LegPhase.approaching, .interchange, .walking] {
            var d = TripNudgeDetector()
            #expect(d.observe(input(phase, at: 0)) == nil, "\(phase): a resumed trip is not a new moment")
            #expect(d.observe(input(phase, at: 15)) == nil)
        }
    }

    @Test func aNewTripOrAResetStartsAgainFromABaseline() throws {
        var d = TripNudgeDetector()
        _ = d.observe(input(.onBoard, trip: "A", at: 0))
        #expect(d.observe(input(.approaching, trip: "A", at: 10)) != nil)
        #expect(d.observe(input(.approaching, trip: "B", at: 20)) == nil, "trip B's first state is its baseline")
        _ = d.observe(input(.onBoard, leg: "L9", index: 1, trip: "B", at: 30))
        #expect(d.observe(input(.approaching, leg: "L9", index: 1, trip: "B", at: 40)) != nil)
        d.reset()
        #expect(d.observe(input(.approaching, leg: "L9", index: 1, trip: "B", at: 50)) == nil, "after a reset: a baseline again")
    }

    @Test func idsAreStablePerMomentAndDistinct() throws {
        var d = TripNudgeDetector()
        _ = d.observe(input(.onBoard, at: 0))
        let offOpt = d.observe(input(.approaching, at: 10))
        let off = try #require(offOpt)
        let changeOpt = d.observe(input(.interchange, leg: "L2", index: 1, at: 20))
        let change = try #require(changeOpt)
        #expect(off.id != change.id)
        #expect(off.id.contains("trip") && off.id.contains(TripNudgeKind.getOffNext.rawValue))
        var again = TripNudgeDetector()
        _ = again.observe(input(.onBoard, at: 100))
        #expect(again.observe(input(.approaching, at: 110))?.id == off.id, "the same moment has the same id (a re-sent one replaces)")
    }

    @Test func aReplanThatRenewsTheLegIdsDoesNotRepeatTheMoment() throws {
        var d = TripNudgeDetector()
        _ = d.observe(input(.onBoard, at: 0))
        #expect(d.observe(input(.approaching, at: 10)) != nil)
        _ = d.observe(input(.interchange, leg: "L2", index: 1, at: 20))
        // Change 168: the planner's new route for the rest of the trip rebuilds the legs with new ids.
        #expect(d.observe(input(.interchange, leg: "L2-replanned", index: 1, at: 30)) == nil, "the same change, told once")
    }

    @Test func anAlertIssueSpeaksInsteadOfThePhaseLine() throws {
        var d = TripNudgeDetector()
        let skips = TripLine(.skipsYourStop, TripLineArgs(stop: "Stop 5"))
        _ = d.observe(input(.onBoard, at: 0))
        let nOpt = d.observe(input(.approaching, alert: skips, at: 10))
        let n = try #require(nOpt)
        #expect(n.line == skips, "never 'Get off next stop' at a stop the bus no longer calls at")
    }

    @Test func aBrokenClockNeverAlertsAndNeverCrashes() {
        var d = TripNudgeDetector()
        let nan = Date(timeIntervalSinceReferenceDate: .nan)
        let base = input(.onBoard, at: 0)
        #expect(d.observe(TripNudgeInput(tripID: base.tripID, legID: base.legID, legIndex: 0, phase: .onBoard, line: base.line, now: nan)) == nil)
        #expect(d.observe(TripNudgeInput(tripID: base.tripID, legID: base.legID, legIndex: 0, phase: .approaching, line: base.line, now: nan)) == nil)
        #expect(d.observe(TripNudgeInput(tripID: "", legID: "", legIndex: -4, phase: .unknown, line: .fallback, now: Self.t0)) == nil)
    }

    @Test func theScreenInFrontGetsAHapticOnlyTheLockedPhoneANotification() {
        #expect(TripAlertRoute.route(foreground: true, tripScreenShowing: true) == .hapticOnly)
        #expect(TripAlertRoute.route(foreground: true, tripScreenShowing: false) == .notificationAndHaptic)
        #expect(TripAlertRoute.route(foreground: false, tripScreenShowing: true) == .notificationOnly,
                "locked or in the background: a haptic cannot play, the notification's own sound does")
        #expect(TripAlertRoute.route(foreground: false, tripScreenShowing: false) == .notificationOnly)
        #expect(TripAlertRoute.hapticOnly.haptic && !TripAlertRoute.hapticOnly.notifies)
        #expect(TripAlertRoute.notificationAndHaptic.haptic && TripAlertRoute.notificationAndHaptic.notifies)
        #expect(!TripAlertRoute.notificationOnly.haptic && TripAlertRoute.notificationOnly.notifies)
    }
}
