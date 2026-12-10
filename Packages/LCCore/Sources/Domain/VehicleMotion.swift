import Foundation

// Smooth vehicle motion along the route (Change 50).
//
// Before: the bus's chainage was recomputed from scratch every second from
// TfL's latest figures. When a stop's predicted time passed while TfL still
// predicted it, the bus froze short of the stop; when the next poll dropped
// the stop, it leapt forward. A later figure from TfL made it stall
// (it may not go backwards), an earlier one made it jump. JB, 17:42: "jerky
// ... stall out then jerk twice as far on the next movement".
//
// Now TfL's rules give a *target* (where the evidence says the bus is, how
// fast that point is moving, and hard bounds), and this engine moves the
// drawn bus toward it like a vehicle: a speed that changes at a bus-like
// acceleration, braking into a stop it must not pass, catching up over a
// few seconds rather than in one frame, never going backwards. It is
// stepped every display frame, so the bus glides.

/// What the evidence says, recomputed whenever TfL or the clock moves it.
public struct MotionTarget: Equatable, Sendable {
    /// Where the evidence places the vehicle (metres along the route).
    public var chainage: Double
    /// How fast that estimate is moving along the route, m/s (0 when held
    /// at a stop TfL still predicts).
    public var speed: Double
    /// The vehicle can't be drawn beyond this (a stop TfL still predicts,
    /// or the end of the line).
    public var upper: Double
    /// Seconds to close a gap to the target: short for the rider's GPS,
    /// longer for TfL's coarser figures.
    public var responseTime: Double

    public init(chainage: Double, speed: Double, upper: Double, responseTime: Double = VehicleMotion.tflResponse) {
        self.chainage = chainage
        // A bad speed or response time (NaN, infinity) must not poison the integration: it becomes "not moving"
        // and the usual response. A bad chainage or upper bound can't be repaired: `isUsable` is false and the
        // engine ignores the target (R16).
        self.speed = speed.isFinite ? max(0, speed) : 0
        self.upper = upper
        self.responseTime = responseTime.isFinite ? responseTime : VehicleMotion.tflResponse
    }

    /// The evidence is a real place: finite chainage and bound. VehicleMotion ignores a target that is not,
    /// and keeps the last good position (R16: it used to stick at -infinity for good).
    public var isUsable: Bool { chainage.isFinite && upper.isFinite }
}

public struct VehicleMotion: Equatable, Sendable {
    public private(set) var chainage: Double?
    public private(set) var speed: Double = 0
    private var lastTime: Date?

    /// A London bus tops out around 50 km/h on the roads it uses; trains
    /// get more room.
    public var maxSpeed: Double
    public static let acceleration = 1.2       // m/s², a bus pulling away
    public static let braking = 2.5            // m/s², the hardest it slows when told to
    public static let comfortBraking = 1.0     // m/s², the curve it rolls into a stop on
    public static let tflResponse = 7.0        // s
    public static let crawl = 2.0              // m/s, ahead of the evidence
    public static let gpsResponse = 1.5        // s
    /// Further behind the evidence than this, it may go up to
    /// `catchUpFactor` times its top speed to close the gap. It is never
    /// placed there outright mid-ride (the old engine leapt 504 m).
    public static let catchUpGap = 120.0
    public static let catchUpFactor = 1.4

    public init(maxSpeed: Double = 16) { self.maxSpeed = maxSpeed }

