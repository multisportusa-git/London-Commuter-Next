import Foundation
import Testing
@testable import Domain

// Change 213 (R267, audit M3-4, 16 Oct). The legacy Leave-by board (LeaveByBoardView) sorted departures by the
// `expectedAt` STRING. A hub board mixes TfL rows ("...T08:40:00Z") with National Rail rows ("...T09:05:00+01:00",
// which is 08:05Z), so at Woolwich Arsenal the DLR 40 minutes away was listed (and, on a board with no destination,
// picked as the hero) before the train in 5 minutes, every day until the clocks change on 25 Oct. These tests failed
// on the legacy string sort moved verbatim into `LeaveBy.ordered`; review 1 I1 (empty expectedAt keeps its scheduled
// place) failed on 970d1d6a. Evidence: .qa/coordinator/reviews/c213-evidence/ (r267-red.txt, r267-red-i1.txt).

private func departure(_ line: String, mode: String, to destination: String, at expectedAt: String,
                       platform: String = "1") -> Departure {
    Departure(line: line, mode: mode, platform: platform, direction: "", destination: destination,
              expectedAt: expectedAt, scheduledAt: expectedAt, secondsToArrive: 0, operatorName: nil, status: nil)
}

@Suite("R267 Leave-by board order (Change 213)")
struct LeaveByOrderR267Tests {
    @Test("A rail row in BST (+01:00) sorts before a later TfL row in UTC (Z)")
    func mixedOffsetsSortByInstant() {
        let dlr = departure("DLR", mode: "dlr", to: "Bank", at: "2026-10-16T08:40:00Z")
        let train = departure("Southeastern", mode: "national-rail", to: "London Cannon Street", at: "2026-10-16T09:05:00+01:00")
        let ordered = LeaveBy.ordered([dlr, train])
        #expect(ordered.map(\.line) == ["Southeastern", "DLR"])
    }

    @Test("Fractional seconds and plain times interleave by instant")
    func fractionalSecondsInterleave() {
        let a = departure("DLR", mode: "dlr", to: "Bank", at: "2026-10-16T08:10:30.500Z")
        let b = departure("Southeastern", mode: "national-rail", to: "Dartford", at: "2026-10-16T09:10:00+01:00")
        let c = departure("Elizabeth", mode: "elizabeth-line", to: "Abbey Wood", at: "2026-10-16T08:12:00Z")
        #expect(LeaveBy.ordered([c, a, b]).map(\.line) == ["Southeastern", "DLR", "Elizabeth"])
    }

    @Test("The repeated hour on 25 Oct: 01:30+01:00 (00:30Z) leaves before 01:10Z")
    func repeatedHourCrossing() {
        let gmt = departure("N1", mode: "bus", to: "Thamesmead", at: "2026-10-25T01:10:00Z")
        let bst = departure("Southeastern", mode: "national-rail", to: "Gravesend", at: "2026-10-25T01:30:00+01:00")
        #expect(LeaveBy.ordered([gmt, bst]).map(\.line) == ["Southeastern", "N1"])
    }

    @Test("The same instant in two spellings ties on destination, then platform")
    func sameInstantTieBreak() {
        let z = departure("DLR", mode: "dlr", to: "Stratford", at: "2026-10-16T08:05:00Z", platform: "2")
        let bst = departure("Southeastern", mode: "national-rail", to: "Barnehurst", at: "2026-10-16T09:05:00+01:00", platform: "3")
        let bst2 = departure("Southeastern", mode: "national-rail", to: "Barnehurst", at: "2026-10-16T09:05:00+01:00", platform: "1")
        #expect(LeaveBy.ordered([z, bst, bst2]).map(\.platform) == ["1", "3", "2"])
    }

    @Test("A row with neither time readable goes last, never first, and nothing is dropped")
    func unreadableLast() {
        let bad = departure("DLR", mode: "dlr", to: "Bank", at: "")
        let junk = departure("DLR", mode: "dlr", to: "Lewisham", at: "soon")
        let good = departure("Southeastern", mode: "national-rail", to: "Dartford", at: "2026-10-16T09:05:00+01:00")
        let ordered = LeaveBy.ordered([bad, junk, good])
        #expect(ordered.count == 3)
        #expect(ordered.first?.destination == "Dartford")
        #expect(ordered.map(\.destination).suffix(2) == ["Bank", "Lewisham"])
    }

    @Test("Review 1 I1: a Delayed train with no estimate (expectedAt \"\") keeps its timetabled place and is not capped off")
    func delayedNoEstimateKeepsScheduledPlace() {
        let a = departure("DLR", mode: "dlr", to: "Bank", at: "2026-10-16T08:10:00Z")
        let b = Departure(line: "Southeastern", mode: "national-rail", platform: "3", direction: "", destination: "Dartford",
                          expectedAt: "", scheduledAt: "2026-10-16T09:20:00+01:00", secondsToArrive: 0,
                          operatorName: nil, status: "Delayed")
        let c = departure("DLR", mode: "dlr", to: "Lewisham", at: "2026-10-16T08:40:00Z")
        let ordered = LeaveBy.ordered([c, b, a])
        #expect(ordered.map(\.destination) == ["Bank", "Dartford", "Lewisham"])
        let now = ISO8601DateFormatter().date(from: "2026-10-16T08:00:00Z")!
        let rows = LeaveBy.rows(departures: ordered, plan: TripPlan(routes: []), hasDestination: false,
                                walk: WalkEstimate(seconds: 0, metres: 0, routed: true, atStop: true),
                                earliest: nil, showAll: false, now: now).rows
        #expect(LeaveBy.capped(rows, limit: 2).map(\.departure.destination).contains("Dartford"))
    }

    @Test("Review 1 I1: a cancelled train with no estimate keeps its timetabled place")
    func cancelledNoEstimateKeepsScheduledPlace() {
        let a = departure("DLR", mode: "dlr", to: "Bank", at: "2026-10-16T08:10:00Z")
        let b = Departure(line: "Southeastern", mode: "national-rail", platform: "3", direction: "", destination: "Dartford",
                          expectedAt: "", scheduledAt: "2026-10-16T09:20:00+01:00", secondsToArrive: 0,
                          operatorName: nil, status: "Cancelled")
        let c = departure("DLR", mode: "dlr", to: "Lewisham", at: "2026-10-16T08:40:00Z")
        #expect(LeaveBy.ordered([c, b, a]).map(\.destination) == ["Bank", "Dartford", "Lewisham"])
    }

    @Test("A station board with no destination heads with the train in 5 min, not the DLR in 40")
    func heroIsTheSoonest() {
        let now = ISO8601DateFormatter().date(from: "2026-10-16T08:00:00Z")!
        let dlr = departure("DLR", mode: "dlr", to: "Bank", at: "2026-10-16T08:40:00Z")
        let train = departure("Southeastern", mode: "national-rail", to: "London Cannon Street", at: "2026-10-16T09:05:00+01:00")
        let walk = WalkEstimate(seconds: 0, metres: 0, routed: true, atStop: true)
        let rows = LeaveBy.rows(departures: LeaveBy.ordered([dlr, train]), plan: TripPlan(routes: []), hasDestination: false,
                                walk: walk, earliest: nil, showAll: false, now: now).rows
        #expect(rows.map(\.departure.line) == ["Southeastern", "DLR"])
        let hero = LeaveBy.best(in: rows, requireRoute: false, hasDestination: false, plan: TripPlan(routes: []))
        #expect(hero?.departure.line == "Southeastern")
    }
}
