import CoreLocation
import Foundation
import Testing
@testable import Domain
@testable import TestSupport

// Change 50: replay of JB's real route 486 ride (Sun 11 Oct 2026, 17:21-17:48,
// Charlton Park Road towards North Greenwich), from the phone's ride recorder.
// Only TfL's own data is kept in the fixture (the route and every vehicle
// prediction poll); JB's GPS and the old drawn positions are not committed.
//
// What the old engine drew on the phone (from the recorder's 5-second
// position log, before this change): the bus did not move at all in 123 of
// 291 five-second windows, then leapt up to 504 m in 6 s - JB: "stall out
// then jerk twice as far on the next movement".
//
// Here the same TfL polls drive the new engine at 60 frames a second,
// exactly as the map does (MotionDriver), and the drawn bus is measured.

@Suite("Ride replay: route 486 (Change 50)")
struct RideReplayTests {
    struct Poll { let time: Date; let calls: [VehicleCall] }

    static let ride: (seq: LineSequence, polls: [Poll], dep: Departure, station: String) = {
        let url = coreFixtureURL("ride-486-2026-10-11", "jsonl")
        let text = try! String(contentsOf: url, encoding: .utf8)
        let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var seq: LineSequence?
        var polls: [Poll] = []
        var start: [String: Any] = [:]
        for line in text.split(separator: "\n") {
            let data = Data(line.utf8)
            let obj = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
            switch obj["type"] as? String {
            case "start": start = obj
            case "sequence":
                let stations = (obj["stations"] as! [[String: Any]]).map {
                    LineStation(id: $0["id"] as! String, name: $0["name"] as! String,
                                lat: $0["lat"] as? Double, lon: $0["lon"] as? Double, chainage: $0["chainage"] as? Double)
                }
                seq = LineSequence(lineId: obj["lineId"] as! String, lineName: "486", direction: obj["direction"] as! String,
                                   stations: stations, stationIndex: obj["stationIndex"] as! Int, path: obj["path"] as? [[Double]])
            case "calls":
                let calls = (obj["calls"] as! [[String: Any]]).map {
                    VehicleCall(stopId: $0["stopId"] as! String, stopName: $0["stopName"] as! String, expectedAt: $0["expectedAt"] as! String)
                }
                polls.append(Poll(time: iso.date(from: obj["t"] as! String)!, calls: calls))
            default: break
            }
        }
        let dep = Departure(line: "486", mode: "bus", platform: "", direction: "", destination: start["destination"] as! String,
                            expectedAt: start["expectedAt"] as! String, scheduledAt: start["expectedAt"] as! String, secondsToArrive: 0,
                            operatorName: nil, status: nil)
        return (seq!, polls, dep, start["stationId"] as! String)
    }()

    struct Result {
        var frames: [(t: Date, drawn: Double, evidence: Double, upper: Double)] = []
        var stops: [Double] = []
    }

    /// Plays the ride: a poll lands when it was logged, the screen ticks
    /// every second (evidence) and draws at 60 fps (motion).
    static let result: Result = {
        let r = ride
        let geo = RouteGeometry.build(sequence: r.seq)
        var driver = MotionDriver()
        var calls: [VehicleCall]?
        var last: [String: Date] = [:]
        var pollIndex = 0
        var out = Result(stops: geo.chainage.compactMap { $0 })
        let t0 = r.polls.first!.time, t1 = r.polls.last!.time
        var evidence: MotionTarget?
        let fps = 60.0
        var frame = 0
        while true {
            let t = t0.addingTimeInterval(Double(frame) / fps)
            if t > t1 { break }
            var newPoll = false
            while pollIndex < r.polls.count, r.polls[pollIndex].time <= t {
                calls = r.polls[pollIndex].calls
                for c in r.polls[pollIndex].calls { if let d = DepartureFormatting.date(fromISO8601: c.expectedAt) { last[c.stopId] = d } }
                pollIndex += 1
                newPoll = true
            }
            if frame % Int(fps) == 0 || newPoll {
                let track = RouteTrack(sequence: r.seq, calls: calls, lastPredicted: last, departure: r.dep,
                                       monitoredId: r.station, monitoredName: "Charlton Park Road", isBus: true, now: t,
                                       geometry: geo)
                evidence = track.target
                driver.update(track.target, at: t)
            }
            if let s = driver.frame(at: t), let e = evidence {
                out.frames.append((t, s, e.chainage, e.upper))
            }
            frame += 1
        }
        return out
    }()

