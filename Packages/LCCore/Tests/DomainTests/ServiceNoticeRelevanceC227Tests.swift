@testable import Domain
import Foundation
import Testing

// Change 227 (R366-R375). JB, 17 Oct ~11:3x: a service notice shows only when the disruption affects the user's chosen
// route, for all transit. Not on the route: hidden. Behind the user's stop: collapsed, and only with a noticeable delay
// at the stop (unknown counts as collapsed, never hidden). In front (boarding to alighting, or onward on a board):
// expanded. No affected stops in the data: in front.

// A line drawn as stops A…H eastbound; westbound is the same stations reversed (a tube line's station ids are shared by
// both directions).
private let east = ["A", "B", "C", "D", "E", "F", "G", "H"]
private let west = Array(east.reversed())
private let line = [east, west]

private func notice(_ stops: [String]?, severity: Int? = 5, whole: Bool? = nil, text: String = "No service.") -> ServiceNoticeWire {
    ServiceNoticeWire(severity: severity, severityDescription: "Part Closure", text: text, affectedStops: stops, wholeRoute: whole)
}

private func ride(_ from: String, _ to: String? = nil, ridden: [String] = []) -> NoticeRide {
    NoticeRide(boarding: from, alighting: to, ridden: ridden)
}

private func show(_ n: ServiceNoticeWire, _ r: NoticeRide?, routes: [[String]]? = line, delay: Int? = nil) -> NoticeDisplay {
    NoticeRelevance.display(n, ride: r, routes: routes, delayMinutesAtStop: delay)
}

@Suite("C227: a notice shows only where it affects the user's route")
struct ServiceNoticeRelevanceC227Tests {
    // MARK: Rule 1, not on the route or line

    @Test func stopsOnNoRouteAreUnplacedNeverHidden() {
        // Review 1 F1: stops the line's routes don't hold (an id the routes spell differently, a cut list) can't be
        // placed, so they may be in front: shown, never hidden.
        #expect(show(notice(["X", "Y"]), ride("D", "F")) == .expanded)
        #expect(show(notice(["X", "Y"]), ride("D", "F", ridden: ["E", "F"])) == .collapsed)
    }

    @Test func pastTheAlightingStopIsHidden() {
        // The closure is further along than the user goes.
        #expect(show(notice(["G", "H"]), ride("C", "E")) == .hidden)
    }

    // MARK: Rule 3, in front

    @Test func betweenBoardingAndAlightingIsExpanded() {
        #expect(show(notice(["E"]), ride("D", "G")) == .expanded)
    }

    @Test func atTheBoardingOrAlightingStopIsExpanded() {
        #expect(show(notice(["D"]), ride("D", "G")) == .expanded)
        #expect(show(notice(["G", "H"]), ride("D", "G")) == .expanded)
    }

    @Test func onwardOnABoardIsExpanded() {
        // A board has no alighting stop: anything onward along the line from the chosen stop is in front.
        #expect(show(notice(["H"]), ride("D"), routes: [east]) == .expanded)
    }

    @Test func theRiddenStopsCountEvenWithoutRoutes() {
        #expect(show(notice(["E"]), ride("D", "F", ridden: ["D", "E", "F"]), routes: nil) == .expanded)
    }

    // MARK: Rule 2, behind

    @Test func behindWithTfLReportingDelaysIsCollapsed() {
        #expect(show(notice(["A", "B"], severity: 6), ride("D", "F")) == .collapsed) // Severe Delays
        #expect(show(notice(["A", "B"], severity: 9), ride("D", "F")) == .collapsed) // Minor Delays
    }

    @Test func behindWithThreeMinutesLateIsCollapsed() {
        // JB, 17 Oct: the threshold is 3 minutes (it was 5).
        #expect(show(notice(["A", "B"]), ride("D", "F"), delay: 3) == .collapsed)
        #expect(show(notice(["A", "B"]), ride("D", "F"), delay: 5) == .collapsed)
        #expect(show(notice(["A", "B"]), ride("D", "F"), delay: 12) == .collapsed)
        #expect(NoticeRelevance.noticeableDelayMinutes == 3)
    }

