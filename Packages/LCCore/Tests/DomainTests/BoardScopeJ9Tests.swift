import Foundation
import Testing
@testable import Domain

// J9 (C04, defect 27 Oct): the Commute board for a chosen District trip at Monument also listed
// Circle line and unrelated rows, because the planner returned Circle as an alternative route and
// TripPlan matched departures against every service it held, not just the chosen leg's line.
// Fix: TripPlan(routes:scopedToLine:) restricts route(for:) to the chosen line; CommuteModel
// builds a scoped plan from the first (followed) route's line.
//
// Failure modes (each with a test below):
//   FM1 missing line id on the departure → the scope key "" ≠ "district" → dropped (scopedDropsEmptyLine)
//   FM2 calling points unknown for an alternative line → alternative excluded; main list may be empty
//       → unmatchedFallback true (emptyMainListWhenAllOtherLine)
//   FM3 empty after filter (all board rows are from another line) → matched rows empty,
//       unmatchedFallback set (emptyMainListWhenAllOtherLine)
//   FM4 stale data keeps age: TripPlan.route(for:) is time-agnostic; the existing DepartureTiming /
//       TripFreshness path applies unchanged (scopedMatchIsAgeAgnostic)

nonisolated(unsafe) private let iso = ISO8601DateFormatter()
private let base = iso.date(from: "2026-10-27T09:00:00Z")!
private func at(_ s: Double) -> String { iso.string(from: base.addingTimeInterval(s)) }
private let now = iso.date(from: "2026-10-27T09:00:00Z")!

// Monument [51.5109, -0.0895] → Whitechapel [51.5194, -0.0599]: eastbound, ~2.2 km
private let monumentToWhitechapel = [[51.5109, -0.0895], [51.5194, -0.0599]]

private func districtRoute() -> JourneyRoute {
    JourneyRoute(durationMinutes: 8, departureTime: at(600), arrivalTime: at(1080), legs: [
        JourneyLeg(label: "District line", color: "#007D32", mode: "tube",
                   from: "Monument", to: "Whitechapel", path: monumentToWhitechapel,
                   departureTime: at(600), lineName: "District line",
                   directions: ["Upminster"], toId: "940GZZLUWHC",
                   fromLat: 51.5109, fromLon: -0.0895, toLat: 51.5194, toLon: -0.0599),
    ], transferNote: "", fare: nil)
}

private func circleRoute() -> JourneyRoute {
    // The planner offers this Circle alternative alongside the chosen District route.
    JourneyRoute(durationMinutes: 10, departureTime: at(700), arrivalTime: at(1300), legs: [
        JourneyLeg(label: "Circle line", color: "#FFD300", mode: "tube",
                   from: "Monument", to: "Whitechapel", path: monumentToWhitechapel,
                   departureTime: at(700), lineName: "Circle line",
                   directions: ["Hammersmith (H&C Line)", "Edgware Road (Circle Line)"],
                   toId: "940GZZLUWHC",
                   fromLat: 51.5109, fromLon: -0.0895, toLat: 51.5194, toLon: -0.0599),
    ], transferNote: "", fare: nil)
}

private func districtDep() -> Departure {
    Departure(line: "District line", mode: "tube", platform: "1", direction: "Eastbound",
              destination: "Upminster", expectedAt: at(300), scheduledAt: at(300),
              secondsToArrive: 300, operatorName: nil, status: nil)
}

private func circleDep(direction: String = "Eastbound", to dest: String = "Hammersmith (H&C Line)") -> Departure {
    Departure(line: "Circle line", mode: "tube", platform: "2", direction: direction,
              destination: dest, expectedAt: at(240), scheduledAt: at(240),
              secondsToArrive: 240, operatorName: nil, status: nil)
}

@Suite("J9: board scope — chosen line filters cross-line departures")
struct BoardScopeJ9Tests {

