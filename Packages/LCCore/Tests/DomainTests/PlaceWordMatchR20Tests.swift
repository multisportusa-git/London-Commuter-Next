import Foundation
import Testing
@testable import Domain

// Change 186 (ledger R20, P1, 14 Oct app audit). `TripPlan.placeKey` drops "london", so "London Bridge" becomes "bridge",
// and `TripPlan.route(for:)` matched the planner's destination by plain substring: "tonbridge" contains "bridge". A
// National Rail train has no direction of its own, so nothing else stopped it: on a trip towards London Bridge the
// Commute hero and Leave-by rows could offer a Tonbridge train (the other way) as the rider's train. Place names now match
// by whole words, as the trip engine's `RunMatcher.words` already did.

nonisolated(unsafe) private let iso = ISO8601DateFormatter()
/// 16 Oct 2026 08:00 London (07:00 UTC).
private let base = iso.date(from: "2026-10-16T07:00:00Z")!
private func at(_ seconds: Double) -> String { iso.string(from: base.addingTimeInterval(seconds)) }

/// A row with no direction of its own whose name is matched to the planner's (the whole-word rule). Change 194 (R193):
/// National Rail rows are matched by time, never by name, so these name tests use a London Overground row;
/// `nationalRail(to:)` is the National Rail row.
private func train(to destination: String, in seconds: Double = 600) -> Departure {
    Departure(line: "Southeastern", mode: "overground", platform: "3", direction: "", destination: destination,
              expectedAt: at(seconds), scheduledAt: at(seconds), secondsToArrive: Int(seconds), operatorName: nil, status: nil)
}

/// Hither Green (51.4520, -0.0009) north-west to London Bridge (51.5052, -0.0860) on Southeastern; the planner names
/// the train's terminus in `directions`.
private func southeasternTowards(_ directions: [String]) -> TripPlan {
    TripPlan(routes: [JourneyRoute(durationMinutes: 12, departureTime: at(600), arrivalTime: at(1320), legs: [
        JourneyLeg(label: "Southeastern", color: "#000", mode: "national-rail", from: "Hither Green", to: "London Bridge",
                   path: [[51.4520, -0.0009], [51.5052, -0.0860]], departureTime: at(600), lineName: "Southeastern",
                   directions: directions),
    ], transferNote: "", fare: nil)])
}

private func nationalRail(to destination: String, in seconds: Double = 600) -> Departure {
    Departure(line: "Southeastern", mode: "national-rail", platform: "3", direction: "", destination: destination,
              expectedAt: at(seconds), scheduledAt: at(seconds), secondsToArrive: Int(seconds), operatorName: nil, status: nil)
}

/// Where the termini are, as `LeaveByModel` would have geocoded them (shared static state: serialized suite).
private let termini: [String: Coordinate] = [
    "Tonbridge": Coordinate(latitude: 51.1912, longitude: 0.2710),
    "London Bridge": Coordinate(latitude: 51.5052, longitude: -0.0860),
]

private func withTermini(_ body: () -> Void) {
    for (name, c) in termini { TripPlan.terminusCoordinates[TripPlan.placeKey(name)] = c }
    defer { for name in termini.keys { TripPlan.terminusCoordinates[TripPlan.placeKey(name)] = nil } }
    body()
}

extension TripPlanning {
@Suite("Place names match by whole words: Tonbridge is not London Bridge (R20, Change 186)")
struct PlaceWordMatchR20Tests {
    @Test func aTonbridgeTrainIsNotTheTrainToLondonBridge() {
        let plan = southeasternTowards(["London Bridge"])
        #expect(plan.route(for: train(to: "Tonbridge")) == nil, "\"tonbridge\" is not the word \"bridge\"")
        #expect(plan.route(for: train(to: "London Bridge")) != nil, "the right train still matches")
    }

    /// Change 194 (R193): a National Rail Tonbridge train at the planned London Bridge minute is refused by the way it
    /// runs (its end placed), whatever its name; the London Bridge train at that minute is taken.
    @Test func aNationalRailTonbridgeTrainAtThePlannedTimeIsRefusedByItsWay() {
        let plan = southeasternTowards(["London Bridge"])
        withTermini {
            #expect(plan.route(for: nationalRail(to: "Tonbridge")) == nil)
            #expect(plan.route(for: nationalRail(to: "London Bridge")) != nil)
        }
    }

    @Test func aLondonBridgeTrainIsNotTheTrainToTonbridge() {
        // The other way round: the planner names Tonbridge, the board has a London Bridge train.
        let plan = southeasternTowards(["Tonbridge"])
        #expect(plan.route(for: train(to: "London Bridge")) == nil)
        #expect(plan.route(for: train(to: "Tonbridge")) != nil)
    }

    @Test func theLeaveByHeroNeverOffersTheTonbridgeTrain() {
        let plan = southeasternTowards(["London Bridge"])
        withTermini {
            let result = LeaveBy.rows(departures: [train(to: "Tonbridge", in: 300), train(to: "London Bridge", in: 900)],
                                      plan: plan, hasDestination: true,
                                      walk: WalkEstimate(seconds: 120, metres: 150, routed: true), earliest: nil,
                                      showAll: false, now: base)
            #expect(!result.unmatchedFallback)
            #expect(result.rows.filter { $0.route != nil }.map(\.departure.destination) == ["London Bridge"],
                    "only the London Bridge train is tied to the trip")
            let hero = LeaveBy.heroRow(in: result.rows, hasDestination: true, plan: plan)
            #expect(hero?.departure.destination == "London Bridge", "the hero is the London Bridge train, not the earlier Tonbridge one")
        }
    }

