import Foundation
import Testing
@testable import Domain

// Change 152 (R91, P2), found by the independent review of Change 150. `TripPlan.route(for:lineOnly:)` is the fallback
// the board uses when no departure matches the plan strictly. For buses it already refused a plan with direction data
// (Change 96). For National Rail it did not: a train carries no `direction`, and the terminus "heads away" check ran
// only when the PLAN had no direction data. So at a change station (Woolwich Dockyard, Southeastern westbound to
// Charlton) a Dartford-bound train could be matched by line alone and shown as the connection or the Leave-by hero.

nonisolated(unsafe) private let iso = ISO8601DateFormatter()
/// 15 Oct 2026 17:30 London (16:30 UTC).
private let base = iso.date(from: "2026-10-15T16:30:00Z")!
private func at(_ seconds: Double) -> String { iso.string(from: base.addingTimeInterval(seconds)) }

private func train(to destination: String, in seconds: Double = 600) -> Departure {
    Departure(line: "Southeastern", mode: "national-rail", platform: "2", direction: "", destination: destination,
              expectedAt: at(seconds), scheduledAt: at(seconds), secondsToArrive: Int(seconds), operatorName: nil, status: nil)
}

private func bus(_ line: String, to destination: String) -> Departure {
    Departure(line: line, mode: "bus", platform: "L", direction: "", destination: destination,
              expectedAt: at(600), scheduledAt: at(600), secondsToArrive: 600, operatorName: nil, status: nil)
}

/// Woolwich Dockyard (51.4960, 0.0520) west-south-west to Charlton (51.4866, 0.0314) on Southeastern.
private func southeasternWestbound(directions: [String]?, rail: RailFacts = RailFacts()) -> TripPlan {
    TripPlan(routes: [JourneyRoute(durationMinutes: 6, departureTime: at(600), arrivalTime: at(960), legs: [
        JourneyLeg(label: "Southeastern", color: "#000", mode: "national-rail", from: "Woolwich Dockyard", to: "Charlton",
                   path: [[51.4960, 0.0520], [51.4866, 0.0314]], departureTime: at(600), lineName: "Southeastern",
                   directions: directions),
    ], transferNote: "", fare: nil)], rail: rail)
}

private func busPlan(directions: [String]?, rail: RailFacts = RailFacts()) -> TripPlan {
    TripPlan(routes: [JourneyRoute(durationMinutes: 20, departureTime: at(600), arrivalTime: at(1800), legs: [
        JourneyLeg(label: "486", color: "#DC241F", mode: "bus", from: "Nadine Street", to: "North Greenwich",
                   path: [[51.4887, 0.0304], [51.5005, 0.0045]], departureTime: at(600), lineName: "486",
                   directions: directions),
    ], transferNote: "", fare: nil)], rail: rail)
}

/// Where the Southeastern termini are, as `LeaveByModel` would have geocoded them.
private let termini: [String: Coordinate] = [
    "Dartford": Coordinate(latitude: 51.4467, longitude: 0.2188),
    "Gravesend": Coordinate(latitude: 51.4412, longitude: 0.3665),
    "London Bridge": Coordinate(latitude: 51.5052, longitude: -0.0860),
    "London Cannon Street": Coordinate(latitude: 51.5113, longitude: -0.0904),
    "London Charing Cross": Coordinate(latitude: 51.5080, longitude: -0.1247),
]

private func withTermini(_ body: (RailFacts) -> Void) {
    body(RailFacts(termini: Dictionary(uniqueKeysWithValues: termini.map { (TripPlan.placeKey($0.key), $0.value) })))
}

extension TripPlanning {
@Suite("Rail line-only fallback never matches a wrong-way train (R91, Change 152)")
struct RailLineOnlyDirectionTests {
    @Test func aDartfordTrainIsNeverMatchedByLineOnly() {
        withTermini { rail in
            let plan = southeasternWestbound(directions: ["London Cannon Street"], rail: rail)
            for destination in ["Dartford", "Gravesend"] {
                let wrongWay = train(to: destination)
                #expect(plan.route(for: wrongWay) == nil, "strict: \(destination) is not the plan's destination")
                #expect(plan.route(for: wrongWay, lineOnly: true) == nil,
                        "line-only: \(destination) heads east, away from Charlton")
            }
        }
    }

    @Test func theHeroFallsBackToThePlanAndNeverOffersTheDartfordTrain() {
        withTermini { rail in
            let plan = southeasternWestbound(directions: ["London Cannon Street"], rail: rail)
            let result = LeaveBy.rows(departures: [train(to: "Dartford")], plan: plan, hasDestination: true,
                                      walk: WalkEstimate(seconds: 120, metres: 150, routed: true), earliest: nil,
                                      showAll: false, now: base)
            #expect(result.unmatchedFallback, "nothing on the board is the plan's train")
            #expect(result.rows.allSatisfy { $0.route == nil })
            #expect(LeaveBy.heroRow(in: result.rows, hasDestination: true, plan: plan) == nil)
            guard case .planned(let line, let when) = LeaveBy.fallback(rows: result.rows, plan: plan, hasDestination: true, now: base) else {
                Issue.record("expected NEXT ON YOUR PLAN, not the Dartford train")
                return
            }
            #expect(line == "Southeastern")
            #expect(when == plan.routes[0].plannedBoarding)
        }
    }

