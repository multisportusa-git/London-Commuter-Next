@testable import Domain
@testable import Application
@testable import Device
@testable import Presentation
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// Change 349 (J3): planner at-origin window — a train departing within TfL's station-access-time window
// must not be excluded when the rider is already standing at the boarding stop.

@Suite struct PlannerAtOriginJ3Tests {
    // 09:48 London time on the C237 fixture day (15 Oct 2026 BST = UTC+1, so 08:48Z).
    static let now = C237.london("09:48")
    static let request = CommuteScreen.PlanRequest(
        origin: C237.home, destination: C237.work, kind: .fastest, key: "j3-at-origin"
    )

    // Failure mode 1: departure 1 min away, rider at the boarding stop.
    // The planner must send TfL a departure time CommutePlanner.atOriginBuffer seconds BEFORE now,
    // so that a 09:49 train (1 min away) is not excluded by TfL's implicit station-access-time assumption.
    @Test func atOriginStopRequestsEarlierDepartureWindow() async throws {
        let provider = CommuteFakeProvider(
            journey: { _ in .fresh([C237.fastest(now: Self.now)], asOf: Self.now) },
            arrivals: { _ in .refused(Reason("notFound")) }
        )
        let planner = CommutePlanner(provider: provider)
        let walk = WalkEstimate(seconds: 0, metres: 0, routed: true, atStop: true)
        _ = await planner.plan(Self.request, departing: Self.now, walk: walk)

        let req = try #require(provider.journeys.first)
        // 09:48 − 2 min = 09:46 → TfL returns trains from 09:46, including the 09:49.
        #expect(req.time == "0946")
        #expect(req.date == "20261015")
    }

    // Failure mode 2: departure 5 min away, rider at/near the origin — same treatment.
    @Test func atOriginStopWith5MinDepartureAlsoRequestsEarlierWindow() async throws {
        let now5 = Self.now // rider at stop at 09:48; 5-min train = 09:53, still applies the window
        let provider = CommuteFakeProvider(
            journey: { _ in .fresh([C237.fastest(now: now5)], asOf: now5) },
            arrivals: { _ in .refused(Reason("notFound")) }
        )
        let planner = CommutePlanner(provider: provider)
        let walk = WalkEstimate(seconds: 0, metres: 0, routed: true, atStop: true)
        _ = await planner.plan(Self.request, departing: now5, walk: walk)

        let req = try #require(provider.journeys.first)
        #expect(req.time == "0946")
    }

    // When NOT at the stop, no explicit departure time is sent: TfL uses "leaving now" unmodified.
    @Test func notAtOriginStopSendsNoExplicitDepartureTime() async throws {
        let provider = CommuteFakeProvider(
            journey: { _ in .fresh([C237.fastest(now: Self.now)], asOf: Self.now) },
            arrivals: { _ in .refused(Reason("notFound")) }
        )
        let planner = CommutePlanner(provider: provider)
        let walk = WalkEstimate(seconds: 300, metres: 400, routed: true, atStop: false)
        _ = await planner.plan(Self.request, departing: Self.now, walk: walk)

        let req = try #require(provider.journeys.first)
        #expect(req.time == nil)
    }

    // With no walk at all, behaviour is unchanged (nil walk = no adjustment).
    @Test func nilWalkSendsNoExplicitDepartureTime() async throws {
        let provider = CommuteFakeProvider(
            journey: { _ in .fresh([C237.fastest(now: Self.now)], asOf: Self.now) },
            arrivals: { _ in .refused(Reason("notFound")) }
        )
        let planner = CommutePlanner(provider: provider)
        _ = await planner.plan(Self.request, departing: Self.now)

        let req = try #require(provider.journeys.first)
        #expect(req.time == nil)
    }

    // Failure mode 3: .chosen path, rider at the stop, route.startAt nil.
    // The buffer must flow through chosen(departing:) → options(at:) so the first-leg JourneyRequest
    // also gets time="0946". Without the fix (pre-Change 349) chosen received `departing` not `tflStart`.
    @Test func chosenRouteAtStopSendsEarlierDepartureWindow() async throws {
        let leg = CommuteSavedRoute.Leg(from: C237.home, to: C237.work, mode: "national-rail")
        let chosenRoute = CommuteSavedRoute(legs: [leg])
        let chosenRequest = CommuteScreen.PlanRequest(
            origin: C237.home, destination: C237.work,
            kind: .chosen(chosenRoute), key: "j3-chosen-at-origin"
        )
        let provider = CommuteFakeProvider(
            journey: { _ in .fresh([C237.fastest(now: Self.now)], asOf: Self.now) },
            arrivals: { _ in .refused(Reason("notFound")) }
        )
        let planner = CommutePlanner(provider: provider)
        let walk = WalkEstimate(seconds: 0, metres: 0, routed: true, atStop: true)
        _ = await planner.plan(chosenRequest, departing: Self.now, walk: walk)

        let req = try #require(provider.journeys.first)
        // tflStart = 09:48 − 120 s = 09:46; route.startAt nil → planFrom = tflStart → time "0946".
        #expect(req.time == "0946")
    }

    // When the rider has already picked a specific departure (route.startAt is in the future),
    // firstLegTime returns that pick — the buffer must not override it.
    @Test func chosenRouteWithFuturePickDoesNotApplyBuffer() async throws {
        let futureStart = C237.london("09:55")
        let leg = CommuteSavedRoute.Leg(from: C237.home, to: C237.work, mode: "national-rail")
        let chosenRoute = CommuteSavedRoute(legs: [leg], startAt: futureStart)
        let chosenRequest = CommuteScreen.PlanRequest(
            origin: C237.home, destination: C237.work,
            kind: .chosen(chosenRoute), key: "j3-chosen-future-pick"
        )
        let provider = CommuteFakeProvider(
            journey: { _ in .fresh([C237.fastest(now: futureStart)], asOf: Self.now) },
            arrivals: { _ in .refused(Reason("notFound")) }
        )
        let planner = CommutePlanner(provider: provider)
        let walk = WalkEstimate(seconds: 0, metres: 0, routed: true, atStop: true)
        _ = await planner.plan(chosenRequest, departing: Self.now, walk: walk)

        let req = try #require(provider.journeys.first)
        // route.startAt = 09:55 > tflStart (09:46): firstLegTime returns the rider's pick, not the buffer.
        #expect(req.time == "0955")
    }
}
