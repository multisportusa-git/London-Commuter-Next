import Foundation
import Testing
import Application
@testable import Domain

// Change 187 (R26, P1, legacy safety patch). Leave-by (Commute tab, the rider's default screen): the trip planner call
// in LeaveByBoardView was `try?`, so a network or planner blip left an empty plan, and `LeaveBy.fallback` answered
// `.nothing`: "NOTHING TO CATCH RIGHT NOW · No live departures towards Charlton from Nadine Street", often above a board
// listing departures. That is a wrong answer shown as right. A failed plan now says it can't plan the trip (with the
// last good plan's time if there is one). The first three tests failed on the code before the fix (the stub kept the
// old answer, `.nothing`).

nonisolated(unsafe) private let iso = ISO8601DateFormatter()
/// 16 Oct 2026 08:40 London (07:40 UTC).
private let base = iso.date(from: "2026-10-16T07:40:00Z")!
private func at(_ seconds: Double) -> String { iso.string(from: base.addingTimeInterval(seconds)) }

private func bus(_ line: String, to destination: String, in seconds: Double) -> Departure {
    Departure(line: line, mode: "bus", platform: "M", direction: "", destination: destination,
              expectedAt: at(seconds), scheduledAt: at(seconds), secondsToArrive: Int(seconds), operatorName: nil, status: nil)
}

/// The 486 from Nadine Street (stop M) towards North Greenwich, planned to board in `seconds`.
private func plan486(boardIn seconds: Double) -> JourneyRoute {
    JourneyRoute(durationMinutes: 12, departureTime: at(seconds), arrivalTime: at(seconds + 720), legs: [
        JourneyLeg(label: "486", color: "#DC241F", mode: "bus", from: "Nadine Street", to: "Anchor and Hope Lane",
                   path: [[51.4887, 0.0304], [51.4920, 0.0290]], departureTime: at(seconds), lineName: "486",
                   directions: ["North Greenwich Station"], fromId: "490010146N", fromLat: 51.4887, fromLon: 0.0304,
                   toLat: 51.4920, toLon: 0.0290),
    ], transferNote: "", fare: nil)
}

private func rows(_ d: [Departure], _ plan: TripPlan) -> [LeaveBy.Row] {
    LeaveBy.rows(departures: d, plan: plan, hasDestination: true, walk: nil, earliest: nil, showAll: false, now: base).rows
}

extension TripPlanning {
@Suite("Leave-by says it can't plan the trip when the planner fails (R26, Change 187)")
struct LeaveByPlanFailedR26Tests {
    @Test func aFailedPlanWithNothingToShowSaysItCantPlanNotNothingToCatch() {
        let failed = base.addingTimeInterval(-5)
        guard case .cantPlan(let last) = LeaveBy.fallback(rows: [], plan: .empty, hasDestination: true, now: base,
                                                          planFailedAt: failed, planFetchedAt: nil) else {
            Issue.record("a failed planner was shown as 'nothing to catch'")
            return
        }
        #expect(last == nil, "no plan ever came in, so there is no last plan to name")
    }

    @Test func theFieldCaseABoardFullOfOtherBusesStillSaysItCantPlan() {
        // The board lists departures (here a 177), none tied to the trip because the plan is missing.
        let r = rows([bus("177", to: "Thamesmead", in: 180), bus("472", to: "Thamesmead", in: 300)], .empty)
        guard case .cantPlan = LeaveBy.fallback(rows: r, plan: .empty, hasDestination: true, now: base,
                                                planFailedAt: base.addingTimeInterval(-5), planFetchedAt: nil) else {
            Issue.record("above a board listing departures, a failed planner read as 'no live departures'")
            return
        }
    }

    @Test func aFailureAfterAnEarlierAnswerNamesWhenThatAnswerCameIn() {
        // The planner answered once (with no route), then failed: say so, with the time of the last answer.
        let answered = base.addingTimeInterval(-300), failed = base.addingTimeInterval(-5)
        guard case .cantPlan(let last) = LeaveBy.fallback(rows: [], plan: .empty, hasDestination: true, now: base,
                                                          planFailedAt: failed, planFetchedAt: answered) else {
            Issue.record("a failure after an earlier answer was shown as 'nothing to catch'")
            return
        }
        #expect(last == answered)
    }

    @Test func anAnswerFromMoreThanAnHourAgoIsNotNamed() {
        // After a night's sleep, "the planner last answered at 17:45" would read as today's (review).
        guard case .cantPlan(let last) = LeaveBy.fallback(rows: [], plan: .empty, hasDestination: true, now: base,
                                                          planFailedAt: base.addingTimeInterval(-5),
                                                          planFetchedAt: base.addingTimeInterval(-3 * 3600)) else {
            Issue.record("a failed planner was shown as 'nothing to catch'")
            return
        }
        #expect(last == nil)
    }

