import CoreLocation
import Foundation
import Testing
@testable import Domain
@testable import TestSupport

// Change 57: the Commute trip screen's train on Change 50's motion engine.
//
// JB's ride (Sun 11 Oct 2026, Southeastern, Charlton to London St Pancras):
// the train snapped onto stops and moved jerkily, stalling then jumping.
// The ride's own console log was not on this Mac, so the fixture is a
// SYNTHETIC replay modelled on that run (see its `_note`): real station
// coordinates, Darwin-style polls every 20 s whose actual times land 20-80 s
// late, a 90-second hold at Greenwich that Darwin's forecast lags.
//
// Each poll is turned into the screen's calls exactly as JourneyView does,
// the screen ticks every second (evidence) and the map draws at 60 fps
// (MotionDriver), and the drawn train is measured. The old engine (clock
// interpolation, redrawn every 5 s) is measured on the same data alongside.

@Suite("Ride replay: Charlton to St Pancras by rail (Change 57)")
struct JourneyReplayTests {
    struct Fixture: Decodable {
        struct Station: Decodable { let name: String; let crs: String; let lat: Double; let lon: Double }
        struct Truth: Decodable { let arrive: String?; let depart: String? }
        struct Poll: Decodable { let t: String; let calls: [RailCall] }
        let stations: [Station]
        let truth: [Truth]
        let polls: [Poll]
    }

    static let fixture: Fixture = {
        let url = coreFixtureURL("ride-rail-charlton-stpancras-synthetic", "json")
        return try! JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
    }()

    static func date(_ s: String) -> Date { DepartureFormatting.date(fromISO8601: s)! }

    static let geometry: RouteGeometry = {
        let stops = fixture.stations.map { Coordinate(latitude: $0.lat, longitude: $0.lon) }
        // What the Journey Planner gives a National Rail leg: the calls
        // joined by straight lines.
        return RouteGeometry.build(line: stops, stops: stops)
    }()

    /// One poll as JourneyView's calls (live times, actuals, departures).
    static func leg(_ calls: [RailCall]) -> TrainProgress.Leg {
        let chainage = TrainProgress.callChainage(geometry)
        var out: [TrainProgress.Call] = []
        for (i, call) in calls.enumerated() {
            var time = (i == 0 ? call.bestDeparture : call.bestArrival)!
            if let previous = out.last, time < previous.time { time = previous.time }
            let departure = call.bestDeparture.map { max($0, time) }
            out.append(TrainProgress.Call(name: call.name, time: time, exact: true, actual: call.actualTime,
                                          departure: departure, left: call.actualDeparture != nil,
                                          coordinate: geometry.snapped[i], chainage: chainage[i]))
        }
        return TrainProgress.Leg(legIndex: 0, calls: out, isLive: true)
    }

    struct Frame { let t: Date; let drawn: Double; let upper: Double; let phase: VehiclePhase? }

    struct Result {
        var frames: [Frame] = []
        /// The old engine's position, sampled when it redrew (every 5 s).
        var old: [(t: Date, s: Double)] = []
        var stops: [Double] = []
    }

    static let result: Result = {
        let f = fixture
        let stops = TrainProgress.callChainage(geometry)
        var out = Result(stops: stops)
        var driver = MotionDriver(maxSpeed: TrainProgress.maxSpeed)
        let t0 = date(f.polls.first!.t), t1 = date(f.polls.last!.t)
        var pollIndex = 0
        var current: TrainProgress.Leg?
        var progress: TrainProgress?
        let fps = 60.0
        var frame = 0
        var nextTick = t0
        var nextOld = t0
        while true {
            let t = t0.addingTimeInterval(Double(frame) / fps)
            if t > t1 { break }
            while pollIndex < f.polls.count, date(f.polls[pollIndex].t) <= t {
                current = leg(f.polls[pollIndex].calls)
                pollIndex += 1
            }
            if let leg = current, t >= nextTick {
                nextTick = nextTick.addingTimeInterval(1)
                let evidence = TrainProgress(legs: [leg], now: t, liveLocation: nil)
                driver.update(evidence.target, at: t)
                progress = evidence
            }
            if let leg = current, t >= nextOld {
                nextOld = nextOld.addingTimeInterval(5)
                if let s = oldEngine(leg, now: t) { out.old.append((t, s)) }
            }
            if let s = driver.frame(at: t), let p = progress {
                let shown = TrainProgress(legs: p.legs, now: t, liveLocation: nil, drawn: s)
                out.frames.append(Frame(t: t, drawn: s, upper: p.target?.upper ?? .infinity, phase: shown.phase))
            }
            frame += 1
        }
        return out
    }()

