import Foundation
import Testing
@testable import Domain

// Change 150 (R88, 15 Oct 05:27-05:30, build ec62754+). Commute tab, Nadine Street -> Charlton. The journey card
// planned "05:47-06:05, 380 [EB] Nadine Street -> change at Woolwich Dockyard -> Southeastern [WB]". TfL had no 380
// prediction yet; the board listed the 486 from Stop L. `LeaveBy.rows` found nothing on the board that matched the
// plan and listed every departure, and the view then dropped the "must match the plan" rule for the hero, so it said
// "LEAVE BY 05:29 · 05:40 to Bexleyheath · 486 · Stop L" for a bus that goes via Shooters Hill and never reaches
// Woolwich Dockyard. The explanatory note sat below the hero. A wrong answer shown as right.

nonisolated(unsafe) private let iso = ISO8601DateFormatter()
/// 15 Oct 2026 05:27 London (04:27 UTC).
private let base = iso.date(from: "2026-10-15T04:27:00Z")!
private func at(_ seconds: Double) -> String { iso.string(from: base.addingTimeInterval(seconds)) }

private func bus(_ line: String, to destination: String, in seconds: Double) -> Departure {
    Departure(line: line, mode: "bus", platform: "L", direction: "", destination: destination,
              expectedAt: at(seconds), scheduledAt: at(seconds), secondsToArrive: Int(seconds), operatorName: nil, status: nil)
}

/// The card's plan: 380 from Nadine Street (towards Belmarsh) to Woolwich Dockyard, then Southeastern.
private func plan380(boardIn seconds: Double = 20 * 60) -> TripPlan {
    TripPlan(routes: [JourneyRoute(durationMinutes: 18, departureTime: at(seconds), arrivalTime: at(seconds + 18 * 60), legs: [
        JourneyLeg(label: "380", color: "#DC241F", mode: "bus", from: "Nadine Street", to: "Woolwich Dockyard",
                   path: [[51.4887, 0.0304], [51.4960, 0.0520]], departureTime: at(seconds), lineName: "380",
                   directions: ["Belmarsh"], fromId: "490010146L", fromLat: 51.4887, fromLon: 0.0304,
                   toLat: 51.4960, toLon: 0.0520),
        JourneyLeg(label: "Southeastern", color: "#000", mode: "national-rail", from: "Woolwich Dockyard", to: "Charlton",
                   path: [[51.4960, 0.0520], [51.4866, 0.0314]], departureTime: at(seconds + 12 * 60), lineName: "Southeastern",
                   directions: ["London Cannon Street"]),
    ], transferNote: "1 change", fare: nil)])
}

private let twoMinuteWalk = WalkEstimate(seconds: 120, metres: 150, routed: true)

private func board(_ d: [Departure], _ plan: TripPlan, hasDestination: Bool = true, walk: WalkEstimate? = twoMinuteWalk)
    -> (rows: [LeaveBy.Row], unmatchedFallback: Bool) {
    LeaveBy.rows(departures: d, plan: plan, hasDestination: hasDestination, walk: walk, earliest: nil, showAll: false, now: base)
}

extension TripPlanning {
@Suite("Leave-by hero never offers an off-plan departure (R88, Change 150)")
struct LeaveByOffPlanHeroTests {
    @Test func aCatchableBusThatIsNotThePlansFirstRideIsNeverTheHero() {
        // 05:27: no 380 prediction yet; the 486 to Bexleyheath is due 05:40, catchable with a 2 minute walk.
        let plan = plan380()
        let result = board([bus("486", to: "Bexleyheath, Town Centre", in: 13 * 60)], plan)
        #expect(result.unmatchedFallback, "nothing on the board matches the plan, so every departure is listed")
        #expect(result.rows.count == 1, "the list of departures may stay as information")
        #expect(LeaveBy.heroRow(in: result.rows, hasDestination: true, plan: plan) == nil,
                "the 486 can't do the plan: it is not offered as the thing to leave for")
        guard case .planned(let line, let when) = LeaveBy.fallback(rows: result.rows, plan: plan, hasDestination: true, now: base) else {
            Issue.record("the hero should say NEXT ON YOUR PLAN, not offer the 486")
            return
        }
        #expect(line == "380")
        #expect(when == plan.routes[0].plannedBoarding)
    }

    @Test func thePlansBusOnTheBoardIsTheHero() {
        // 05:30: the 380 to Belmarsh is due 05:47 at Stop L; the 486 is still listed.
        let plan = plan380(boardIn: 17 * 60)
        let the380 = bus("380", to: "Belmarsh", in: 17 * 60)
        let result = board([bus("486", to: "Bexleyheath, Town Centre", in: 10 * 60), the380], plan)
        #expect(!result.unmatchedFallback)
        #expect(LeaveBy.heroRow(in: result.rows, hasDestination: true, plan: plan)?.id == the380.id)
    }

    @Test func noPlanKeepsTodaysBehaviour() {
        // A station board (no destination): the best catchable departure is the hero, as before.
        let the486 = bus("486", to: "Bexleyheath, Town Centre", in: 13 * 60)
        let station = board([the486], .empty, hasDestination: false)
        #expect(LeaveBy.heroRow(in: station.rows, hasDestination: false, plan: .empty)?.id == the486.id)
        // A trip with no plan: nothing ties a row to the trip, so none is the hero (unchanged).
        let trip = board([the486], .empty)
        #expect(LeaveBy.heroRow(in: trip.rows, hasDestination: true, plan: .empty) == nil)
        guard case .nothing = LeaveBy.fallback(rows: trip.rows, plan: .empty, hasDestination: true, now: base) else {
            Issue.record("no plan, nothing matched: unchanged")
            return
        }
    }

    @Test func aTooTightPlanBusIsStillShownAsTooTight() {
        // Only the 380, due in 2 minutes with a 10 minute walk: Change 141's on-board too-tight row, not the 486.
        let plan = plan380(boardIn: 120)
        let the380 = bus("380", to: "Belmarsh", in: 120)
        let walk = WalkEstimate(seconds: 600, metres: 670, routed: true)
        let result = board([bus("486", to: "Bexleyheath, Town Centre", in: 20 * 60), the380], plan, walk: walk)
        #expect(LeaveBy.heroRow(in: result.rows, hasDestination: true, plan: plan) == nil)
        guard case .onBoard(let shown) = LeaveBy.fallback(rows: result.rows, plan: plan, hasDestination: true, now: base) else {
            Issue.record("the plan's too-tight 380 should be shown as it is")
            return
        }
        #expect(shown.id == the380.id)
        if case .tooTight = shown.reach {} else { Issue.record("expected Too tight") }
    }

    @Test func oncePlannedTimeHasPassedItNamesTheLineWithNoTime() {
        let plan = plan380(boardIn: -300)
        let result = board([bus("486", to: "Bexleyheath, Town Centre", in: 13 * 60)], plan)
        #expect(LeaveBy.heroRow(in: result.rows, hasDestination: true, plan: plan) == nil)
        guard case .planned(let line, let when) = LeaveBy.fallback(rows: result.rows, plan: plan, hasDestination: true, now: base) else {
            Issue.record("expected the plan's line")
            return
        }
        #expect(line == "380" && when == nil)
    }
}
}