    @Test func behindWithNoNoticeableDelayIsHidden() {
        #expect(show(notice(["A", "B"]), ride("D", "F"), delay: 2) == .hidden)
        #expect(show(notice(["A", "B"]), ride("D", "F"), delay: 0) == .hidden)
        #expect(show(notice(["A", "B"]), ride("D", "F"), delay: -3) == .hidden) // early
    }

    @Test func behindWithUnknownDelayIsCollapsedNotHidden() {
        #expect(show(notice(["A", "B"]), ride("D", "F"), delay: nil) == .collapsed)
        #expect(show(notice(["A"], severity: nil), ride("D", "F")) == .collapsed)
    }

    @Test func onABoardBehindIsCollapsed() {
        #expect(show(notice(["A"]), ride("D"), routes: [east]) == .collapsed)
    }

    // MARK: Direction

    @Test func reversedDirectionSwapsBehindAndBeyond() {
        // Westbound F → D: A and B are past the alighting stop (hidden); G and H are behind (collapsed).
        #expect(show(notice(["A", "B"]), ride("F", "D")) == .hidden)
        #expect(show(notice(["G", "H"]), ride("F", "D")) == .collapsed)
        #expect(show(notice(["E"]), ride("F", "D")) == .expanded)
    }

    @Test func aBusStopOnTheOtherSideOfTheRoadIsHidden() {
        // Bus stop ids differ by direction: a notice for the outbound stops doesn't touch an inbound ride.
        let inbound = ["a1", "b1", "c1", "d1"], outbound = ["d2", "c2", "b2", "a2"]
        #expect(show(notice(["b2", "c2"]), ride("a1", "d1"), routes: [inbound, outbound]) == .hidden)
        #expect(show(notice(["b1"]), ride("a1", "d1"), routes: [inbound, outbound]) == .expanded)
    }

    @Test func aStationBoardSeesBothDirections() {
        // At a station both directions call: what is behind eastbound is onward westbound, so it is in front.
        #expect(show(notice(["A"]), ride("D")) == .expanded)
    }

    // MARK: Branches and loops

    @Test func anotherBranchIsHidden() {
        let main = ["A", "B", "C", "D", "E"], branch = ["R", "S", "C", "D", "E"]
        #expect(show(notice(["A", "B"]), ride("S", "E"), routes: [main, branch]) == .hidden)
        #expect(show(notice(["R"]), ride("S", "E"), routes: [main, branch]) == .collapsed)
        #expect(show(notice(["D"]), ride("S", "E"), routes: [main, branch]) == .expanded)
    }

    @Test func aRouteThatDoesNotReachTheAlightingStopIsNotUsed() {
        // A short working ends at C; the user rides D → F on the full route.
        let short = ["A", "B", "C"]
        #expect(show(notice(["A"]), ride("D", "F"), routes: [short, east]) == .collapsed)
        #expect(show(notice(["H"]), ride("D", "F"), routes: [short, east]) == .hidden)
    }

    @Test func aLoopIsFollowedRoundItsEnd() {
        // A circular route L0 … L4 and back to L0.
        let loop = ["L0", "L1", "L2", "L3", "L4", "L0"]
        #expect(show(notice(["L4"]), ride("L1", "L3"), routes: [loop]) == .hidden)
        #expect(show(notice(["L0"]), ride("L1", "L3"), routes: [loop]) == .collapsed)
        // Riding round the end: L4 → L0 → L1.
        #expect(show(notice(["L0"]), ride("L4", "L1"), routes: [loop]) == .expanded)
        #expect(show(notice(["L2"]), ride("L4", "L1"), routes: [loop]) == .collapsed)
    }

    @Test func onABoardALoopIsFollowedRoundItsEnd() {
        // Review 1 F8: from L3 a circular route goes on through L4, L0 and L1: all onward.
        let loop = ["L0", "L1", "L2", "L3", "L4", "L0"]
        #expect(show(notice(["L1"]), ride("L3"), routes: [loop]) == .expanded)
        #expect(show(notice(["L2"]), ride("L3"), routes: [loop]) == .expanded)
    }

