import Foundation
import Testing
@testable import Domain

// R252 (P1, audit M1-1): when no row matches, the line-only fallback took any train on the plan's line that is not proven
// to head away. An Elizabeth line train to Shenfield was then the LEAVE BY hero for a Woolwich -> Abbey Wood plan, though
// it never runs the Abbey Wood branch (the same two-branch problem as the Northern line, R253).

nonisolated(unsafe) private let iso = ISO8601DateFormatter()
private let base = iso.date(from: "2026-10-15T16:30:00Z")!
private func at(_ seconds: Double) -> String { iso.string(from: base.addingTimeInterval(seconds)) }

private func elizabeth(to destination: String) -> Departure {
    Departure(line: "Elizabeth line", mode: "elizabeth-line", platform: "1", direction: "", destination: destination,
              expectedAt: at(600), scheduledAt: at(600), secondsToArrive: 600, operatorName: nil, status: nil)
}

private func plan(from: String, to: String, directions: [String],
                  path: [[Double]] = [[51.4910, 0.0540], [51.4910, 0.1210]], rail: RailFacts = RailFacts()) -> TripPlan {
    TripPlan(routes: [JourneyRoute(durationMinutes: 6, departureTime: at(600), arrivalTime: at(960), legs: [
        JourneyLeg(label: "Elizabeth line", color: "#6950a1", mode: "elizabeth-line", from: from, to: to,
                   path: path, departureTime: at(600), lineName: "Elizabeth line",
                   directions: directions),
    ], transferNote: "", fare: nil)], rail: rail)
}

private let termini: [String: Coordinate] = [
    "Shenfield": Coordinate(latitude: 51.6308, longitude: 0.3292),
    "Abbey Wood": Coordinate(latitude: 51.4910, longitude: 0.1210),
    "Reading": Coordinate(latitude: 51.4584, longitude: -0.9731),
]

private func withTermini(_ body: (RailFacts) -> Void) {
    body(RailFacts(termini: Dictionary(uniqueKeysWithValues: termini.map { (TripPlan.placeKey($0.key), $0.value) })))
}

extension TripPlanning {
@Suite("Elizabeth line-only fallback refuses the other branch (R252)")
struct ElizabethBranchLineOnlyR252Tests {
    @Test func aShenfieldTrainIsNotTheWoolwichToAbbeyWoodTrain() {
        withTermini { rail in
            let p = plan(from: "Woolwich", to: "Abbey Wood", directions: ["Abbey Wood"], rail: rail)
            #expect(p.route(for: elizabeth(to: "Shenfield"), lineOnly: true) == nil)
        }
    }

    @Test func anAbbeyWoodTrainStillMatchesAndShenfieldPlansStillMatchShenfield() {
        withTermini { rail in
            let p = plan(from: "Woolwich", to: "Abbey Wood", directions: ["Abbey Wood"], rail: rail)
            let q = plan(from: "Stratford", to: "Romford", directions: ["Shenfield"], rail: rail)
            #expect(p.route(for: elizabeth(to: "Abbey Wood"), lineOnly: true) != nil)
            #expect(q.route(for: elizabeth(to: "Shenfield"), lineOnly: true) != nil)
            #expect(q.route(for: elizabeth(to: "Abbey Wood"), lineOnly: true) == nil)
        }
    }

    @Test func aWestboundLegKeepsTheFallbackForAnyTerminus() {
        withTermini { rail in
            let p = plan(from: "Woolwich", to: "Canary Wharf", directions: ["Paddington"], path: [[51.4910, 0.0540], [51.5050, -0.0200]], rail: rail)
            #expect(p.route(for: elizabeth(to: "Reading"), lineOnly: true) != nil)
        }
    }
}
}