    @Test func theBoardIsCalledLiveOnlyWhileItsOwnDataIsLive() {
        // As the green dot (Freshness): at most 10 s old, and the last refresh did not fail. Never over stale data.
        #expect(LeaveBy.boardIsLive(updated: base.addingTimeInterval(-5), refreshFailed: false, now: base))
        #expect(LeaveBy.boardIsLive(updated: base.addingTimeInterval(-10), refreshFailed: false, now: base))
        #expect(!LeaveBy.boardIsLive(updated: base.addingTimeInterval(-10.5), refreshFailed: false, now: base))
        #expect(!LeaveBy.boardIsLive(updated: base.addingTimeInterval(-5), refreshFailed: true, now: base))
        #expect(!LeaveBy.boardIsLive(updated: nil, refreshFailed: false, now: base))
        #expect(LeaveBy.boardIsLive(updated: base.addingTimeInterval(1), refreshFailed: false, now: base),
                "a refresh between two 1 s ticks is still live (review)")
        #expect(!LeaveBy.boardIsLive(updated: base.addingTimeInterval(60), refreshFailed: false, now: base), "a future stamp is not proof")
    }

    // Guards: the rest of the hero is unchanged.

    @Test func aPlannerThatAnsweredWithNoRouteIsStillNothing() {
        guard case .nothing = LeaveBy.fallback(rows: [], plan: .empty, hasDestination: true, now: base,
                                               planFailedAt: nil, planFetchedAt: base.addingTimeInterval(-5)) else {
            Issue.record("an answered, empty plan must stay 'nothing to catch'")
            return
        }
    }

    @Test func aFailureOlderThanALaterAnswerIsForgotten() {
        guard case .nothing = LeaveBy.fallback(rows: [], plan: .empty, hasDestination: true, now: base,
                                               planFailedAt: base.addingTimeInterval(-300),
                                               planFetchedAt: base.addingTimeInterval(-5)) else {
            Issue.record("a failure the planner has since recovered from still showed")
            return
        }
    }

    @Test func theLastGoodPlanStillPointsAtItsBusOnTheBoard() throws {
        // The newest try failed but the last good plan is kept: its 486 on the board is still shown as it is.
        let plan = TripPlan(routes: [plan486(boardIn: 180)])
        let the486 = bus("486", to: "North Greenwich", in: 30)  // too soon to aim for
        let r = rows([the486], plan)
        try #require(r.first?.route != nil, "the 486 is matched to the plan")
        let f = LeaveBy.fallback(rows: r, plan: plan, hasDestination: true, now: base,
                                 planFailedAt: base.addingTimeInterval(-5), planFetchedAt: base.addingTimeInterval(-130))
        guard case .onBoard(let shown) = f else {
            Issue.record("with a last good plan, its 486 on the board must still be shown: \(f)")
            return
        }
        #expect(shown.id == the486.id)
    }

    @Test func theLastGoodPlanNotYetOnTheBoardStillNamesItsLine() {
        let plan = TripPlan(routes: [plan486(boardIn: 600)])
        guard case .planned(let line, _) = LeaveBy.fallback(rows: [], plan: plan, hasDestination: true, now: base,
                                                            planFailedAt: base.addingTimeInterval(-5),
                                                            planFetchedAt: base.addingTimeInterval(-130)) else {
            Issue.record("the last good plan's next ride was lost")
            return
        }
        #expect(line == "486")
    }

    @Test func aStationBoardWithNoTripIsNotAboutThePlanner() {
        guard case .nothing = LeaveBy.fallback(rows: [], plan: .empty, hasDestination: false, now: base,
                                               planFailedAt: base.addingTimeInterval(-5), planFetchedAt: nil) else {
            Issue.record("a station board with no trip must not talk about planning")
            return
        }
    }

    @Test func theWordsSayTheBoardIsLiveOnlyWhenItIs() {
        let lastPlan = base.addingTimeInterval(-300)
        let live = LeaveBy.cantPlanCopy(lastPlanAt: lastPlan, boardIsLive: true, clock: { _ in "08:35" })
        #expect(live.title == "Can't plan this trip right now")
        #expect(live.detail.contains("isn't answering") && live.detail.contains("last answered at 08:35") && live.detail.contains("is live"))
        let stale = LeaveBy.cantPlanCopy(lastPlanAt: nil, boardIsLive: false, clock: { _ in "08:35" })
        #expect(!stale.detail.contains("live") && !stale.detail.contains("answered at"),
                "never claim a live board over stale data, nor a last plan that never came: \(stale.detail)")
        #expect(stale.spoken.hasPrefix("Can't plan this trip right now"))
    }
}
}
