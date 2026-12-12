@testable import Domain
import Foundation
import Testing

// Change 351 (J8): JourneyRoute.walkHasTransitFollowing(at:) drives the walk endpoint marker's role
// (.destination when trailing, .change when transit follows). Tested here at the model level since StopRole
// lives in the app target and cannot be imported in CommuterKit tests.

@Suite("J8: walk destination marker role")
struct WalkMarkerRoleJ8Tests {
    private func route(_ legs: [JourneyLeg]) -> JourneyRoute {
        JourneyRoute(durationMinutes: 10, departureTime: "09:00", arrivalTime: "09:10",
                     legs: legs, transferNote: "")
    }
    private func transit() -> JourneyLeg {
        JourneyLeg(label: "Central line", color: "#E32017", mode: "tube",
                   from: "Bank", to: "Liverpool Street", durationMinutes: 3)
    }
    private func walk() -> JourneyLeg {
        JourneyLeg(label: "Walk", color: "#5B6670", mode: "walking",
                   from: "Liverpool Street", to: "Spitalfields", durationMinutes: 5,
                   toLat: 51.5186, toLon: -0.0757)
    }

    // A walk at the end of the journey has no transit following it → should become .destination.
    @Test func trailingWalkHasNoTransitFollowing() {
        let r = route([transit(), walk()])
        #expect(!r.walkHasTransitFollowing(at: 1))
    }

    // A walk before another transit leg has transit following it → should become .change.
    @Test func walkBeforeTransitHasTransitFollowing() {
        let r = route([walk(), transit()])
        #expect(r.walkHasTransitFollowing(at: 0))
    }

    // A walk-only journey has no transit following it → .destination.
    @Test func walkOnlyJourneyHasNoTransitFollowing() {
        let r = route([walk()])
        #expect(!r.walkHasTransitFollowing(at: 0))
    }

    // Walk sandwiched: transit → walk → transit. Walk has transit following it → .change.
    @Test func walkBetweenTransitLegsHasTransitFollowing() {
        let r = route([transit(), walk(), transit()])
        #expect(r.walkHasTransitFollowing(at: 1))
    }

    // marks() guard — model-level predicates (marks() is private app-target; guard reads these properties directly).
    // Failure mode: walkMarkerCoordinate nil → guard skips silently (JourneyView.swift comment).

    // Absent coordinates → walkMarkerCoordinate nil → guard condition fails → no walk mark added.
    @Test func guardFailsWhenWalkMarkerCoordinateNil() {
        let leg = JourneyLeg(label: "Walk", color: "#5B6670", mode: "walking",
                             from: "Liverpool Street", to: "Spitalfields", durationMinutes: 5)
        #expect(leg.walkMarkerCoordinate == nil, "nil coord must fail the marks() guard")
    }

    // Zero coordinates (older broker sentinel) → walkMarkerCoordinate nil → guard skips.
    @Test func guardFailsWhenWalkMarkerCoordinateZero() {
        let leg = JourneyLeg(label: "Walk", color: "#5B6670", mode: "walking",
                             to: "Spitalfields", toLat: 0, toLon: 0)
        #expect(leg.walkMarkerCoordinate == nil, "zero-coord sentinel must fail the marks() guard")
    }

    // Valid coordinates AND non-empty `to` → guard passes → walk mark should be added.
    @Test func guardPassesWhenCoordAndToPresent() {
        let leg = JourneyLeg(label: "Walk", color: "#5B6670", mode: "walking",
                             from: "Liverpool Street", to: "Spitalfields", durationMinutes: 5,
                             toLat: 51.5186, toLon: -0.0757)
        #expect(leg.walkMarkerCoordinate != nil, "valid coord must pass the marks() guard")
        #expect(!(leg.to ?? "").isEmpty, "`to` must be non-empty for the guard to pass")
    }

    // Empty `to` with valid coords → guard's name check fails → no walk mark (wrong label risk removed by walkDestination fix).
    @Test func guardFailsWhenToEmpty() {
        let leg = JourneyLeg(label: "Walk", color: "#5B6670", mode: "walking",
                             to: "", toLat: 51.5186, toLon: -0.0757)
        #expect((leg.to ?? "").isEmpty, "empty `to` must fail the marks() name guard")
    }
}