    @Test func withOnlyTheTonbridgeTrainTheHeroSaysTheNextOnThePlan() {
        let plan = southeasternTowards(["London Bridge"])
        withTermini {
            let result = LeaveBy.rows(departures: [train(to: "Tonbridge")], plan: plan, hasDestination: true,
                                      walk: WalkEstimate(seconds: 120, metres: 150, routed: true), earliest: nil,
                                      showAll: false, now: base)
            #expect(result.unmatchedFallback, "nothing on the board is the plan's train")
            #expect(result.rows.allSatisfy { $0.route == nil })
            #expect(LeaveBy.heroRow(in: result.rows, hasDestination: true, plan: plan) == nil)
            guard case .planned(let line, _) = LeaveBy.fallback(rows: result.rows, plan: plan, hasDestination: true, now: base) else {
                Issue.record("expected NEXT ON YOUR PLAN, not the Tonbridge train")
                return
            }
            #expect(line == "Southeastern")
        }
    }

    @Test func wholeNamesInsideLongerOnesStillMatch() {
        // What the substring rule was for, kept: a terminus named inside a longer destination, and spelling variants.
        #expect(southeasternTowards(["Cannon Street"]).route(for: train(to: "London Cannon Street")) != nil)
        #expect(southeasternTowards(["London Cannon Street"]).route(for: train(to: "Cannon St")) != nil)
        #expect(southeasternTowards(["North Greenwich"]).route(for: train(to: "Blackheath Village or North Greenwich")) != nil)
        #expect(southeasternTowards(["Blackheath Village or North Greenwich"]).route(for: train(to: "North Greenwich")) != nil)
        #expect(southeasternTowards(["Dartford"]).route(for: train(to: "Gravesend / Dartford")) != nil, "a slash separates names")
        #expect(southeasternTowards(["Harrow on the Hill"]).route(for: train(to: "Harrow-on-the-Hill")) != nil, "a hyphen separates words")
    }

    @Test func partWordsNeverMatch() {
        #expect(!TripPlan.placeWords("tonbridge", contain: "bridge"))
        #expect(!TripPlan.placeWords("bridge", contain: "tonbridge"))
        #expect(!TripPlan.placeWords("stratford international", contain: "stratford intern"))
        #expect(!TripPlan.placeWords("anything", contain: ""), "an empty name matches nothing")
        #expect(TripPlan.placeWords("blackheath village or north greenwich", contain: "north greenwich"))
        #expect(TripPlan.placeWords("gravesend / dartford", contain: "dartford"))
    }

    @Test func aTrainWithNoDestinationIsNotThePlansTrain() {
        // Characterisation (passed on the old rule too): an empty destination says nothing about where the train goes,
        // so it is never "your train" by name.
        #expect(southeasternTowards(["London Bridge"]).route(for: train(to: "")) == nil)
    }

    @Test func aKewBridgeTrainIsNotTheTrainToLondonBridge() {
        // Review of #245: "London Bridge" keyed as "bridge" is a whole word of "kew bridge". A name that dropping
        // "london" leaves as one word keeps "london" when it is matched inside another name.
        #expect(southeasternTowards(["London Bridge"]).route(for: train(to: "Kew Bridge")) == nil)
        #expect(southeasternTowards(["Kew Bridge"]).route(for: train(to: "London Bridge")) == nil)
        #expect(southeasternTowards(["London Bridge"]).route(for: train(to: "London Bridge")) != nil)
        #expect(southeasternTowards(["London Bridge"]).route(for: train(to: "London Bridge (Platform 5)")) != nil)
        // Equal keys still match: "London Victoria" and "Victoria" are one place.
        #expect(southeasternTowards(["London Victoria"]).route(for: train(to: "Victoria")) != nil)
        // Delta review of #245: "london" is kept on BOTH sides for containment, so a longer form of the same place
        // still matches (main matched these; a per-name rule broke them).
        #expect(southeasternTowards(["London Bridge Bus Station"]).route(for: train(to: "London Bridge")) != nil)
        #expect(southeasternTowards(["London Bridge"]).route(for: train(to: "London Bridge Bus Station")) != nil)
        #expect(southeasternTowards(["London Bridge, Tooley Street"]).route(for: train(to: "London Bridge")) != nil)
        #expect(southeasternTowards(["London Bridge"]).route(for: train(to: "London Bridge, Tooley Street")) != nil)
        #expect(southeasternTowards(["Paddington"]).route(for: train(to: "London Paddington")) != nil)
        // A bare "London" names no one place.
        #expect(southeasternTowards(["London Bridge"]).route(for: train(to: "London")) == nil)
        // Two words left after dropping "london": containment as before.
        #expect(southeasternTowards(["Cannon Street"]).route(for: train(to: "London Cannon Street")) != nil)
    }

    @Test func placeKeysFromRealNames() {
        // Characterisation of `placeWords` on `placeKey` output (review of #245).
        let k = TripPlan.placeKey
        #expect(TripPlan.placeWords(k("St Pancras International"), contain: k("St. Pancras")))
        #expect(!TripPlan.placeWords(k("Abbey Wood"), contain: k("Abbey Road")))
        #expect(!TripPlan.placeWords(k("Abbey Road"), contain: k("Abbey Wood")))
        #expect(TripPlan.placeWords(k("King's Cross St. Pancras"), contain: k("King’s Cross")), "either apostrophe")
        #expect(TripPlan.placeWords(k("King’s Cross St. Pancras"), contain: k("King's Cross")), "either apostrophe")
    }
}
}
