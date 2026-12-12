import Foundation
import Testing
@testable import Domain

// Ledger R12: honest precision and times that don't flip. The live-journey harness (LiveJourneyTests) is the
// end-to-end proof on the 14 Oct recording (its known issues for movesFluidly/486, movesFluidly/jubilee and the
// Jubilee resting on every station are gone); these tests pin the rules.

private let t0 = Date(timeIntervalSince1970: 1_791_590_100)
private func at(_ seconds: Double) -> Date { t0.addingTimeInterval(seconds) }

@Suite("Steady times (R12)")
struct SteadyTimesTests {
    @Test func precisionByMode() {
        for mode in ["tube", "dlr", "overground", "elizabeth-line", "tram", "national-rail"] {
            #expect(ArrivalPrecision.of(mode: mode) == .minutes, Comment(rawValue: mode))
        }
        #expect(ArrivalPrecision.of(mode: "bus") == .seconds)
        #expect(ArrivalPrecision.of(mode: "river-bus") == .minutes, "before it is under way a boat is timetable minutes")
        #expect(ArrivalPrecision.of(mode: "river-bus", underWay: true) == .seconds)
        #expect(ArrivalPrecision.of(mode: "something-new") == .minutes, "an unknown mode is not given precision it hasn't earned")
    }

    @Test func countdownWordsFollowThePrecision() {
        #expect(ArrivalPrecision.minutes.countdown(seconds: 45) == .due)
        #expect(ArrivalPrecision.minutes.countdown(seconds: 119) == .minutes(1))
        #expect(ArrivalPrecision.minutes.countdown(seconds: 300) == .minutes(5))
        #expect(ArrivalPrecision.minutes.countdown(seconds: -5) == .due)
        #expect(ArrivalPrecision.seconds.countdown(seconds: 45) == .seconds(45), "a bus under a minute is live to the second")
        #expect(ArrivalPrecision.seconds.countdown(seconds: 8) == .due)
        #expect(ArrivalPrecision.seconds.countdown(seconds: 200) == .minutes(3))
    }

    @Test func aTimeThatFlipsAMinuteEveryPollNeverMoves() {
        var times = SteadyTimes(precision: .minutes, policy: .rider)
        let shown = [0.0, 60, 0, 60, 0, 60, 0, 60].map { times.update(["a": at(600 + $0)])["a"]! }
        #expect(Set(shown).count == 1, "the Jubilee at West Ham flipped 07:41:19 / 07:42:43 across 26 polls: shown once")
    }

    // Review of PR-A1, fix 2: an EARLIER reading past the dead band shows at once ("Hurry"); only a LATER one waits.
    @Test func anEarlierMoveShowsAtOnceALaterOneWaits() {
        var rail = SteadyTimes(precision: .minutes, policy: .rider)
        rail.update(["a": at(600)])
        #expect(rail.update(["a": at(540)])["a"] == at(540), "a minute earlier: shown at once")
        #expect(rail.update(["a": at(600)])["a"] == at(540), "and a minute later again waits for a second poll")
        var bus = SteadyTimes(precision: .seconds, policy: .rider)
        bus.update(["a": at(600)])
        #expect(bus.update(["a": at(570)])["a"] == at(570), "30 s earlier on a bus: at once")
    }

    // Lead decision: the two policies on the same sequences.
    @Test func theTwoPoliciesOnTheSameFlipAndTheSameEarlierMove() {
        let flip: [Double] = [60, 0, 60, 0, 60, 0]
        var rider = SteadyTimes(precision: .minutes, policy: .rider)
        let riderShown = flip.map { rider.update(["a": at(600 + $0)])["a"]! }
        #expect(riderShown.dropFirst().allSatisfy { $0 == at(600) }, "rider: settles on the earlier time \(riderShown)")
        var motion = SteadyTimes(precision: .minutes, policy: .motion)
        let motionShown = flip.map { motion.update(["a": at(600 + $0)])["a"]! }
        #expect(motionShown.allSatisfy { $0 == at(660) }, "motion: a flip never moves it, whichever way it starts \(motionShown)")

        var earlierRider = SteadyTimes(precision: .minutes, policy: .rider)
        earlierRider.update(["a": at(600)])
        #expect(earlierRider.update(["a": at(540)])["a"] == at(540), "rider: 60 s earlier at once")
        var earlierMotion = SteadyTimes(precision: .minutes, policy: .motion)
        earlierMotion.update(["a": at(600)])
        #expect(earlierMotion.update(["a": at(540)])["a"] == at(600), "motion: 60 s earlier waits for the next poll")
        #expect(earlierMotion.update(["a": at(541)])["a"] == at(541), "and shows when it agrees")
    }