    @Test func aWestboundTrainAtThePlannedTimeMatchesWhateverItsName() {
        // Change 194 (R193): National Rail never matches by name or by line alone. The planner named Cannon Street; the
        // London Bridge and Charing Cross trains at the planned minute head the right way, so they are the planned train
        // whether or not the board names the planner's terminus; the Dartford train heads away.
        withTermini { rail in
            let plan = southeasternWestbound(directions: ["London Cannon Street"], rail: rail)
            for destination in ["London Bridge", "London Charing Cross", "London Cannon Street"] {
                #expect(plan.route(for: train(to: destination)) != nil, "\(destination) at the planned time, the right way")
                #expect(plan.route(for: train(to: destination), lineOnly: true) != nil)
            }
            #expect(plan.route(for: train(to: "Dartford")) == nil)
            #expect(plan.route(for: train(to: "Dartford"), lineOnly: true) == nil)
            let result = LeaveBy.rows(departures: [train(to: "Dartford"), train(to: "London Bridge")], plan: plan,
                                      hasDestination: true, walk: nil, earliest: nil, showAll: false, now: base)
            #expect(!result.unmatchedFallback)
            #expect(result.rows.compactMap { $0.route }.count == 1, "only the London Bridge train is tied to the trip")
        }
    }

    @Test func aTerminusWeCannotPlaceIsRefusedByLineOnly() {
        // The terminus lookup is async, capped at 8 names and not retried, so until it lands (or for good, if it fails)
        // a Dartford train's way is unknown. Nothing says it is the way to Charlton, so it is refused and the hero says
        // NEXT ON YOUR PLAN (the honest fallback; R91 review). Change 194 (R193): with nothing placed, not even the
        // planner's own terminus name is taken on its own.
        let plan = southeasternWestbound(directions: ["London Cannon Street"])
        #expect(plan.rail.termini[TripPlan.placeKey("Dartford")] == nil)
        #expect(plan.route(for: train(to: "Dartford"), lineOnly: true) == nil)
        #expect(plan.route(for: train(to: "London Bridge"), lineOnly: true) == nil, "unplaced, even the right way is not guessed")
        #expect(plan.route(for: train(to: "London Cannon Street")) == nil, "no board, nothing placed: refused, not matched by name")
        let result = LeaveBy.rows(departures: [train(to: "Dartford")], plan: plan, hasDestination: true, walk: nil,
                                  earliest: nil, showAll: false, now: base)
        #expect(result.unmatchedFallback && LeaveBy.heroRow(in: result.rows, hasDestination: true, plan: plan) == nil)
        guard case .planned(let line, _) = LeaveBy.fallback(rows: result.rows, plan: plan, hasDestination: true, now: base) else {
            Issue.record("expected NEXT ON YOUR PLAN while the terminus is unplaced")
            return
        }
        #expect(line == "Southeastern")
    }

    @Test func aTrainWithItsOwnDirectionNeedsNoCoordinates() {
        // A departure that carries a direction (not National Rail) is judged by it, not by a terminus lookup.
        let plan = southeasternWestbound(directions: ["London Cannon Street"])
        var westbound = train(to: "London Bridge")
        westbound = Departure(line: westbound.line, mode: westbound.mode, platform: westbound.platform, direction: "westbound",
                              destination: westbound.destination, expectedAt: westbound.expectedAt, scheduledAt: westbound.scheduledAt,
                              secondsToArrive: westbound.secondsToArrive, operatorName: nil, status: nil)
        #expect(plan.route(for: westbound, lineOnly: true) != nil)
    }

    @Test func busBehaviourIsUnchanged() {
        let plan = busPlan(directions: ["North Greenwich Station"])
        #expect(plan.route(for: bus("486", to: "North Greenwich")) != nil, "strict match")
        #expect(plan.route(for: bus("486", to: "Bexleyheath, Town Centre")) == nil)
        #expect(plan.route(for: bus("486", to: "Bexleyheath, Town Centre"), lineOnly: true) == nil,
                "a bus's other end is the other way (Change 96)")
        // A bus with no direction data in its plan: matched by line, as before.
        #expect(busPlan(directions: nil).route(for: bus("486", to: "Bexleyheath, Town Centre")) != nil)
    }

    @Test func aPlanWithNoDirectionDataStillNeedsTheTrainsWay() {
        let plan = southeasternWestbound(directions: nil)
        withTermini { rail in
            let plan = southeasternWestbound(directions: nil, rail: rail)
            #expect(plan.route(for: train(to: "Dartford")) == nil, "the terminus check still refuses the wrong way")
            #expect(plan.route(for: train(to: "London Bridge")) != nil)
            #expect(plan.route(for: train(to: "London Bridge"), lineOnly: true) != nil)
        }
        // Change 194 (R193): an unplaceable terminus is no longer matched by line alone.
        #expect(plan.route(for: train(to: "Dartford")) == nil)
    }
}
}
