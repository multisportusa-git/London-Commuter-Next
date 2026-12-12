@testable import Domain
@testable import Application
@testable import Presentation
@testable import LookFeature
@testable import Composition
import Foundation
import Testing

// R253 on the new trip engine: `RunMatcher.goesTheLegsWay` matched a Northern line row by destination ("Edgware") or
// sign word, so a train via Charing Cross was taken as the run for a leg that alights at Bank. The engine's leg knows
// only where it alights; that is enough when the alighting station is on one branch.
@Suite("Trip engine: a Northern train on the other branch is not the leg's run (R253)")
struct TripNorthernBranchR253Tests {
    private func row(via: String?) -> Departure {
        var d = Departure(line: "Northern", mode: "tube", platform: "1", direction: "Northbound",
                          destination: "Edgware Underground Station", expectedAt: "2026-10-16T07:05:00Z",
                          scheduledAt: "2026-10-16T07:05:00Z", secondsToArrive: 300, operatorName: nil, status: nil)
        d.via = via
        return d
    }

    private func leg(alight: String) -> TripPlanLeg {
        TripPlanLeg(id: "n", mode: .tube, line: LineRef(id: "northern", name: "Northern"),
                    board: StopRef(id: "940GZZLUKNG", name: "Kennington"), alight: StopRef(id: "x", name: alight),
                    towards: "Edgware")
    }

    @Test func aCharingCrossTrainIsNotTheRunToBank() {
        #expect(!RunMatcher.goesTheLegsWay(row(via: "Charing Cross"), leg: leg(alight: "Bank Underground Station")))
        #expect(RunMatcher.goesTheLegsWay(row(via: "Bank"), leg: leg(alight: "Bank Underground Station")))
        #expect(!RunMatcher.goesTheLegsWay(row(via: "Bank"), leg: leg(alight: "Leicester Square Underground Station")))
    }

    @Test func noBranchToTellIsNoChange() {
        #expect(RunMatcher.goesTheLegsWay(row(via: "Charing Cross"), leg: leg(alight: "Euston Underground Station")))
        #expect(RunMatcher.goesTheLegsWay(row(via: nil), leg: leg(alight: "Bank Underground Station")))
    }
}