    @Test func aStopVisitedTwiceUsesTheVisitThatReachesTheAlightingStop() {
        // A route that doubles back through C (a terminal loop): A B C D C E.
        let doubled = ["A", "B", "C", "D", "C", "E"]
        #expect(show(notice(["D"]), ride("C", "E"), routes: [doubled]) == .expanded)
        #expect(show(notice(["A"]), ride("C", "E"), routes: [doubled]) == .collapsed)
    }

    // MARK: Missing data

    @Test func noAffectedStopsIsInFront() {
        #expect(show(notice(nil), ride("D", "F")) == .expanded)
        #expect(show(notice([]), ride("D", "F")) == .expanded)
        #expect(show(notice(["", "  "]), ride("D", "F")) == .expanded)
    }

    @Test func theWholeRouteIsInFront() {
        // The 380's diversion: TfL lists every stop of both directions as the "entire route section".
        #expect(show(notice(east, whole: true), ride("D", "F")) == .expanded)
        #expect(show(notice(["X"], whole: true), ride("D", "F")) == .expanded)
    }

    @Test func anUnknownBoardingStopIsInFront() {
        #expect(show(notice(["A"]), nil) == .expanded)
        #expect(show(notice(["A"]), ride("")) == .expanded)
    }

    @Test func noRoutesAndAPartialRideIsInFront() {
        // Can't place the stops against the user: they may be in front.
        #expect(show(notice(["A"]), ride("D", "F"), routes: nil) == .expanded)
        #expect(show(notice(["A"]), ride("D", "F"), routes: []) == .expanded)
        #expect(show(notice(["A"]), ride("D"), routes: nil) == .expanded)
    }

    @Test func noRoutesButEveryRiddenStopKnownIsCollapsed() {
        // The stops ridden are all known and the notice names none of them: behind or past the end, not in front.
        #expect(show(notice(["A"]), ride("D", "F", ridden: ["D", "E", "F"]), routes: nil) == .collapsed)
        // The boarding stop missing from the list: still the whole ride.
        #expect(show(notice(["A"]), ride("D", "F", ridden: ["E", "F"]), routes: nil) == .collapsed)
        // A gap ("" where TfL gave no id) means the ride isn't fully known.
        #expect(show(notice(["A"]), ride("D", "F", ridden: ["D", "", "F"]), routes: nil) == .expanded)
    }

    @Test func aBoardingStopTheRoutesDontHoldIsTreatedAsUnplaced() {
        #expect(show(notice(["A"]), ride("Q", "F")) == .expanded)
        #expect(show(notice(["A"]), ride("Q", "F", ridden: ["Q", "F"])) == .collapsed)
    }

    @Test func aRideAgainstEveryRouteIsUnplaced() {
        // F before D on the only route given: the direction is unknown.
        #expect(show(notice(["A"]), ride("F", "D"), routes: [east]) == .expanded)
    }

    @Test func idsMatchWhateverTheirCaseOrSpaces() {
        #expect(show(notice([" e "]), ride("d", "G")) == .expanded)
        #expect(show(notice(["940gzzluhsd"]), ride("940GZZLUHSD"), routes: [["940GZZLUHSD", "940GZZLUBSC"]]) == .expanded)
    }

    @Test func emptyRoutesAndEmptyStopsInsideRoutesAreIgnored() {
        #expect(show(notice(["A"]), ride("D", "F"), routes: [[], ["", "D", "E", "F"], east]) == .collapsed)
    }

    @Test func theMostProminentPlacementWins() {
        // One notice names a stop behind and a stop in front: in front.
        #expect(show(notice(["A", "E"]), ride("D", "F")) == .expanded)
        // Behind and past the end: behind.
        #expect(show(notice(["A", "H"]), ride("D", "F")) == .collapsed)
    }
}
