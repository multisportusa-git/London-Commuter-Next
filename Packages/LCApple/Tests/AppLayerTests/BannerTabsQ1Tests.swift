@testable import Presentation
@testable import Application
import Foundation
import Testing
import TestSupport

/// Q1 (JB, Future State PDF): the header banner's line and the tab ids.
@MainActor struct BannerTabsQ1Tests {
    @Test func bannerReadsDayDateAndPlaceInLondonTime() {
        // 12 Oct 2026 23:30 UTC is already Tuesday 13 October in London (BST).
        let late = Date(timeIntervalSince1970: 1_791_847_800)
        #expect(ChassisBanner.dayDate(late) == "Tuesday 13 October")
        let line = ChassisBanner.line(info: ChassisBannerInfo(place: "at home, Charlton"), now: late)
        #expect(line == "Tuesday 13 October · at home, Charlton")
        #expect(ChassisBanner.line(info: ChassisBannerInfo(), now: late) == "Tuesday 13 October")
    }

    @Test func newTabsHaveDistinctIDs() {
        let ids = [A11yID.tabStations, A11yID.tabBoard, A11yID.tabPlanner, A11yID.tabCommute, A11yID.tabSettings]
        #expect(Set(ids).count == 5)
    }

    @Test func plannerModePillsMapToBrokerTokens() {
        #expect(PlannerModes.param(for: []) == nil)
        #expect(PlannerModes.param(for: [.bus, .elizabethLine]) == "bus,elizabeth-line")
        #expect(PlannerModes.param(for: [.ferry]) == nil)
        #expect(PlannerModes.isUnplannable([.ferry, .cableCar]))
        #expect(!PlannerModes.isUnplannable([]))
        #expect(!PlannerModes.isUnplannable([.ferry, .tube]))
        #expect(PlannerModes.param(for: [.ferry, .tube]) == "tube")
    }

    @Test func plannerReadsAndClearsBothPrefillKeys() throws {
        let text = try SourceTree.read("CommuteRoutes.swift")
        for key in ["planner.prefillDestination", "planner.prefillStart"] {
            #expect(text.contains("\"\(key)\""), "\(key) is not read")
        }
        #expect(text.contains("removeObject(forKey: Self.prefillStartKey)") && text.contains("removeObject(forKey: Self.prefillKey)"))
        #expect(text.contains("await takePrefillStart()"), "takePrefillStart not called")
        #expect(text.contains("await takePrefill()"), "takePrefill not called")
        // FLOW-6: planner auto-runs search when both ends are prefilled
        #expect(text.contains("hadPrefill"), "prefill gate not captured before taking prefills")
        #expect(text.contains("if hadPrefill") && text.contains("search()"), "auto-run on prefill not wired")
    }
}
