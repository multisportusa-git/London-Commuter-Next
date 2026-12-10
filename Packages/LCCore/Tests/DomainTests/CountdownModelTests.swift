import Foundation
import Testing
import SourceTreeSupport  // R-INT: v4 read ../LondonCommuter/X by path; LC Next finds X by name
@testable import Domain

// Change 161 (ledger R113, JB's field test of 15 Oct, build 30): on the Countdown screen the ring was a uniform grey
// at 8:21 and at 3:12 (the "full point" was captured when the view appeared, so every re-appearance reset it to
// "now"), "Leave now" showed for a 2 minute walk with under a minute left, and the Directions link was pale grey.
// The ring, the leave state and the direction are now one pure model; these tests failed on the old view logic
// (which had none of this to call).

private let base = Date(timeIntervalSince1970: 1_791_590_100)

private func model(remaining: Double, walk: Int? = nil) -> CountdownModel {
    CountdownModel(expected: base.addingTimeInterval(remaining), now: base, walkSeconds: walk)
}

@Suite("Countdown ring progress (R113)")
struct CountdownProgressTests {
    @Test func theWindowIsTenMinutes() {
        #expect(CountdownModel.ringWindow == 600)
    }

    @Test func progressIsTheRemainingFractionOfTheWindow() {
        // JB's three field readings: 8:21, 3:12, and 0:30.
        #expect(abs(model(remaining: 8 * 60 + 21).progress - 501.0 / 600) < 1e-9)
        #expect(abs(model(remaining: 3 * 60 + 12).progress - 192.0 / 600) < 1e-9)
        #expect(abs(model(remaining: 30).progress - 30.0 / 600) < 1e-9)
    }

    @Test func theArcIsNeverStuckAndStepsVisiblyEveryFewSeconds() {
        // 8:21 and 3:12 must differ visibly (they were both "full").
        #expect(model(remaining: 501).progress - model(remaining: 192).progress > 0.3)
        // Five seconds apart is a visible step on a 260 pt ring (more than 1 pt of arc).
        #expect(model(remaining: 300).progress - model(remaining: 295).progress > 0.005)
    }

    @Test func aFarAwayDepartureIsAFullRingNotAnOverflow() {
        #expect(model(remaining: 3600).progress == 1)
        #expect(model(remaining: 600).progress == 1)
    }

    @Test func passedOrUnreadableTimesAreEmptyNeverNegativeOrNaN() {
        #expect(model(remaining: -5).progress == 0)
        #expect(model(remaining: -5).remainingSeconds == 0)
        let nan = CountdownModel(expected: Date(timeIntervalSinceReferenceDate: .nan), now: base, walkSeconds: 60)
        #expect(nan.progress == 0)
        #expect(!nan.isDue, "an unreadable time is not DUE")
        #expect(nan.label == "--:--")
        #expect(nan.leave == nil, "no verdict from a time that cannot be read")
        let none = CountdownModel(expected: nil, now: base, walkSeconds: 60)
        #expect(none.progress == 0)
        #expect(none.leave == nil)
    }

    @Test func dueIsUnderAMinuteAndTheLabelIsMinutesAndSeconds() {
        #expect(model(remaining: 59).isDue)
        #expect(!model(remaining: 60).isDue)
        #expect(model(remaining: 501).label == "8:21")
        #expect(model(remaining: 192).label == "3:12")
        #expect(model(remaining: 5).label == "0:05")
    }
}

@Suite("Countdown after the departure time (R113 robustness)")
struct CountdownDepartedTests {
    @Test func aTimeMoreThanAMinutePastIsDepartedNotDueForever() {
        let m = model(remaining: -61, walk: 120)
        #expect(m.isDeparted)
        #expect(!m.isDue, "a passed time is never shown as live DUE")
        #expect(m.progress == 0, "the ring is empty")
        #expect(m.leave == nil, "no walk verdict for a vehicle that has left")
        #expect(m.leaveLabel == nil)
        #expect(m.statusLabel == "Departed \u{B7} check the board")
        #expect(model(remaining: -3600).isDeparted)
    }

    @Test func theLastMinuteAroundTheTimeIsStillDue() {
        #expect(!model(remaining: -60).isDeparted, "up to a minute late is the board's own tolerance")
        #expect(model(remaining: -60).isDue)
        #expect(model(remaining: 0).isDue)
        #expect(!model(remaining: 0).isDeparted)
        #expect(model(remaining: -30).statusLabel == "DUE")
    }

    @Test func unreadableTimesAreNeitherDepartedNorDue() {
        let nan = CountdownModel(expected: Date(timeIntervalSinceReferenceDate: .nan), now: base, walkSeconds: 60)
        #expect(!nan.isDeparted)
        #expect(nan.statusLabel == "--:--")
        #expect(!CountdownModel(expected: nil, now: base, walkSeconds: nil).isDeparted)
    }