    /// Advances to `time` toward `target`.
    public mutating func step(to time: Date, target: MotionTarget) {
        // A clock or a target that is not a number moves nothing and is not remembered (R16).
        guard time.isFiniteInstant, target.isUsable else { return }
        defer { lastTime = time }
        guard let s = chainage, s.isFinite, let last = lastTime else { place(target); return }
        let elapsed = time.timeIntervalSince(last)
        // Time running backwards (a clock change) waits for the clock to catch up; it never moves the bus back.
        guard elapsed > 0 else { return }
        if elapsed > 3 {
            // Back from the background (or a long hitch): put it where the
            // evidence is rather than racing it there in front of the rider.
            place(target)
            return
        }
        // Integrate in small steps so a dropped frame doesn't change the path.
        var remaining = elapsed
        var pos = s, v = speed
        while remaining > 1e-6 {
            let dt = min(remaining, 1.0 / 30)
            remaining -= dt
            let err = target.chainage - pos
            var desired = target.speed + err / max(target.responseTime, 0.1)
            // Ahead of TfL's figure (TfL pushed a time later): it can't
            // reverse, so it keeps a slow crawl while the evidence is moving
            // rather than stopping dead - a stall is what JB saw.
            if err < 0, target.speed > 0 { desired = max(desired, min(target.speed * 0.35, VehicleMotion.crawl)) }
            // Evidence standing still ahead (a stop it's waiting at): drive
            // up to it and stop on a braking curve, rather than creeping the
            // last metres forever.
            if target.speed == 0, err > 0 { desired = max(desired, min((2 * VehicleMotion.comfortBraking * err).squareRoot(), 8)) }
            // Far behind (TfL caught up in one go): close the gap a little
            // faster than a bus cruises, but along the road, never a jump.
            let cap = err > VehicleMotion.catchUpGap ? maxSpeed * VehicleMotion.catchUpFactor : maxSpeed
            desired = min(max(desired, 0), cap)
            // Roll into the stop it must not pass on a comfortable curve.
            let room = max(0, target.upper - pos)
            desired = min(desired, (2 * VehicleMotion.comfortBraking * room).squareRoot())
            if desired > v { v = min(desired, v + VehicleMotion.acceleration * dt) }
            else { v = max(desired, v - VehicleMotion.braking * dt) }
            pos = min(pos + v * dt, max(target.upper, pos))
            if pos >= target.upper, target.upper >= s { v = min(v, 0.0) }
        }
        chainage = max(s, pos)      // never backwards
        speed = v
    }

    /// Puts the vehicle straight at the target (first fix, or a snap).
    public mutating func place(_ target: MotionTarget) {
        guard target.isUsable else { return }
        let start = min(target.chainage, target.upper)
        chainage = max(chainage?.finiteOrNil ?? start, start)
        speed = min(target.speed, maxSpeed)
    }

    /// Re-expresses the position on a new line (Apple's road replacing
    /// TfL's) through the stop-relative place: same stretch, same share.
    public mutating func remap(oldStops: [Double], newStops: [Double]) {
        guard let s = chainage, oldStops.count == newStops.count, oldStops.count > 1,
              oldStops.allSatisfy(\.isFinite), newStops.allSatisfy(\.isFinite) else { return }
        guard let i = oldStops.lastIndex(where: { $0 <= s }), i + 1 < oldStops.count else {
            chainage = s <= (oldStops.first ?? 0) ? newStops.first : newStops.last
            return
        }
        let span = oldStops[i + 1] - oldStops[i]
        let f = span > 0 ? (s - oldStops[i]) / span : 0
        chainage = newStops[i] + (newStops[i + 1] - newStops[i]) * f
    }
}

/// Drives `VehicleMotion` every display frame from evidence that arrives
/// about once a second (Change 50). Between evidence updates the target
/// keeps moving at its own speed, up to its bound, so the bus doesn't
/// slow and surge on a 1-second rhythm. The app's map and the ride replay
/// test both use this, so what is tested is what is drawn.
public struct MotionDriver: Sendable {
    public private(set) var motion: VehicleMotion
    private var target: MotionTarget?
    private var targetTime: Date?

    public init(maxSpeed: Double = 16) { motion = VehicleMotion(maxSpeed: maxSpeed) }

    public var chainage: Double? { motion.chainage }

    /// New evidence (a fresh `RouteTrack.target`), as of `time`.
    public mutating func update(_ target: MotionTarget?, at time: Date) {
        // Evidence that is not a number is dropped: the last good target (and where the bus is) stay (R16).
        if let target, !target.isUsable { return }
        guard time.isFiniteInstant else { return }
        self.target = target
        targetTime = time
    }

    /// Steps to a display frame at `time`; returns the drawn chainage.
    @discardableResult
    public mutating func frame(at time: Date) -> Double? {
        guard var t = target, t.isUsable, let t0 = targetTime, time.isFiniteInstant, t0.isFiniteInstant else { return motion.chainage }
        let ahead = max(0, time.timeIntervalSince(t0))
        t.chainage = min(t.chainage + t.speed * ahead, max(t.upper, t.chainage))
        motion.step(to: time, target: t)
        return motion.chainage
    }

    /// Forget the motion so the next frame places the bus at the evidence:
    /// for a change of *kind* of evidence (the screen's opening estimate
    /// giving way to TfL's live figures), where gliding hundreds of metres
    /// would show a journey that never happened.
    public mutating func reset() {
        motion = VehicleMotion(maxSpeed: motion.maxSpeed)
        target = nil
        targetTime = nil
    }

    /// The line was replaced (Apple's road arrived): keep the bus at the
    /// same place relative to its stops.
    public mutating func remap(oldStops: [Double], newStops: [Double]) {
        motion.remap(oldStops: oldStops, newStops: newStops)
    }
}
