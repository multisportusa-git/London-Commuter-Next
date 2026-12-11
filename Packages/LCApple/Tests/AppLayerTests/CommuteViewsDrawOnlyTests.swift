import Foundation
import Testing
import TestSupport

// MARK: The Commute screens, the trip preview, the trip screen and the splash draw and send; the stores decide (11 Dec 2026)

@Suite("Commute screens hold no clock, schedule or launch decision (11 Dec 2026)")
struct CommuteViewsDrawOnlyTests {
    @Test func theChooserAndTheLegEditorAskTheirStores() throws {
        let routes = try SourceTree.read("CommuteRoutes.swift")
        #expect(routes.contains("ambient.stores.legLines()"), "the leg editor's lines are a store's")
        for decision in ["createdAt: ambient", "near: ambient.now()", "linesRunning", "stores.legs", "ambient.launch", "qaEditor",
                         "suggestions ="] {
            #expect(!routes.contains(decision), "the view decides: \(decision)")
        }
    }

    @Test func theTripScreenAndThePreviewReadNoClockAndRunNoLoop() throws {
        let trip = try SourceTree.read("WiredTripScreen.swift")
        for decision in ["Task.sleep", ".seconds(60)", "while !Task.isCancelled", "notices.load("] {
            #expect(!trip.contains(decision), "the trip screen decides: \(decision)")
        }
        let preview = try SourceTree.read("TripPreviewScreen.swift")
        for decision in ["Date()", "nowModel(", "now()"] {
            #expect(!preview.contains(decision), "the preview decides: \(decision)")
        }
        let tab = try SourceTree.read("CommuteTab.swift")
        #expect(tab.contains("ambient.stores.tripPreview("), "the preview's model is the store's")
    }

    @Test func theSplashReadsNoLaunchArgument() throws {
        let splash = try SourceTree.read("SplashScreenView.swift")
        for decision in ["ambient.launch", "qaSplashAt", "Double(raw)"] {
            #expect(!splash.contains(decision), "the splash decides: \(decision)")
        }
    }
}
