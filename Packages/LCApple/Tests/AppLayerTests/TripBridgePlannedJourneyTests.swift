@testable import Domain
@testable import Application
@testable import Device
@testable import Presentation
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// J1 (D-28, 27 Oct 2026): TripBridge.imOnThisPlannedJourney robustness — every failure mode has a test.

@MainActor
@Suite("TripBridge.imOnThisPlannedJourney failure modes")
struct TripBridgePlannedJourneyTests {
    private func root(_ session: ScriptedTripSession) -> TripRoot {
        TripRoot(session: { session }, lock: AppLock(locked: false), isEnabled: { true }, now: { Date() })
    }

    private func walkOnlyRoute() -> JourneyRoute {
        JourneyRoute(durationMinutes: 5, departureTime: T.iso(T.t0), arrivalTime: T.iso(T.at(5)), legs: [
            JourneyLeg(label: "Walk", color: "#000", mode: "walking", from: "A", to: "B", durationMinutes: 5),
        ], transferNote: "")
    }

    @Test func emptyLegsYieldsCouldNotStart() {
        let session = ScriptedTripSession()
        let r = root(session)
        // A walk-only route has no ride legs; TripLegBuilder produces empty — bridge must report couldNotStart.
        #expect(r.bridge.imOnThisPlannedJourney(walkOnlyRoute()) == .couldNotStart)
        #expect(session.started.isEmpty, "session must not be asked to start")
    }

    @Test func bridgeOffYieldsUnavailable() {
        // Bridge with no root wired: isBridgeAvailable is false.
        let bridge = TripBridge(now: { Date() })
        #expect(bridge.imOnThisPlannedJourney(walkOnlyRoute()) == .unavailable)
    }
}