    /// The engine before Change 57, for comparison: time interpolation
    /// between the calls either side, at the call within a 25 s dwell.
    static func oldEngine(_ leg: TrainProgress.Leg, now: Date) -> Double? {
        let calls = leg.calls
        guard let first = calls.first, now >= first.time.addingTimeInterval(-90) else { return nil }
        let reached = calls.lastIndex { $0.time <= now } ?? 0
        if now < first.time || now.timeIntervalSince(calls[reached].time) <= 25 || reached == calls.count - 1 {
            return calls[reached].chainage
        }
        let a = calls[reached], b = calls[reached + 1]
        let span = b.time.timeIntervalSince(a.time)
        let f = span > 0 ? min(1, max(0, now.timeIntervalSince(a.time) / span)) : 1
        return a.chainage + (b.chainage - a.chainage) * f
    }

    @Test func lineIsCurvedRailNotChords() {
        let g = Self.geometry
        #expect(g.source == .railCurves)
        // Many more points than the 10 stations: the corners are curves.
        #expect(g.path.coordinates.count > 40)
        // Every station is on the line, close to its real place.
        for (i, s) in Self.fixture.stations.enumerated() {
            let snapped = g.snapped[i]!
            let d = RoutePath.metres(snapped, Coordinate(latitude: s.lat, longitude: s.lon))
            #expect(d < 60, "\(s.name) drawn \(Int(d)) m from the station")
        }
    }

    @Test func neverBackwardsNeverTeleports() {
        let frames = Self.result.frames
        #expect(frames.count > 1000)
        var biggestFrame = 0.0
        for (a, b) in zip(frames, frames.dropFirst()) {
            #expect(b.drawn >= a.drawn - 1e-6)
            biggestFrame = max(biggestFrame, b.drawn - a.drawn)
        }
        // 40 m/s with the 1.4x catch-up is under 1 m a frame at 60 fps.
        #expect(biggestFrame < 1.0, "biggest single frame \(biggestFrame) m")
    }

    @Test func smootherThanTheOldEngine() {
        let r = Self.result
        let newMoves = zip(r.frames, r.frames.dropFirst(300)).map { $1.drawn - $0.drawn }
        let oldMoves = zip(r.old, r.old.dropFirst()).map { $1.s - $0.s }
        let newBiggest = newMoves.max() ?? 0, oldBiggest = oldMoves.max() ?? 0
        let oldBackwards = oldMoves.filter { $0 < -1 }.count
        print("[Change 57 replay] new: biggest 5 s move \(Int(newBiggest)) m; old: biggest 5 s jump \(Int(oldBiggest)) m, \(oldBackwards) jumps backwards")
        // The old engine redrew every 5 s, so every move was a leap; the new
        // one moves every frame and never more than a train's pace allows.
        #expect(newBiggest < 5 * TrainProgress.maxSpeed * VehicleMotion.catchUpFactor)
        #expect(newBiggest < oldBiggest)
    }

    @Test func comesToRestOnEveryStationDot() {
        let r = Self.result
        // For every call, the train stands within a metre of its chainage
        // (where its dot is drawn) for at least 5 seconds.
        for (i, s) in r.stops.enumerated() {
            var longest = 0.0, run = 0.0
            for (a, b) in zip(r.frames, r.frames.dropFirst()) {
                if abs(b.drawn - s) < 1 && abs(a.drawn - s) < 1 { run += b.t.timeIntervalSince(a.t) } else { run = 0 }
                longest = max(longest, run)
            }
            #expect(longest >= 5, "\(Self.fixture.stations[i].name): at rest on its dot for \(longest) s")
        }
    }

    @Test func neverFarPastACallItHasNotReached() {
        // When Darwin pushes a call's time later after the train has been let
        // past it (its record was stale), the train can't reverse: it waits
        // where it is. That overshoot stays small and rare.
        let r = Self.result
        let over = r.frames.map { $0.drawn - $0.upper }.filter { $0 > 0.01 }
        let worst = over.max() ?? 0
        let share = Double(over.count) / Double(r.frames.count)
        print("[Change 57 replay] past the bound: \(String(format: "%.1f", share * 100))% of frames, worst \(Int(worst)) m")
        #expect(worst < 30)
        #expect(share < 0.05)
    }

