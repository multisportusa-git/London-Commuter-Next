import Foundation
import Testing
import TestSupport

// KO / P1-B-2: the app target is not importable here, so the bridge from Choose journey to the pin is checked in the
// source (the repo's #filePath rule): the pick's start time reaches the pin, and the pin's route key (the one the Commute
// screen's plan is filed under) is the same for every reader.

@Suite("KO P1-B-2: the picked start travels from Choose journey to the plan (source)")
struct PickedJourneyBridgeKOTests {
    private func app(_ file: String) throws -> String {
        return try SourceTree.read(file)
    }

    @Test func theChooserPassesThePickedStartToThePin() throws {
        // 11 Dec 2026: the chooser's store reads the start against its clock (CommuteViewsStoresTests); the view passes it on.
        let s = try app("CommuteRoutes.swift")
        #expect(s.contains("startAt: store.startAt(route)") && s.contains("startAt: s.startAt(r)"))
        let store = try app("JourneyChooserStore.swift")
        #expect(store.contains("DepartureFormatting.date(fromISO8601: route.departureTime, near: now())"))
    }

    @Test func theStoreKeepsItAndKeysThePlanByIt() throws {
        let s = try app("CommuteStore.swift")
        #expect(s.contains("var startAt: Date?"))
        #expect(s.contains("pinRouteKey: pinned?.savedRoute.pinKey"))
        #expect(s.contains("pinnedRoute: pinned?.savedRoute)"))
    }
}