    @Test func aLiveCountdownKeepsItsClockAsTheStatus() {
        #expect(model(remaining: 501).statusLabel == "8:21")
    }
}

@Suite("Countdown leave state (R113)")
struct CountdownLeaveStateTests {
    @Test func walkLongerThanTheTimeLeftIsTooTightNotLeaveNow() {
        // JB's 09:47 reading: the bus is due 09:48, the walk is 2 minutes.
        let m = model(remaining: 40, walk: 120)
        #expect(m.leave == .tooTight(walkMinutes: 2))
        #expect(m.leaveLabel == "Too tight \u{B7} 2 min walk")
        #expect(m.leaveLabel?.contains("Leave now") == false)
    }

    @Test func tooTightIsExactlyWalkLongerThanRemaining() {
        #expect(model(remaining: 119, walk: 120).leave == .tooTight(walkMinutes: 2))
        #expect(model(remaining: 120, walk: 120).leave == .leaveNow(walkMinutes: 2))
    }

    @Test func leaveNowWhenTheBufferedLeaveByHasPassedButTheWalkStillMakesIt() {
        // Leave by = expected - walk - 60 s (the old rule's buffer). 2:50 left, 2 min walk: leave by was 10 s ago,
        // but the 120 s walk still fits in the 170 s left, so go now.
        let m = model(remaining: 170, walk: 120)
        #expect(m.leave == .leaveNow(walkMinutes: 2))
        #expect(m.leaveLabel == "Leave now \u{B7} 2 min walk")
        // 3:12 left, same walk: the buffered leave-by is 12 s in the future, so it is still on time.
        guard case .onTime(let minutes, let leaveBy) = model(remaining: 192, walk: 120).leave else {
            Issue.record("192 s left with a 120 s walk should be on time")
            return
        }
        #expect(minutes == 2)
        #expect(leaveBy == base.addingTimeInterval(12))
    }

    @Test func onTimeShowsTheWalkAndTheLeaveByTime() {
        // 8:21 left, 7 min walk (JB's 09:39 reading): leave by 09:40 = expected 09:48 - 7 min - 1 min.
        let m = model(remaining: 501, walk: 420)
        guard case .onTime(let minutes, let leaveBy) = m.leave else {
            Issue.record("expected on time, got \(String(describing: m.leave))")
            return
        }
        #expect(minutes == 7)
        #expect(leaveBy == base.addingTimeInterval(501 - 420 - 60))
        #expect(m.leaveLabel?.hasPrefix("7 min walk \u{B7} leave by ") == true)
    }

    @Test func walkMinutesRoundUpAndAreAtLeastOne() {
        #expect(model(remaining: 900, walk: 61).leave == .onTime(walkMinutes: 2, leaveBy: base.addingTimeInterval(900 - 61 - 60)))
        #expect(model(remaining: 900, walk: 10).leave == .onTime(walkMinutes: 1, leaveBy: base.addingTimeInterval(900 - 10 - 60)))
    }

    @Test func noWalkNoVerdict() {
        #expect(model(remaining: 100, walk: nil).leave == nil)
        #expect(model(remaining: 100, walk: nil).leaveLabel == nil)
        #expect(model(remaining: 100, walk: -5).leave == nil, "a negative walk is not a walk")
        #expect(model(remaining: 100, walk: Int.max).leave != nil, "a huge walk is too tight, not a trap")
    }
}

@Suite("Countdown direction (R113)")
struct CountdownDirectionTests {
    private let charltonParkRoad = Coordinate(latitude: 51.4846, longitude: 0.0403)
    private let northGreenwich = Coordinate(latitude: 51.5003, longitude: 0.0035)

    @Test func aBusWithNoSignGetsTheWorkedOutHeadingTowardsItsDestination() {
        let label = CountdownModel.directionLabel(sign: "", from: charltonParkRoad, to: northGreenwich)
        #expect(label != nil, "the destination must carry its direction")
        #expect(label?.sign == nil)
        #expect(label?.heading == .nw)
        #expect(label?.showsComputedHeading == true)
    }

    @Test func theOfficialSignAloneWinsOverTheWorkedOutHeading() {
        let label = CountdownModel.directionLabel(sign: "Eastbound", from: charltonParkRoad, to: northGreenwich)
        #expect(label?.sign == "Eastbound")
        #expect(label?.showsComputedHeading == false, "sign or heading, never both")
    }

