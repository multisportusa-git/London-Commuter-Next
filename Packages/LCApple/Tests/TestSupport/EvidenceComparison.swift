@testable import Domain
import Foundation

// Replay harness: two separately computed RouteTrack targets are compared for "the same evidence". Until Change 260 the
// geometry went through CLLocation.distance, which is not repeatable under parallel load (K14: up to 4 mm on a 53 m pair, about
// 1e-4 of the distance, so 0.3-0.8 m of chainage 7 km along a route, more than a fixed tolerance can bound), and it flaked on 1
// poll in ~87. `RoutePath.metres` is now a pure function, so the two sides agree to the last bit; this tolerance is only a
// guard against floating-point reordering and is far below any real difference.

enum EvidenceTolerance {
    /// Metres. Measured noise is ~1 mm per distance call, a few mm summed along a route; a real fault (wrong stop,
    /// wrong phase, a different vertex) is tens of metres or more. 0.25 m is ~100x the noise and ~100x under a fault.
    static let metres = 0.25
    /// Metres per second. Speeds are metres over seconds, so the noise is below 1 mm/s; 0.05 m/s is a real change.
    static let speed = 0.05
}

extension MotionTarget {
    /// Same evidence up to floating-point noise in the geometry. The response time is a constant: exact.
    func sameEvidence(as other: MotionTarget) -> Bool { difference(from: other) == nil }

    /// The first field that differs by more than the noise, with both values; nil when the evidence is the same.
    func difference(from other: MotionTarget) -> String? {
        if abs(chainage - other.chainage) > EvidenceTolerance.metres { return "chainage \(chainage) vs \(other.chainage)" }
        if abs(upper - other.upper) > EvidenceTolerance.metres { return "upper \(upper) vs \(other.upper)" }
        if abs(speed - other.speed) > EvidenceTolerance.speed { return "speed \(speed) vs \(other.speed)" }
        if responseTime != other.responseTime { return "responseTime \(responseTime) vs \(other.responseTime)" }
        return nil
    }
}

func sameEvidence(_ a: MotionTarget?, _ b: MotionTarget?) -> Bool { evidenceDifference(a, b) == nil }

/// Why two targets are not the same evidence, naming the field and both values (nil, nil when they are the same).
func evidenceDifference(_ a: MotionTarget?, _ b: MotionTarget?) -> String? {
    switch (a, b) {
    case (nil, nil): nil
    case let (a?, b?): a.difference(from: b)
    case let (a?, nil): "target \(a) vs nil"
    case let (nil, b?): "target nil vs \(b)"
    }
}