    @Test func noLeaps() {
        let f = Self.result.frames
        let steps = zip(f.dropFirst(), f).map { $0.drawn - $1.drawn }
        let worst = steps.max() ?? 0
        print("[replay] frames \(f.count), worst frame step \(worst) m, never backwards: \(steps.allSatisfy { $0 >= -1e-9 })")
        #expect(steps.allSatisfy { $0 >= -1e-9 }, "never backwards")
        #expect(worst <= 16.0 * VehicleMotion.catchUpFactor / 60 + 1e-5, "no frame faster than a bus catching up can go")
    }

    /// The old engine's measure: how far the bus moved in each 5 s window.
    @Test func fiveSecondWindowsLikeTheOldLog() {
        let f = Self.result.frames
        var windows: [Double] = []
        var i = 0
        while i + 300 < f.count { windows.append(f[i + 300].drawn - f[i].drawn); i += 300 }
        let still = windows.filter { $0 < 0.5 }.count
        let maxJump = windows.max() ?? 0
        print("[replay] 5 s windows: \(windows.count), not moving: \(still), biggest: \(Int(maxJump)) m (old: 123 of 291 still, 504 m)")
        #expect(maxJump <= 16 * VehicleMotion.catchUpFactor * 5 + 0.01, "no 5-second leap beyond bus speed (old: 504 m)")
    }

    /// Stops still happen (a bus does wait), but never a freeze while TfL's
    /// evidence says it is moving.
    @Test func noStallWhileEvidenceMoves() {
        let f = Self.result.frames
        var longest = 0, run = 0
        for k in 1..<f.count {
            let moved = f[k].drawn - f[k - 1].drawn
            let evidenceAhead = f[k].evidence - f[k].drawn > 15 && f[k].upper - f[k].drawn > 15
            if moved < 1e-4 && evidenceAhead { run += 1; longest = max(longest, run) } else { run = 0 }
        }
        print("[replay] longest freeze while the evidence is ahead: \(Double(longest) / 60) s")
        #expect(longest < 30, "no freeze longer than half a second while the evidence is ahead")
    }

    /// Beyond the stop TfL lists next only when TfL itself moved its
    /// figure back (pushed a stop's time later after it had gone stale);
    /// rare, and never by more than a short stretch.
    @Test func pastTheBoundOnlyRarelyAndBriefly() {
        let f = Self.result.frames
        let over = f.map { $0.drawn - max($0.upper, $0.evidence) }
        let frames = over.filter { $0 > 0.01 }.count
        let worst = over.max() ?? 0
        print("[replay] past TfL's bound: \(String(format: "%.1f", 100 * Double(frames) / Double(f.count)))% of frames, worst \(Int(worst)) m")
        #expect(Double(frames) / Double(f.count) < 0.03)
        #expect(worst < 150)
    }

    @Test func staysWithTheEvidence() {
        let gaps = Self.result.frames.map { abs($0.evidence - $0.drawn) }.sorted()
        let median = gaps[gaps.count / 2], p95 = gaps[Int(Double(gaps.count) * 0.95)]
        print("[replay] distance from TfL's evidence: median \(Int(median)) m, 95th \(Int(p95)) m")
        // The tail is the catch-up glides after TfL's own jumps (up to 500 m
        // in one poll on this ride): the price of never teleporting.
        #expect(median < 20 && p95 < 200)
    }

    /// At a stop it waits ON the stop (JB: "stopping consistently before
    /// the bus stop"). It only rests anywhere else when TfL moved its figure
    /// back behind it (it can't reverse) - never short of a stop TfL says
    /// it has reached.
    @Test func restsOnStops() {
        let f = Self.result.frames
        let stops = Self.result.stops
        var onStop = 0, aheadOfTfL = 0, behind: [String] = []
        var still = 0
        for k in 1..<f.count {
            if f[k].drawn - f[k - 1].drawn < 1e-4 { still += 1; continue }
            if still >= 120 {
                let r = f[k - 1]
                let d = stops.map { abs($0 - r.drawn) }.min() ?? .infinity
                if d < 1 { onStop += 1 }
                else if r.drawn > r.evidence { aheadOfTfL += 1 }
                else { behind.append("\(r.t) at \(Int(r.drawn)) m, \(Int(d)) m from a stop") }
            }
            still = 0
        }
        print("[replay] rests of 2 s+: on a stop \(onStop), waiting for TfL to catch up \(aheadOfTfL), short of where TfL says \(behind.count) \(behind)")
        #expect(behind.isEmpty, "never resting short of where TfL places it")
        #expect(onStop >= 3 * aheadOfTfL)
    }
}
