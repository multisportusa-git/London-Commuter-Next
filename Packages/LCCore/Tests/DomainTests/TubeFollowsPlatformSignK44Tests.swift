import Foundation
import Testing
@testable import Domain

// K44-CIRCLE-DIR (JB decision round 5, 21 Oct, option A: "Tube trains follow the platform sign"). The Circle Aldgate ->
// St James's Park (the open chord west) is signed "Eastbound" on the platform, because the Circle is a loop and the sign
// follows the line's convention, not the leg's geography. `TripPlan.route(for:)` refused that row as "opposite" the leg's
// worked-out heading (westbound), so the right train was never the plan's and the hero said NEXT ON YOUR PLAN. A tube
// row is now judged by its destination (a named leg) or its line (an unnamed one), never by the compass word. Modes that
// are signed by geography (DLR, tram) keep the opposite rule. The official sign is drawn alone (CLAUDE.md direction rule).

nonisolated(unsafe) private let iso = ISO8601DateFormatter()
private let base = iso.date(from: "2026-10-21T07:00:00Z")!
private func at(_ seconds: Double) -> String { iso.string(from: base.addingTimeInterval(seconds)) }

private func row(_ line: String, mode: String = "tube", direction: String, to destination: String) -> Departure {
    Departure(line: line, mode: mode, platform: "1", direction: direction, destination: destination,
              expectedAt: at(300), scheduledAt: at(300), secondsToArrive: 300, operatorName: nil, status: nil)
}

private func plan(_ line: String, mode: String = "tube", towards: [String]? = nil, path: [[Double]]) -> TripPlan {
    TripPlan(routes: [JourneyRoute(durationMinutes: 12, departureTime: at(300), arrivalTime: at(1020), legs: [
        JourneyLeg(label: line, color: "#000", mode: mode, from: "A", to: "B", path: path, departureTime: at(300),
                   lineName: line, directions: towards),
    ], transferNote: "", fare: nil)])
}

// Aldgate -> St James's Park: about 4 km west, 1.7 km south; headings == ["westbound"].
private let aldgateToStJamesPark = [[51.5143, -0.0755], [51.4994, -0.1335]]
// Hyde Park Corner -> Holborn: about 2.3 km east, 1.6 km north; headings == ["eastbound", "northbound"].
private let hydeParkCornerToHolborn = [[51.5027, -0.1527], [51.5174, -0.1200]]

@Suite("K44: a tube row follows its platform sign, whatever the leg's geography")
struct TubeFollowsPlatformSignK44Tests {
    @Test func theFixtureReallyHeadsWest() {
        let leg = JourneyLeg(label: "Circle", color: "#000", mode: "tube", from: "A", to: "B", path: aldgateToStJamesPark,
                             departureTime: at(0), lineName: "Circle", directions: nil)
        #expect(TripPlan.headings(of: leg) == ["westbound"])
    }

    @Test func theCircleEastboundSignOnAWestChordIsThePlansTrain() {
        let p = plan("Circle", path: aldgateToStJamesPark)
        #expect(p.route(for: row("Circle", direction: "Eastbound", to: "Hammersmith (H&C Line)")) != nil)
    }

    @Test func theLineOnlyFallbackKeepsTheCircleRowToo() {
        let p = plan("Circle", path: aldgateToStJamesPark)
        #expect(p.route(for: row("Circle", direction: "Eastbound", to: "Hammersmith (H&C Line)"), lineOnly: true) != nil)
    }

    @Test func theCircleWestboundSignOnTheSameChordStillMatches() {
        let p = plan("Circle", path: aldgateToStJamesPark)
        #expect(p.route(for: row("Circle", direction: "Westbound", to: "Edgware Road (Circle Line)")) != nil)
    }

    // KNOWN LIMIT: pins the accepted risk (an unnamed tube leg takes a wrong-way row on any tube line); see the D5 suite.
    @Test func knownLimit_anyTubeRowOppositeAnUnnamedLegFollowsItsSign() {
        let p = plan("Piccadilly", path: hydeParkCornerToHolborn)
        #expect(p.route(for: row("Piccadilly", direction: "Westbound", to: "Heathrow Terminal 5")) != nil)
        #expect(p.route(for: row("Piccadilly", direction: "Eastbound", to: "Cockfosters")) != nil)
    }

    // Negative controls: strictness that must survive the change.
    @Test func aNamedTubeLegStillDecidesByDestination() {
        let p = plan("Circle", towards: ["Edgware Road (Circle Line)"], path: aldgateToStJamesPark)
        #expect(p.route(for: row("Circle", direction: "Eastbound", to: "Hammersmith (H&C Line)")) == nil, "a name the planner did not list")
        #expect(p.route(for: row("Circle", direction: "Eastbound", to: "Edgware Road (Circle Line)")) != nil)
    }

    @Test func aGeographicModeStillRefusesTheOppositeRow() {
        let east = [[51.5000, -0.1000], [51.5000, -0.0500]]
        let p = plan("DLR", mode: "dlr", path: east)
        #expect(p.route(for: row("DLR", mode: "dlr", direction: "Westbound", to: "Bank")) == nil)
        #expect(p.route(for: row("DLR", mode: "dlr", direction: "Eastbound", to: "Beckton")) != nil)
    }

    @Test func aTubeRowOfAnotherLineIsStillNotThePlans() {
        let p = plan("Circle", path: aldgateToStJamesPark)
        #expect(p.route(for: row("District", direction: "Eastbound", to: "Upminster")) == nil)
    }

    @Test func theSignIsDrawnAloneNotBesideTheWorkedOutHeading() {
        // The broker's heading for the chord is west; the platform sign says Eastbound: the sign is kept as printed and
        // the heading is kept for tracking only (CLAUDE.md: an official sign is shown ALONE).
        let label = DirectionLabel.board(direction: nil, estimate: nil,
                                         label: BoardDirectionLabelWire(sign: "Eastbound", heading: "W", headingBasis: "destination"))
        #expect(label?.sign == "Eastbound")
        #expect(label?.heading == .w)
    }
}