    // Core fix: scoped plan rejects Circle departures on a District-scoped board.
    @Test func scopedDistrictPlanRejectsCircleRow() {
        let plan = TripPlan(routes: [districtRoute(), circleRoute()], scopedToLine: "District line")
        #expect(plan.route(for: circleDep()) == nil,
                "Circle/Hammersmith EB must not match a District-scoped plan")
    }

    // Westbound Circle rejected by scope (not by line alone — covers the full exclusion path).
    @Test func scopedDistrictPlanRejectsWestboundCircle() {
        let plan = TripPlan(routes: [districtRoute(), circleRoute()], scopedToLine: "District line")
        #expect(plan.route(for: circleDep(direction: "Westbound", to: "Edgware Road (Circle Line)")) == nil,
                "Circle/Edgware Road WB must not match a District-scoped plan")
    }

    // Same-line departures still match (the scope does not over-filter).
    @Test func scopedDistrictPlanAcceptsDistrictRow() {
        let plan = TripPlan(routes: [districtRoute(), circleRoute()], scopedToLine: "District line")
        #expect(plan.route(for: districtDep()) != nil,
                "District/Upminster EB must match a District-scoped plan")
    }

    // Backwards compatibility: an unscoped plan (existing callers, e.g. the Board tab standalone)
    // still accepts Circle departures when the plan holds a Circle service (K44 behaviour preserved).
    @Test func unscopedPlanStillMatchesCircle() {
        let plan = TripPlan(routes: [districtRoute(), circleRoute()])
        #expect(plan.route(for: circleDep()) != nil,
                "Unscoped plan must still match Circle via its Circle service")
    }

    // FM1: a departure whose line field is empty is dropped (lineKey("") = "" ≠ "district").
    @Test func scopedDropsEmptyLine() {
        let plan = TripPlan(routes: [districtRoute()], scopedToLine: "District line")
        let dep = Departure(line: "", mode: "tube", platform: "1", direction: "Eastbound",
                           destination: "Upminster", expectedAt: at(300), scheduledAt: at(300),
                           secondsToArrive: 300, operatorName: nil, status: nil)
        #expect(plan.route(for: dep) == nil, "Missing line id must be dropped by the scope filter")
    }

    // FM2 + FM3: when the board holds only Circle departures on a District-scoped plan,
    // the matched rows list is empty and unmatchedFallback is true (the caller shows
    // "no direct trains, N others from this platform").
    @Test func emptyMainListWhenAllOtherLine() {
        let plan = TripPlan(routes: [districtRoute(), circleRoute()], scopedToLine: "District line")
        let deps = [circleDep(direction: "Eastbound", to: "Hammersmith (H&C Line)"),
                    circleDep(direction: "Westbound", to: "Edgware Road (Circle Line)")]
        let (rows, fallback) = LeaveBy.rows(departures: deps, plan: plan, hasDestination: true,
                                            walk: nil, earliest: nil, showAll: false, now: now)
        #expect(rows.filter { $0.route != nil }.isEmpty, "No District rows → matched list must be empty")
        #expect(fallback, "unmatchedFallback must be true so the caller can report N others")
    }

    // FM4: TripPlan.route(for:) is time-agnostic; age handling is the board's concern.
    @Test func scopedMatchIsAgeAgnostic() {
        let plan = TripPlan(routes: [districtRoute()], scopedToLine: "District line")
        // Departure with a time far in the past — TripPlan should still match it.
        let old = Departure(line: "District line", mode: "tube", platform: "1", direction: "Eastbound",
                           destination: "Upminster", expectedAt: at(-600), scheduledAt: at(-600),
                           secondsToArrive: -600, operatorName: nil, status: nil)
        #expect(plan.route(for: old) != nil, "Scoped match must work regardless of departure age")
    }

    // signUnjudged must also respect the scope: a Circle row on a District-scoped board is not
    // "unjudged" (it is simply not the plan's service), so the hero must not say "cannot tell".
    @Test func signUnjudgedRespectsScopeOnCrossLineRow() {
        let plan = TripPlan(routes: [districtRoute(), circleRoute()], scopedToLine: "District line")
        #expect(!plan.signUnjudged(circleDep()),
                "A Circle row on a District-scoped plan is excluded, not unjudged")
    }

    // Review finding #1: an empty-string scopedToLine must be treated as nil (unscoped).
    // lineKey("") == "" which rejects every real departure and blanks the board.
    @Test func emptyStringScopeIsUnscoped() {
        let plan = TripPlan(routes: [districtRoute()], scopedToLine: "")
        #expect(plan.route(for: districtDep()) != nil,
                "scopedToLine \"\" must not blank the board; empty scope is treated as nil (unscoped)")
    }
}
