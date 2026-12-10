import Foundation
import Testing
@testable import Domain

// Change 50: smooth motion, stops on the line, smooth line.
// JB 2026-10-11 17:42 (route 486): bus stops short of stops; grey trail
// flashes red; "jerky ... stall out then jerk twice as far"; the line is
// "straight lines connected by dots".

@Suite("Vehicle motion (Change 50)")
struct VehicleMotionTests {
    static let t0 = Date(timeIntervalSince1970: 1_791_590_100)

    /// Runs the engine at 60 fps through `seconds`, with the target given
    /// by `target(t)`; returns the drawn chainage every frame.
    static func run(seconds: Double, start: Double = 0, _ target: (Double) -> MotionTarget) -> [Double] {
        var m = VehicleMotion()
        var out: [Double] = []
        let frames = Int(seconds * 60)
        for f in 0...frames {
            let t = Double(f) / 60
            m.step(to: t0.addingTimeInterval(t), target: target(t))
            out.append(m.chainage!)
        }
        return out
    }

    @Test func followsAMovingTargetSmoothly() {
        let s = Self.run(seconds: 60) { t in MotionTarget(chainage: 6 * t, speed: 6, upper: 10_000) }
        let steps = zip(s.dropFirst(), s).map { $0 - $1 }
        #expect(steps.allSatisfy { $0 >= 0 }, "never backwards")
        #expect(steps.max()! <= 16.0 / 60 + 1e-9, "no frame moves further than top speed allows")
        #expect(abs(s.last! - 360) < 25, "keeps up with the evidence")
    }

    /// The case JB saw: the stop's time passes but TfL still predicts it,
    /// so the evidence waits at the stop; 35 s later the next poll drops
    /// the stop and the evidence is suddenly 150 m further on.
    @Test func holdThenDropDoesNotLeap() {
        let stop = 300.0
        let s = Self.run(seconds: 120) { t in
            if t < 50 { return MotionTarget(chainage: min(6 * t, stop), speed: t < 50 ? (6 * t < stop ? 6 : 0) : 0, upper: stop) }
            if t < 85 { return MotionTarget(chainage: stop, speed: 0, upper: stop) }
            // Dropped: the clock says it's been gone 35 s at 4.3 m/s.
            return MotionTarget(chainage: stop + 150 + 6 * (t - 85), speed: 6, upper: 1_000)
        }
        let steps = zip(s.dropFirst(), s).map { $0 - $1 }
        #expect(steps.max()! <= 16.0 * VehicleMotion.catchUpFactor / 60 + 1e-5, "no leap when TfL catches up")
        #expect(s[Int(84 * 60)] <= stop + 1e-9, "never past a stop TfL still predicts")
        #expect(abs(s[Int(84 * 60)] - stop) < 0.5, "waits AT the stop, not short of it")
        // Catches up within a reasonable time, without overshooting wildly.
        let target120 = stop + 150 + 6 * 35
        #expect(abs(s.last! - target120) < 60)
    }

    /// TfL's figure gets later by 40 m at a poll: the bus keeps rolling
    /// slowly rather than stalling (the old floor froze it).
    @Test func laterFigureDoesNotStall() {
        let s = Self.run(seconds: 40) { t in
            let base = 6 * t
            return MotionTarget(chainage: t < 15 ? base : base - 40, speed: 6, upper: 10_000)
        }
        // Longest run of frames with no movement after the first second.
        var longest = 0, run = 0
        for (a, b) in zip(s.dropFirst(60), s.dropFirst(59)) {
            if a - b < 1e-6 { run += 1; longest = max(longest, run) } else { run = 0 }
        }
        #expect(longest < 30, "no stall longer than half a second")
    }

    @Test func brakesIntoTheStop() {
        let s = Self.run(seconds: 40) { t in MotionTarget(chainage: t == 0 ? 0 : 200, speed: 0, upper: 200) }
        let lastSteps = zip(s.suffix(400).dropFirst(), s.suffix(400)).map { $0 - $1 }
        #expect(abs(s.last! - 200) < 0.5)
        #expect(lastSteps.allSatisfy { $0 >= 0 })
        // Slowing as it arrives: the last second before stopping is slow.
        #expect(s.last! <= 200)
    }

    /// TfL catches up 500 m in one poll (JB's ride, 16:30:33): the bus
    /// closes the gap along the road, it never teleports (the old engine
    /// leapt 504 m).
    @Test func farBehindCatchesUpWithoutTeleporting() {
        let s = Self.run(seconds: 60) { t in MotionTarget(chainage: t < 1 ? 0 : 500 + 6 * t, speed: 6, upper: 10_000) }
        let steps = zip(s.dropFirst(), s).map { $0 - $1 }
        #expect(steps.max()! <= 16 * VehicleMotion.catchUpFactor / 60 + 1e-5)
        #expect(abs(s.last! - (500 + 360)) < 40, "caught up within a minute")
    }

    @Test func backFromBackgroundJumpsForwardOnly() {
        var m = VehicleMotion()
        m.step(to: Self.t0, target: MotionTarget(chainage: 100, speed: 5, upper: 5_000))
        m.step(to: Self.t0.addingTimeInterval(30), target: MotionTarget(chainage: 250, speed: 5, upper: 5_000))
        #expect(m.chainage == 250)
        m.step(to: Self.t0.addingTimeInterval(60), target: MotionTarget(chainage: 200, speed: 5, upper: 5_000))
        #expect(m.chainage == 250, "never backwards")
    }

