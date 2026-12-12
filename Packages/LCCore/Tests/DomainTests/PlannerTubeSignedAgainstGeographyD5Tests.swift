import Foundation
import Testing
@testable import Domain

// DG5 / lane D5, R257 + N-379-1 (JB 20 Oct "FIX NOW"). PR #379's R257 check refused a row whose compass word is not one
// of the leg's path headings, "across" as well as opposite. Tube platforms are signed by the line's convention, not by
// the leg's geography, so on a leg with no destination names the RIGHT train was refused too and the hero said NEXT ON
// YOUR PLAN: Piccadilly King's Cross -> Arnos Grove is signed "Eastbound" but its path runs north; District Wimbledon ->
// Earl's Court is signed "Eastbound" but runs north (review of #379, P2-1). A tube row's word was then judged only by the
// opposite rule; since K44 it is not judged at all on the strict path (the opposite rule stays on the line-only fallback of
// a named leg). The across rule stays for rows whose mode signs by geography. Wrong-branch (R253) and namesake (R255)
// trains stay refused.

nonisolated(unsafe) private let iso = ISO8601DateFormatter()
private let base = iso.date(from: "2026-10-20T07:00:00Z")!
private func at(_ seconds: Double) -> String { iso.string(from: base.addingTimeInterval(seconds)) }

private func row(_ line: String, mode: String = "tube", direction: String, to destination: String, via: String? = nil) -> Departure {
    var d = Departure(line: line, mode: mode, platform: "2", direction: direction, destination: destination,
                      expectedAt: at(300), scheduledAt: at(300), secondsToArrive: 300, operatorName: nil, status: nil)
    d.via = via
    return d
}

private func plan(_ line: String, mode: String = "tube", towards: [String]? = nil, path: [[Double]]) -> TripPlan {
    TripPlan(routes: [JourneyRoute(durationMinutes: 20, departureTime: at(300), arrivalTime: at(1500), legs: [
        JourneyLeg(label: line, color: "#000", mode: mode, from: "A", to: "B", path: path, departureTime: at(300),
                   lineName: line, directions: towards),
    ], transferNote: "", fare: nil)])
}

// King's Cross St. Pancras -> Arnos Grove: about 9.5 km north, 0.6 km west; headings == ["northbound"].
private let kingsCrossToArnosGrove = [[51.5308, -0.1240], [51.6164, -0.1334]]
// Wimbledon -> Earl's Court: about 7.8 km north, 0.9 km east; headings == ["northbound"].
private let wimbledonToEarlsCourt = [[51.4214, -0.2064], [51.4914, -0.1934]]

@Suite("D5: a tube row signed against the leg's geography is still the plan's train")
struct TubeSignedAgainstGeographyD5Tests {
    @Test func theFixturesReallyHeadNorth() {
        func leg(_ path: [[Double]]) -> [String] {
            TripPlan.headings(of: JourneyLeg(label: "x", color: "#000", mode: "tube", from: "A", to: "B", path: path,
                                             departureTime: at(0), lineName: "x", directions: nil))
        }
        #expect(leg(kingsCrossToArnosGrove) == ["northbound"])
        #expect(leg(wimbledonToEarlsCourt) == ["northbound"])
    }

    @Test func piccadillyEastboundSignOnANorthboundLegMatches() {
        let p = plan("Piccadilly", path: kingsCrossToArnosGrove)
        #expect(p.route(for: row("Piccadilly", direction: "Eastbound", to: "Cockfosters")) != nil)
    }

    @Test func districtEastboundSignOnANorthboundLegMatches() {
        let p = plan("District", path: wimbledonToEarlsCourt)
        #expect(p.route(for: row("District", direction: "Eastbound", to: "Upminster")) != nil)
    }

    @Test func lineOnlyFallbackAlsoKeepsTheRow() {
        let p = plan("Piccadilly", path: kingsCrossToArnosGrove)
        #expect(p.route(for: row("Piccadilly", direction: "Eastbound", to: "Cockfosters"), lineOnly: true) != nil)
    }

