import Foundation
import Testing
import TestSupport

// MARK: The screen draws and sends; the store decides

@Suite("Journey screen holds no tracking rule (11 Dec 2026)")
struct JourneyViewDrawsOnlyTests {
    @Test func theJourneyScreenAsksItsStore() throws {
        let view = try SourceTree.read("JourneyView.swift")
        let map = try SourceTree.read("JourneyTrackerMap.swift")
        #expect(view.contains("ambient.stores.journeyTracking("), "made once by ScreenStores")
        for decision in ["MotionDriver(", "stores.tracks", "recorder.log", "railEstimate", "qaTrainOffset", "RouteGeometry.build",
                         "RailTrack.isChords", "callChainage", ".distance(from:", "< 500", ".recorder"] {
            #expect(!view.contains(decision), "the view decides: \(decision)")
        }
        #expect(!map.contains("JourneyMotion") && !map.contains("clockOffset"), "the map steps the store's motion")
    }
}