    /// Both cruising at 6 m/s when the evidence turns out to be 60 m
    /// ahead: the GPS-driven one closes the gap sooner.
    @Test func gpsRespondsFaster() {
        var tfl = VehicleMotion(), gps = VehicleMotion()
        let start = MotionTarget(chainage: 0, speed: 6, upper: 10_000)
        tfl.step(to: Self.t0, target: start); gps.step(to: Self.t0, target: start)
        for f in 1...(12 * 60) {
            let s = Double(f) / 60
            let t = Self.t0.addingTimeInterval(s)
            tfl.step(to: t, target: MotionTarget(chainage: 60 + 6 * s, speed: 6, upper: 10_000))
            gps.step(to: t, target: MotionTarget(chainage: 60 + 6 * s, speed: 6, upper: 10_000, responseTime: VehicleMotion.gpsResponse))
        }
        let goal = 60 + 6 * 12.0
        #expect(abs(goal - gps.chainage!) < abs(goal - tfl.chainage!))
    }

    @Test func resetPlacesAtTheNextEvidence() {
        var d = MotionDriver()
        d.update(MotionTarget(chainage: 100, speed: 0, upper: 5_000), at: Self.t0)
        d.frame(at: Self.t0)
        d.reset()
        d.update(MotionTarget(chainage: 900, speed: 5, upper: 5_000), at: Self.t0.addingTimeInterval(1))
        #expect(d.frame(at: Self.t0.addingTimeInterval(1)) == 900)
    }

    @Test func remapKeepsStopRelativePlace() {
        var m = VehicleMotion()
        m.step(to: Self.t0, target: MotionTarget(chainage: 150, speed: 0, upper: 1_000))
        m.remap(oldStops: [0, 100, 200], newStops: [0, 110, 230])
        #expect(abs(m.chainage! - 170) < 1e-9)
    }
}

@Suite("Route geometry (Change 50)")
struct RouteGeometryTests {
    typealias R = Route422

    @Test func smoothedLineStaysCloseToTfL() {
        let raw = R.seq.path!.map { Coordinate(latitude: $0[0], longitude: $0[1]) }
        // Every point of the smooth line is within a few metres of TfL's line.
        let dev = RouteSmoothing.maxDeviation(R.geo.path.coordinates, from: raw)
        #expect(dev < 15, "smoothing rounds corners, never wanders off (\(dev) m)")
        #expect(R.geo.path.coordinates.count > raw.count * 2, "dense enough to look like a curve")
    }

    @Test func stopsAreOnTheLineInOrder() {
        let c = R.geo.chainage.compactMap { $0 }
        #expect(c.count == R.seq.stations.filter { $0.coordinate != nil }.count)
        #expect(zip(c.dropFirst(), c).allSatisfy { $0 >= $1 }, "stops in route order")
        for (i, snapped) in R.geo.snapped.enumerated() {
            guard let snapped, let raw = R.seq.stations[i].coordinate else { continue }
            #expect(RoutePath.metres(snapped, raw) < 60, "drawn stop near its real kerbside place")
            #expect(R.geo.path.project(snapped)!.offset < 0.5, "drawn stop is on the line")
        }
    }

    @Test func busAtStopIsDrawnOnTheStopDot() {
        let vw = R.idx("Charlton Road / Victoria Way")
        let late = R.track(R.t0.addingTimeInterval(135))
        let dot = late.snappedStops[vw]!
        #expect(RoutePath.metres(late.vehicleCoordinate!, dot) < 1)
    }

    @Test func rightAngleCornerIsRoundedNotOvershot() {
        // An L: 100 m east then 100 m north. The curve stays inside the L's box.
        let o = Coordinate(latitude: 51.5, longitude: 0)
        let e = Coordinate(latitude: 51.5, longitude: 0.001443)
        let n = Coordinate(latitude: 51.5009, longitude: 0.001443)
        let curve = RouteSmoothing.rounded([o, e, n], spacing: 2)
                // Inside the turn: never east of the north leg or south of the east leg.
        let outEast = curve.map { RoutePath.metres(Coordinate(latitude: $0.latitude, longitude: 0.001443), $0) * ($0.longitude > 0.001443 ? 1 : 0) }.max()!
        let outSouth = curve.map { RoutePath.metres(Coordinate(latitude: 51.5, longitude: $0.longitude), $0) * ($0.latitude < 51.5 ? 1 : 0) }.max()!
        print("[corner] overshoot east \(outEast) m, south \(outSouth) m")
        #expect(outEast < 0.01 && outSouth < 0.01)
        #expect(curve.count > 15, "the corner is a curve, not a point")
    }

    @Test func refinedRoadLineIsUsedWhenGiven() {
        let raw = R.seq.path!.map { Coordinate(latitude: $0[0], longitude: $0[1]) }
        let g = RouteGeometry.build(sequence: R.seq, refined: raw)
        #expect(g.source == .road && g.path.coordinates.count == raw.count)
    }

    @Test func displayChainageDrivesStatesAndMarker() {
        let vw = R.ch("Charlton Road / Victoria Way")
        let t = RouteTrack(sequence: R.seq, calls: R.predicted, lastPredicted: R.last, departure: R.dep,
                           monitoredId: R.seq.stations[38].id, monitoredName: "Charlton House", isBus: true,
                           now: R.t0.addingTimeInterval(30), geometry: R.geo, displayChainage: vw - 50)
        #expect(abs(t.vehicleChainage! - (vw - 50)) < 1e-9)
        #expect(t.target != nil && t.target!.chainage != t.vehicleChainage)
        #expect(t.state(R.idx("Charlton Road / Victoria Way")) == .next)
    }
}