    @Test func aFlipSettlesOnTheEarlierTimeWhicheverItStartedOn() {
        var times = SteadyTimes(precision: .minutes, policy: .rider)
        let shown = [60.0, 0, 60, 0, 60, 0].map { times.update(["a": at(600 + $0)])["a"]! }
        #expect(shown.dropFirst().allSatisfy { $0 == at(600) }, "after the first earlier reading it stays on the safe side: \(shown)")
    }

    @Test func aRealMoveOfAMinuteShowsOnTheSecondPoll() {
        var times = SteadyTimes(precision: .minutes, policy: .rider)
        #expect(times.update(["a": at(600)])["a"] == at(600))
        #expect(times.update(["a": at(660)])["a"] == at(600), "one poll could be a flip")
        #expect(times.update(["a": at(662)])["a"] == at(662), "the next poll agrees: it is real")
    }

    @Test func aBigMoveShowsAtOnceInBothDirections() {
        var times = SteadyTimes(precision: .minutes, policy: .rider)
        times.update(["a": at(600)])
        #expect(times.update(["a": at(720)])["a"] == at(720), "two minutes later")
        #expect(times.update(["a": at(500)])["a"] == at(500), "and earlier: shown, not hidden")
    }

    @Test func aFewSecondsOfRevisionAreIgnoredAndSlowDriftStillArrives() {
        var times = SteadyTimes(precision: .minutes, policy: .rider)
        times.update(["a": at(600)])
        #expect(times.update(["a": at(613)])["a"] == at(600))
        #expect(times.update(["a": at(623)])["a"] == at(600))
        // Drifting later by 20 s a poll is a real slide: it is shown once it passes the dead band and holds.
        var shown = Date.distantPast
        for k in 1...6 { shown = times.update(["a": at(600 + 20 * Double(k))])["a"]! }
        #expect(shown > at(660), "drift is followed, not hidden for ever")
    }

    @Test func busesAreHeldToTheSecond() {
        var times = SteadyTimes(precision: .seconds, policy: .rider)
        times.update(["a": at(600)])
        #expect(times.update(["a": at(607)])["a"] == at(600), "inside 10 s")
        #expect(times.update(["a": at(623)])["a"] == at(600), "23 s: wait for a second poll")
        #expect(times.update(["a": at(624)])["a"] == at(624), "confirmed")
        #expect(times.update(["a": at(700)])["a"] == at(700), "a minute or more: at once")
    }

    @Test func aStopNoLongerListedIsForgotten() {
        var times = SteadyTimes(precision: .minutes, policy: .rider)
        times.update(["a": at(600), "b": at(700)])
        times.update(["b": at(700)])
        #expect(times.shown["a"] == nil)
        #expect(times.update(["a": at(900), "b": at(700)])["a"] == at(900), "listed again: taken as new")
    }

    @Test func nonFiniteReadingsAreDropped() {
        var times = SteadyTimes(precision: .minutes, policy: .rider)
        let bad = Date(timeIntervalSinceReferenceDate: .nan)
        #expect(times.update(["a": bad])["a"] == nil)
        times.update(["a": at(600)])
        #expect(times.update(["a": bad])["a"] == nil)
    }

    // Review of PR-A1, fix 1: a key that appears twice in one poll is neither held nor remembered.
    @Test func aKeyListedTwiceInOnePollIsLeftAlone() {
        let iso = ISO8601DateFormatter()
        func call(_ stop: String, _ s: Double) -> VehicleCall { VehicleCall(stopId: stop, stopName: stop, expectedAt: iso.string(from: at(s))) }
        var smoother = PredictionSmoother(mode: "elizabeth-line", policy: .motion)
        _ = smoother.ingest([call("abw", 600), call("abw", 900), call("wol", 700)])
        let next = smoother.ingest([call("abw", 640), call("abw", 960), call("wol", 705)])
        #expect(next[0] == call("abw", 640) && next[1] == call("abw", 960), "both occurrences as they came")
        #expect(next[2] == call("wol", 700), "a unique key is still held")
    }

    @Test func theSmootherForgetsOneVehicleWhenAnotherIsTracked() {
        let iso = ISO8601DateFormatter()
        func call(_ s: Double) -> VehicleCall { VehicleCall(stopId: "S1", stopName: "S1", expectedAt: iso.string(from: at(s))) }
        var smoother = PredictionSmoother(mode: "tube", policy: .motion)
        _ = smoother.ingest([call(600)], vehicle: "361")
        #expect(smoother.ingest([call(660)], vehicle: "361") == [call(600)], "same vehicle: a later move waits")
        #expect(smoother.ingest([call(660)], vehicle: "274") == [call(660)], "another vehicle: nothing carried over")
    }