    @Test func neverFreezesBetweenStations() {
        // 10-second windows in which the drawn train did not move although the
        // modelled train was between stations the whole time. Off a station
        // dot that is the mid-line freeze JB saw; on one, the train is
        // waiting at a platform because Darwin's forecast had it there early.
        let r = Self.result
        let truth = Self.fixture.truth.map { ($0.arrive.map(Self.date), $0.depart.map(Self.date)) }
        func moving(_ t: Date) -> Bool {
            for i in 0..<(truth.count - 1) {
                if let d = truth[i].1, let a = truth[i + 1].0, t > d, t < a { return true }
            }
            return false
        }
        var midLine = 0, onPlatform = 0
        var i = 0
        while i + 600 < r.frames.count {
            let a = r.frames[i], b = r.frames[i + 600]
            let allMoving = stride(from: i, to: i + 600, by: 60).allSatisfy { moving(r.frames[$0].t) }
            if allMoving, b.drawn - a.drawn < 1 {
                if r.stops.contains(where: { abs($0 - a.drawn) <= TrainProgress.atStopMetres }) { onPlatform += 1 } else { midLine += 1 }
            }
            i += 600
        }
        print("[Change 57 replay] 10 s windows standing still while the modelled train moved: \(midLine) between stations, \(onPlatform) at a platform")
        #expect(midLine <= 2)
    }

    @Test func endsArrivedAtTheLastStop() {
        // The last frame the train is shown (it goes after the arrival linger).
        let last = Self.result.frames.last { $0.phase != nil }!
        #expect(abs(last.drawn - Self.result.stops.last!) < 1)
        #expect(last.phase == .arrived)
        // Somewhere on the way into St Pancras it was on its final approach.
        #expect(Self.result.frames.contains { $0.phase == .finalApproach })
        // Never "departing" (blue) anywhere but at the first stop.
        let departingAway = Self.result.frames.filter { $0.phase == .departing && $0.drawn > Self.result.stops[0] + 3 }
        #expect(departingAway.isEmpty)
    }

    @Test func carriesOnWhenDarwinRecordsNothing() {
        // Live times but no actual ever recorded (Darwin not reporting this
        // train): the clock carries it on instead of parking it at the
        // second station.
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let calls = (0..<5).map { i in
            TrainProgress.Call(name: "S\(i)", time: t0.addingTimeInterval(Double(i) * 120), exact: true, chainage: Double(i) * 1000)
        }
        let leg = TrainProgress.Leg(legIndex: 0, calls: calls, isLive: true)
        let mid = TrainProgress(legs: [leg], now: t0.addingTimeInterval(300), liveLocation: nil).target!
        #expect(mid.chainage > 2000 && mid.chainage < 3000)
        #expect(mid.upper == 3000)
        let end = TrainProgress(legs: [leg], now: t0.addingTimeInterval(500), liveLocation: nil).target!
        #expect(end.chainage == 4000)
    }

    @Test func coincidentStopsStayApart() {
        // Two stations projecting onto one place on the line (review,
        // Change 57): they are kept apart, so the earlier is never skipped
        // and the last is never "arrived" a stop early.
        let a = Coordinate(latitude: 51.50, longitude: -0.10)
        let b = Coordinate(latitude: 51.51, longitude: -0.10)
        let geo = RouteGeometry.build(line: [a, b], stops: [a, b, b])
        let c = TrainProgress.callChainage(geo)
        #expect(c[2] - c[1] >= TrainProgress.minCallGap)
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let calls = c.enumerated().map { i, ch in
            TrainProgress.Call(name: "S\(i)", time: t0.addingTimeInterval(Double(i) * 120), exact: true, chainage: ch)
        }
        let leg = TrainProgress.Leg(legIndex: 0, calls: calls)
        let p = TrainProgress(legs: [leg], now: t0.addingTimeInterval(130), liveLocation: nil, drawn: c[1])
        #expect(p.phase == .stopped)
        #expect(p.state(legIndex: 0, call: 1) == .here)
    }

    @Test func leavesTheBoardingStopOnTime() {
        // Live data with no record of leaving the first call yet: the train
        // sets off at its departure time, not 45 s later (review, Change 57).
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let calls = (0..<3).map { i in
            TrainProgress.Call(name: "S\(i)", time: t0.addingTimeInterval(Double(i) * 120), exact: true, chainage: Double(i) * 1000)
        }
        let leg = TrainProgress.Leg(legIndex: 0, calls: calls, isLive: true)
        let t = TrainProgress(legs: [leg], now: t0.addingTimeInterval(10), liveLocation: nil).target!
        #expect(t.chainage > 0)
        #expect(t.upper == 1000)
    }
}
