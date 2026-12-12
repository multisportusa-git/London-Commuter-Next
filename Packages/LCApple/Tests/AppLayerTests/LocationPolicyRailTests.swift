@testable import Domain
@testable import Application
@testable import Presentation
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import CoreLocation
import Foundation
import Testing

// J5 (JB 27 Oct commute): battery 59% at 09:36 → 38% at 10:11 → 9% at 10:31 (50% in 55 min).
// `LocationPolicy.for(phase: .onBoard)` returned `.riding` — `kCLDistanceFilterNone`, every move —
// for every mode including fast rail, where a train at 100 km/h delivers a new fix every ~1–2 s.
// Fix: `.rail` policy (500 m filter, 10 m accuracy) for `.onBoard`/`.approaching` when the leg is a
// high-speed rail mode (nationalRail, tube, elizabethLine, dlr, overground). 500 m ≈ 30 s at 60 km/h.
// The refreshAfter mechanism keeps fixes fresh at stations (stationary → requestLocation every 25 s).

@Suite("J5: on-board rail uses a battery-friendly GPS policy")
struct LocationPolicyRailTests {
    private let t0 = T.t0

    /// RED before fix: returned .riding (kCLDistanceFilterNone), not the coarser .rail policy.
    @Test func onBoardHighSpeedRailReturnsRailPolicy() {
        #expect(LocationPolicy.for(phase: .onBoard, departure: nil, now: t0, isHighSpeedRail: true) == .rail)
    }

    /// RED before fix: .approaching is also on-board, so it needs the rail policy.
    @Test func approachingHighSpeedRailReturnsRailPolicy() {
        #expect(LocationPolicy.for(phase: .approaching, departure: nil, now: t0, isHighSpeedRail: true) == .rail)
    }

    /// .rail accuracy must stay ≤ RiderFixGate.maxAccuracy (50 m) so on-board rail fixes are .usable,
    /// not .coarse; arrival detection stays fix-based rather than falling back to the timed backstop.
    @Test func railPolicyAccuracyStaysWithinFixGate() {
        #expect(LocationPolicy.rail.accuracy <= RiderFixGate.maxAccuracy,
                "rail accuracy must be ≤ 50 m so RiderFixGate yields .usable; battery saving comes from distanceFilter: 500, not coarser accuracy")
    }

    /// RED before fix: .rail policy does not exist yet.
    @Test func railPolicyDistanceFilterReducesUpdates() {
        #expect(LocationPolicy.rail.distanceFilter >= 100,
                "500 m ≈ one update per 30 s at 60 km/h, vs once per ~1 s with kCLDistanceFilterNone")
    }

    /// Regression guard: bus and tram on-board trips keep the .riding policy (every move, 10 m).
    @Test func onBoardNonRailKeepsRidingPolicy() {
        #expect(LocationPolicy.for(phase: .onBoard, departure: nil, now: t0, isHighSpeedRail: false) == .riding)
    }
}