    @Test func nothingTrueToSayIsNothing() {
        #expect(CountdownModel.directionLabel(sign: nil, from: charltonParkRoad, to: nil) == nil)
        #expect(CountdownModel.directionLabel(sign: nil, from: nil, to: northGreenwich) == nil)
        #expect(CountdownModel.directionLabel(sign: nil, from: charltonParkRoad, to: charltonParkRoad) == nil)
        #expect(CountdownModel.directionLabel(sign: nil, from: Coordinate(latitude: .nan, longitude: 0), to: northGreenwich) == nil)
        #expect(CountdownModel.directionLabel(sign: nil, from: Coordinate(latitude: 0, longitude: 0), to: northGreenwich) == nil)
        // TfL's trip words are not signs.
        #expect(CountdownModel.directionLabel(sign: "outbound", from: nil, to: nil) == nil)
    }
}

@Suite("Countdown colour contrast (R113)")
struct CountdownContrastTests {
    @Test func monochromeAccentOnWhiteIsTooPaleForTextAndFallsBack() {
        // The palette JB had on: #C9C9C1 on white is about 1.6:1, "Directions" read as disabled.
        let ratio = ColorContrast.ratio("#C9C9C1", "#FFFFFF")
        #expect(ratio > 1.4 && ratio < 1.9, "ratio \(ratio)")
        #expect(ColorContrast.readable("#C9C9C1", on: "#FFFFFF", fallback: "#14171C", minimum: 4.5) == "#14171C")
    }

    @Test func aStrongAccentIsKept() {
        #expect(ColorContrast.readable("#FFFFFF", on: "#000000", fallback: "#FFFFFF", minimum: 4.5) == "#FFFFFF")
        #expect(ColorContrast.readable("#1C8F52", on: "#FFFFFF", fallback: "#14171C", minimum: 3) == "#1C8F52")
    }

    @Test func theFallbackItselfMeetsTheTextStandardInEveryTheme() {
        #expect(ColorContrast.ratio("#14171C", "#FFFFFF") >= 4.5)   // day ink on surface
        #expect(ColorContrast.ratio("#F5F1E8", "#242426") >= 4.5)   // night ink on surface
        #expect(ColorContrast.ratio("#FFFFFF", "#000000") >= 4.5)   // high contrast
    }

    @Test func aColourThatCannotBeReadIsNeverTrusted() {
        #expect(ColorContrast.ratio("nonsense", "#FFFFFF") == 1)
        #expect(ColorContrast.readable("nonsense", on: "#FFFFFF", fallback: "#14171C", minimum: 4.5) == "#14171C")
    }
}

// R274 (Change 201, O's audit 16 Oct): the Countdown screen took only the expected time. A cancelled train got a full
// ring and "N min walk · leave by HH:MM"; a delayed train with no estimate counted down to the timetable time and then
// said "Departed". The model now takes the departure's timing (DepartureTiming), as every board does.
@Suite("Countdown: cancelled and delayed (R274)")
struct CountdownCancelledDelayedTests {
    @Test func aCancelledDepartureHasNoRingNoVerdictAndSaysCancelled() {
        let m = CountdownModel(timing: .cancelled, now: base, walkSeconds: 300)
        #expect(m.leave == nil, "no leave-by for a train that is not running")
        #expect(m.leaveLabel == nil)
        #expect(m.statusLabel == "Cancelled")
        #expect(m.progress == 0)
        #expect(!m.isDue && !m.isDeparted)
    }

    @Test func aDelayedDepartureWithNoEstimateNeverCountsDownOrDeparts() {
        let last = base.addingTimeInterval(-600)
        let m = CountdownModel(timing: .delayed(lastExpected: last), now: base.addingTimeInterval(3600), walkSeconds: 300)
        #expect(!m.isDeparted, "delayed is not departed, however long ago the timetable time was")
        #expect(m.leave == nil)
        #expect(m.statusLabel == "Delayed \u{B7} last expected \(DepartureFormatting.clockTime(from: last))")
        #expect(CountdownModel(timing: .delayed(lastExpected: nil), now: base, walkSeconds: nil).statusLabel == "Delayed")
    }

    @Test func aLiveTimeCountsDownAsBeforeAndALeftOneIsDeparted() {
        let when = base.addingTimeInterval(8 * 60 + 21)
        #expect(CountdownModel(timing: .due(when), now: base, walkSeconds: 120) == CountdownModel(expected: when, now: base, walkSeconds: 120))
        #expect(CountdownModel(timing: .left(base.addingTimeInterval(-300)), now: base, walkSeconds: 120).isDeparted)
        #expect(CountdownModel(timing: .unknown, now: base, walkSeconds: 120).statusLabel == "--:--")
    }

    @Test func theCountdownScreenFeedsTheDeparturesTiming() throws {
        let url = try SourceTree.url("CountdownView.swift")
        let source = try String(contentsOf: url, encoding: .utf8)
        #expect(!source.contains("CountdownModel(expected:"), "CountdownView builds the model from the expected time alone")
        #expect(source.contains("CountdownModel(timing:"))
    }
}
