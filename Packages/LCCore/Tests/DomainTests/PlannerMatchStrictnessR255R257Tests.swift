import Foundation
import Testing
@testable import Domain

// L0 phase 3, lane P, PR 2: planner matching. Each test failed on the code before its fix.
//
// R255. Two-way whole-word containment let a short-working to "Stratford" count for "Stratford International". A name
//       inside a LONGER planned name now matches only when the rest is a place-type qualifier ("London Bridge Bus
//       Station") or another alternative ("Blackheath Village or North Greenwich", "London Bridge, Tooley Street").
// R257. A planner leg with no destination names matched every same-line row both ways. A row whose compass direction
//       is not one of the leg's headings is now refused (a missing field is not a positive match).

nonisolated(unsafe) private let iso = ISO8601DateFormatter()
private let base = iso.date(from: "2026-10-16T07:00:00Z")!
private func at(_ seconds: Double) -> String { iso.string(from: base.addingTimeInterval(seconds)) }

private func overground(to destination: String, direction: String = "", line: String = "Southeastern") -> Departure {
    Departure(line: line, mode: "overground", platform: "3", direction: direction, destination: destination,
              expectedAt: at(600), scheduledAt: at(600), secondsToArrive: 600, operatorName: nil, status: nil)
}

private func plan(towards directions: [String]?, line: String = "Southeastern", mode: String = "overground",
                  path: [[Double]] = [[51.4520, -0.0009], [51.5052, -0.0860]]) -> TripPlan {
    TripPlan(routes: [JourneyRoute(durationMinutes: 12, departureTime: at(600), arrivalTime: at(1320), legs: [
        JourneyLeg(label: line, color: "#000", mode: mode, from: "A", to: "B", path: path, departureTime: at(600),
                   lineName: line, directions: directions),
    ], transferNote: "", fare: nil)])
}

@Suite("R255: a short name inside a longer planned one is not that place")
struct NearNamesakeR255Tests {
    @Test func stratfordIsNotStratfordInternational() {
        let p = plan(towards: ["Stratford International"])
        #expect(p.route(for: overground(to: "Stratford")) == nil)
        #expect(p.route(for: overground(to: "Stratford International")) != nil)
        #expect(plan(towards: ["Woolwich Arsenal"]).route(for: overground(to: "Woolwich")) == nil)
    }

    @Test func aLongerRowNameStillMatches() {
        #expect(plan(towards: ["Stratford"]).route(for: overground(to: "Stratford International")) != nil)
        #expect(plan(towards: ["North Greenwich"]).route(for: overground(to: "Blackheath Village or North Greenwich")) != nil)
    }

    @Test func qualifiersAndAlternativesStillMatch() {
        #expect(plan(towards: ["London Bridge Bus Station"]).route(for: overground(to: "London Bridge")) != nil)
        #expect(plan(towards: ["London Bridge, Tooley Street"]).route(for: overground(to: "London Bridge")) != nil)
        #expect(plan(towards: ["Blackheath Village or North Greenwich"]).route(for: overground(to: "North Greenwich")) != nil)
        #expect(plan(towards: ["Gravesend / Dartford"]).route(for: overground(to: "Dartford")) != nil)
        #expect(plan(towards: ["Cannon Street"]).route(for: overground(to: "London Cannon Street")) != nil)
    }

    @Test func theAgreementRuleItself() {
        let k = TripPlan.containmentKey
        #expect(!TripPlan.destinationAgrees(row: k("Stratford"), planned: k("Stratford International")))
        #expect(TripPlan.destinationAgrees(row: k("Stratford International"), planned: k("Stratford")))
        #expect(TripPlan.destinationAgrees(row: k("Cannon St"), planned: k("London Cannon Street")))
        #expect(!TripPlan.destinationAgrees(row: k("Bridge"), planned: k("Kew Bridge")))
        #expect(!TripPlan.destinationAgrees(row: k(""), planned: k("Stratford")))
        #expect(!TripPlan.destinationAgrees(row: k("Stratford"), planned: k("")))
        #expect(!TripPlan.destinationAgrees(row: k("Tonbridge"), planned: k("London Bridge")))
    }
}

@Suite("R257: a leg with no destination names does not take a row heading another way")
struct LegWithoutDirectionsR257Tests {
    // Eastwards: about 3.5 km due east.
    private let east = [[51.5000, -0.1000], [51.5000, -0.0500]]

    @Test func aRowHeadingTheLegsWayMatches() {
        let p = plan(towards: nil, line: "District", mode: "tube", path: east)
        #expect(p.route(for: overground(to: "Upminster", direction: "Eastbound", line: "District")) != nil)
    }

    @Test func aRowHeadingAnotherWayIsRefused() {
        let p = plan(towards: nil, line: "District", mode: "tube", path: east)
        #expect(p.route(for: overground(to: "Ealing Broadway", direction: "Westbound", line: "District")) == nil, "opposite")
        #expect(p.route(for: overground(to: "Edgware Road", direction: "Northbound", line: "District")) == nil, "across")
    }

    @Test func aRowWithNoUsableDirectionIsNotRefusedByThisRule() {
        // Nothing to compare: the line is all there is (a row with an unknown word, or none, keeps today's behaviour).
        let p = plan(towards: nil, line: "District", mode: "tube", path: east)
        #expect(p.route(for: overground(to: "Upminster", direction: "", line: "District")) != nil)
        #expect(p.route(for: overground(to: "Upminster", direction: "Outer Rail", line: "District")) != nil)
    }

    @Test func aLegWithNamesIsUntouched() {
        let p = plan(towards: ["Upminster"], line: "District", mode: "tube", path: east)
        #expect(p.route(for: overground(to: "Upminster", direction: "Northbound", line: "District")) != nil,
                "the destination decides when the plan names one")
    }
}