    @Test func theSmootherRewritesOnlyWhatItHolds() {
        let iso = ISO8601DateFormatter()
        func call(_ stop: String, _ s: Double) -> VehicleCall { VehicleCall(stopId: stop, stopName: stop, expectedAt: iso.string(from: at(s))) }
        var smoother = PredictionSmoother(mode: "tube", policy: .motion)
        #expect(smoother.ingest([call("a", 600), call("b", 900)]) == [call("a", 600), call("b", 900)])
        let next = smoother.ingest([call("a", 660), call("b", 905), call("c", 1200)])
        #expect(next[0] == call("a", 600), "a held at the time it had")
        #expect(next[1] == call("b", 900), "b moved 5 s: ignored")
        #expect(next[2] == call("c", 1200), "c is new")
        #expect(smoother.ingest([VehicleCall(stopId: "x", stopName: "x", expectedAt: "not a time")]).count == 1)
    }
}

// The same flicker the recording had, small enough to read: the app draws the vehicle past a stop whose time is
// stale, then the poll revises that time later by less than the stale grace and the evidence pulls back behind the
// drawn vehicle, which stops dead from its speed. Run twice, with and without the smoother.
@Suite("Steady times: the drawn vehicle (R12)")
struct SteadyEvidenceTests {
    private static let seq: LineSequence = {
        let stations = (0..<5).map { i in LineStation(id: "S\(i)", name: "Stop \(i)", lat: 51.5, lon: -0.05 + 1500.0 * Double(i) / 69_300) }
        return LineSequence(lineId: "x", lineName: "x", direction: "", stations: stations, stationIndex: 0)
    }()

    /// Stop k is due at 60 k seconds. Polls every 20 s. S2's time stays at 120 through the poll at 140; between
    /// polls it passes 25 s overdue (stale: the vehicle is drawn on toward S3); the poll at 160 revises it 20 s
    /// later, which puts it back under the 25 s limit (held at the stop) - the 13 s and 23 s revisions of 14 Oct.
    private static func poll(at t: Double) -> [VehicleCall] {
        let iso = ISO8601DateFormatter()
        return (1...4).compactMap { k -> VehicleCall? in
            var due = 60.0 * Double(k)
            if k == 2, t >= 160 { due = 140 }
            guard due > t - (k == 2 ? 200 : 10) else { return nil }   // TfL keeps listing S2, stale, and drops the others at once
            return VehicleCall(stopId: "S\(k)", stopName: "Stop \(k)", expectedAt: iso.string(from: at(due)))
        }
    }

    /// The biggest drop of speed from one frame to the next, in m/s.
    private static func jerk(smoothed: Bool) throws -> Double {
        var smoother = PredictionSmoother(mode: "tube", policy: .motion)
        let geo = RouteGeometry.build(sequence: seq)
        var driver = MotionDriver(maxSpeed: 40)
        var calls: [VehicleCall] = []
        var last: [String: Date] = [:]
        let dep = Departure(line: "x", mode: "tube", platform: "", direction: "", destination: "Stop 4", expectedAt: ISO8601DateFormatter().string(from: at(0)),
                            scheduledAt: ISO8601DateFormatter().string(from: at(0)), secondsToArrive: 0, operatorName: nil, status: nil)
        var positions: [Double] = []
        var frame = 0
        while Double(frame) / 60 < 300 {
            let t = Double(frame) / 60
            if frame % (20 * 60) == 0 {
                let fetched = poll(at: t)
                calls = smoothed ? smoother.ingest(fetched) : fetched
                for c in calls { if let d = DepartureFormatting.date(fromISO8601: c.expectedAt) { last[c.stopId] = d } }
            }
            if frame % 60 == 0 {
                let track = RouteTrack(sequence: seq, calls: calls, lastPredicted: last, departure: dep, monitoredId: "S0", monitoredName: "Stop 0",
                                       isBus: false, now: at(t), geometry: geo)
                driver.update(track.target, at: at(t))
            }
            if let s = driver.frame(at: at(t)) { positions.append(s) }
            frame += 1
        }
        // The vehicle may brake at 2.5 m/s^2 (0.04 m/s in a frame); a bigger drop in one frame is it hitting a wall.
        let perFrame = zip(positions.dropFirst(), positions).map { ($0 - $1) * 60 }
        return zip(perFrame.dropFirst(), perFrame).map { $1 - $0 }.max() ?? 0
    }

    @Test func aLaterRevisionOfAStaleStopDoesNotStopTheVehicleDead() throws {
        let raw = try Self.jerk(smoothed: false)
        let steady = try Self.jerk(smoothed: true)
        #expect(raw > 1, "the scenario is sensitive: unsmoothed the vehicle loses \(raw) m/s in one frame")
        #expect(steady < 0.1, "smoothed it only ever brakes: \(steady) m/s in a frame")
    }
}
