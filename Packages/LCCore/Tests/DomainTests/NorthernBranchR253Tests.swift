import Foundation
import Testing
@testable import Domain

// R253 (P1, 16 Oct audit M1-2): a Northern line train to Edgware via Bank and one via Charing Cross carry the same
// destination ("Edgware Underground Station"); only TfL's towards ("Edgware via CX") separates them. The plan's
// `directions` are termini, so both branches matched a Kennington -> Bank leg, and the hero, "YOUR CONNECTION" and Track
// could offer a Charing Cross train as the rider's. The broker now sends a tube row's branch as `via`; a row whose branch
// is the one the plan's leg does not ride is not the plan's train.

nonisolated(unsafe) private let iso = ISO8601DateFormatter()
private let base = iso.date(from: "2026-10-16T07:00:00Z")!
private func at(_ seconds: Double) -> String { iso.string(from: base.addingTimeInterval(seconds)) }

private func northern(via: String?, platform: String = "1", in seconds: Double = 300) -> Departure {
    var d = Departure(line: "Northern", mode: "tube", platform: platform, direction: "Northbound",
                      destination: "Edgware Underground Station", expectedAt: at(seconds), scheduledAt: at(seconds),
                      secondsToArrive: Int(seconds), operatorName: nil, status: nil)
    d.via = via
    return d
}

/// Kennington north on the Northern line to `to`, calling at `stops` (the planner's intermediate stops).
private func plan(to: String, stops: [String]) -> TripPlan {
    TripPlan(routes: [JourneyRoute(durationMinutes: 10, departureTime: at(300), arrivalTime: at(900), legs: [
        JourneyLeg(label: "Northern", color: "#000", mode: "tube", from: "Kennington Underground Station", to: to,
                   departureTime: at(300), lineName: "Northern",
                   directions: ["Edgware Underground Station", "High Barnet Underground Station"], stops: stops),
    ], transferNote: "", fare: nil)])
}

private let toBank = plan(to: "Bank Underground Station",
                          stops: ["Elephant & Castle Underground Station", "Borough Underground Station",
                                  "London Bridge Underground Station", "Bank Underground Station"])
private let toCharingCross = plan(to: "Charing Cross Underground Station",
                                  stops: ["Waterloo Underground Station", "Embankment Underground Station",
                                          "Charing Cross Underground Station"])

extension TripPlanning {
@Suite("Northern line: a train on the other branch is not the plan's (R253)")
struct NorthernBranchR253Tests {
    @Test func aCharingCrossTrainIsNotTheTrainToBank() {
        #expect(toBank.route(for: northern(via: "Charing Cross", platform: "2")) == nil, "the other branch")
        #expect(toBank.route(for: northern(via: "Charing Cross", platform: "2"), lineOnly: true) == nil,
                "nor by the line-only fallback")
        #expect(toBank.route(for: northern(via: "Bank")) != nil, "the Bank branch still matches")
    }

    @Test func aBankTrainIsNotTheTrainToCharingCross() {
        #expect(toCharingCross.route(for: northern(via: "Bank")) == nil)
        #expect(toCharingCross.route(for: northern(via: "Charing Cross")) != nil)
    }

    /// Where the leg rides neither branch station (Camden Town -> Euston: both branches call), or the row names no
    /// branch (an older broker), nothing changes.
    @Test func noBranchToTellIsNoChange() {
        let euston = plan(to: "Euston Underground Station", stops: ["Euston Underground Station"])
        #expect(euston.route(for: northern(via: "Bank")) != nil)
        #expect(euston.route(for: northern(via: "Charing Cross")) != nil)
        #expect(toBank.route(for: northern(via: nil)) != nil)
        #expect(toBank.route(for: northern(via: "")) != nil)
    }

    /// Review: the planner lists every call after boarding. Kennington -> Euston via Bank calls at the Bank branch's own
    /// stations, but a Charing Cross train reaches Euston too: only where the leg alights decides.
    @Test func aLegBothBranchesReachTakesEitherTrain() {
        let euston = plan(to: "Euston Underground Station",
                          stops: ["Elephant & Castle Underground Station", "Borough Underground Station",
                                  "London Bridge Underground Station", "Bank Underground Station",
                                  "Moorgate Underground Station", "Old Street Underground Station", "Angel Underground Station",
                                  "King's Cross St. Pancras Underground Station", "Euston Underground Station"])
        #expect(euston.route(for: northern(via: "Charing Cross")) != nil)
        #expect(euston.route(for: northern(via: "Bank")) != nil)
        let kx = plan(to: "King's Cross St. Pancras Underground Station", stops: ["Bank Underground Station"])
        #expect(kx.route(for: northern(via: "Charing Cross")) == nil, "King's Cross is on the Bank branch only")
    }

    /// Review: only the Northern line's branches are known; another line's "via" changes nothing.
    @Test func anotherLinesViaChangesNothing() {
        #expect(!TripPlan.ridesOtherBranch(line: "Central", via: "Charing Cross", path: ["Bank Underground Station"]))
        #expect(TripPlan.ridesOtherBranch(line: "Northern", via: "Charing Cross", path: ["Bank Underground Station"]))
    }

    @Test func viaIsDecodedAndOptional() throws {
        let row = #"{"line":"Northern","mode":"tube","platform":"2","direction":"Northbound","destination":"Edgware","#
            + #""expectedAt":"2026-10-16T07:05:00Z","secondsToArrive":300,"via":"Charing Cross"}"#
        #expect(try JSONDecoder().decode(Departure.self, from: Data(row.utf8)).via == "Charing Cross")
        let old = #"{"line":"Northern","mode":"tube","platform":"2","destination":"Edgware","#
            + #""expectedAt":"2026-10-16T07:05:00Z","secondsToArrive":300}"#
        #expect(try JSONDecoder().decode(Departure.self, from: Data(old.utf8)).via == nil, "an older broker")
    }
}
}
