import Foundation
import Testing
@testable import Domain

// K44 review (#430, H1). Dropping the opposite rule for tube rows (JB: "Tube trains follow the platform sign") also dropped
// it on the line-only fallback, where a NAMED leg has no destination check: every train on the line then matched, in
// either direction, and a westbound District train became the LEAVE BY hero for a leg to Upminster whenever no board row
// matched strictly (short-workings, placeholder destinations, names the planner and TfL spell differently). The strict path
// still decides a named leg by destination, so the opposite rule is dropped for tube there only.

nonisolated(unsafe) private let iso = ISO8601DateFormatter()
private let base = iso.date(from: "2026-10-21T07:00:00Z")!
private func at(_ seconds: Double) -> String { iso.string(from: base.addingTimeInterval(seconds)) }

private func row(_ line: String, mode: String = "tube", direction: String, to destination: String, in seconds: Double = 300) -> Departure {
    Departure(line: line, mode: mode, platform: "1", direction: direction, destination: destination,
              expectedAt: at(seconds), scheduledAt: at(seconds), secondsToArrive: Int(seconds), operatorName: nil, status: nil)
}

// Barking -> Upminster on the District: about 9 km east; headings == ["eastbound"].
private let barkingToUpminster = [[51.5396, 0.0810], [51.5589, 0.2512]]

private func districtPlan() -> TripPlan {
    TripPlan(routes: [JourneyRoute(durationMinutes: 15, departureTime: at(300), arrivalTime: at(1200), legs: [
        JourneyLeg(label: "District", color: "#000", mode: "tube", from: "Barking", to: "Upminster", path: barkingToUpminster,
                   departureTime: at(300), lineName: "District", directions: ["Upminster"]),
    ], transferNote: "", fare: nil)])
}

@Suite("K44 review H1: the line-only fallback keeps the opposite rule for a named tube leg")
struct TubeLineOnlyNamedLegK44Tests {
    @Test func theFixtureReallyHeadsEast() {
        let leg = JourneyLeg(label: "District", color: "#000", mode: "tube", from: "A", to: "B", path: barkingToUpminster,
                             departureTime: at(0), lineName: "District", directions: ["Upminster"])
        #expect(TripPlan.headings(of: leg) == ["eastbound"])
    }

    @Test func aWrongWayTubeRowIsNotTakenOnTheLineOnlyFallbackOfANamedLeg() {
        #expect(districtPlan().route(for: row("District", direction: "Westbound", to: "Ealing Broadway"), lineOnly: true) == nil)
    }

    @Test func theRightWayTubeRowIsStillTakenOnTheLineOnlyFallback() {
        #expect(districtPlan().route(for: row("District", direction: "Eastbound", to: "Upminster"), lineOnly: true) != nil)
        #expect(districtPlan().route(for: row("District", direction: "Eastbound", to: "Ealing Broadway"), lineOnly: true) != nil, "line-only has no destination check")
    }

    @Test func theStrictPathStillFollowsTheSignForANamedLeg() {
        // K44 as decided: on the strict path the destination decides, whatever the sign says.
        #expect(districtPlan().route(for: row("District", direction: "Westbound", to: "Upminster")) != nil)
        #expect(districtPlan().route(for: row("District", direction: "Eastbound", to: "Ealing Broadway")) == nil)
    }

    @Test func aBoardOfOnlyAWrongWayRowAndAPlaceholderRowGivesNoHero() {
        let plan = districtPlan()
        let wrongWay = row("District", direction: "Westbound", to: "Ealing Broadway", in: 240)
        let placeholder = row("District", direction: "", to: "Check Front of Train", in: 360)
        let result = LeaveBy.rows(departures: [wrongWay, placeholder], plan: plan, hasDestination: true, walk: nil,
                                  earliest: nil, showAll: false, now: base)
        #expect(result.rows.allSatisfy { $0.route == nil }, "neither row is tied to the plan")
        #expect(result.unmatchedFallback)
        #expect(LeaveBy.heroRow(in: result.rows, hasDestination: true, plan: plan) == nil, "no LEAVE BY for a westbound train")
    }
}