    // Negative controls: strictness that must survive the fix.
    // KNOWN LIMIT (K44, JB 21 Oct, option A "Tube trains follow the platform sign"): the opposite rule no longer
    // applies to a tube row on the strict path; a tube sign is the line's convention (the Circle's loop is signed
    // Eastbound on its west chord). This pins the accepted risk: an UNNAMED tube leg takes a wrong-way row on any tube
    // line. The ledger follow-up (place the row's destination) flips it to `== nil`. A named leg still decides by
    // destination (aNamedLegStillDecidesByDestinationWhateverTheSign).
    @Test func knownLimit_aTubeRowOppositeAnUnnamedLegFollowsItsSign() {
        // Hyde Park Corner -> Holborn: about 2.3 km east, 1.6 km north; headings == ["eastbound", "northbound"].
        let p = plan("Piccadilly", path: [[51.5027, -0.1527], [51.5174, -0.1200]])
        #expect(p.route(for: row("Piccadilly", direction: "Westbound", to: "Heathrow Terminal 5")) != nil)
        #expect(p.route(for: row("Piccadilly", direction: "Eastbound", to: "Cockfosters")) != nil)
    }

    // KNOWN LIMIT (review of #397, finding 1; follow-up in the ledger): on a tube leg perpendicular to its line's sign
    // axis, with no destination names, both signs are accepted now: the opposite rule has nothing to compare and the
    // across rule is skipped for tube (and since K44 the opposite rule is skipped for tube too). This pins today's
    // behaviour so the follow-up (place the row's destination and refuse one that heads away from the leg) flips it
    // to `== nil`, red first.
    @Test func knownLimit_aTubeLegAcrossItsSignAxisAcceptsTheWrongWayRow() {
        let p = plan("Piccadilly", path: kingsCrossToArnosGrove)
        #expect(p.route(for: row("Piccadilly", direction: "Westbound", to: "Heathrow Terminal 5")) != nil)
    }

    @Test func aGeographicModeStillRefusesAnAcrossRow() {
        let east = [[51.5000, -0.1000], [51.5000, -0.0500]]
        let p = plan("DLR", mode: "dlr", path: east)
        #expect(p.route(for: row("DLR", mode: "dlr", direction: "Northbound", to: "Bank")) == nil)
        #expect(p.route(for: row("DLR", mode: "dlr", direction: "Eastbound", to: "Beckton")) != nil)
    }

    @Test func aNamedLegStillDecidesByDestinationWhateverTheSign() {
        let p = plan("Piccadilly", towards: ["Cockfosters"], path: kingsCrossToArnosGrove)
        #expect(p.route(for: row("Piccadilly", direction: "Eastbound", to: "Cockfosters")) != nil)
        #expect(p.route(for: row("Piccadilly", direction: "Eastbound", to: "Heathrow Terminal 5")) == nil, "a name the planner did not list")
    }

    @Test func aNamesakeStaysRefusedOnATubeLeg() {
        // Earl's Court -> Wimbledon Park: about 6 km south. Wimbledon is not Wimbledon Park (R255).
        let p = plan("District", towards: ["Wimbledon Park"], path: [[51.4914, -0.1934], [51.4344, -0.1992]])
        #expect(p.route(for: row("District", direction: "Westbound", to: "Wimbledon")) == nil)
        #expect(p.route(for: row("District", direction: "Westbound", to: "Wimbledon Park")) != nil)
    }

    @Test func theOtherNorthernBranchStaysRefusedWithAnUnsignedLeg() {
        // Leg alights on the Bank branch (Old Street); a Charing Cross-branch row is not the plan's even though the
        // compass rule no longer speaks for tube rows.
        let p = TripPlan(routes: [JourneyRoute(durationMinutes: 10, departureTime: at(300), arrivalTime: at(900), legs: [
            JourneyLeg(label: "Northern", color: "#000", mode: "tube", from: "Kennington Underground Station",
                       to: "Old Street Underground Station", path: [[51.488, -0.106], [51.526, -0.087]],
                       departureTime: at(300), lineName: "Northern", directions: nil),
        ], transferNote: "", fare: nil)])
        #expect(p.route(for: row("Northern", direction: "Northbound", to: "Edgware", via: "Charing Cross")) == nil)
        #expect(p.route(for: row("Northern", direction: "Northbound", to: "High Barnet", via: "Bank")) != nil)
    }
}
