import Foundation
import Testing
import TestSupport

// Change 255, R240: the Commuter template's spoken row labels read the wall clock (`Date()`), where the Line template uses
// the injected chassis clock, so a replayed or frozen-clock board spoke a different "in 3 minutes" than it drew.

@Suite("R240: the Commuter board skins use the chassis clock")
struct CommuterSkinsClockR240Tests {
    @Test("no wall-clock Date() in the Commuter board skins")
    func noWallClock() throws {
        let text = try SourceTree.read("TemplateCommuter/CommuterBoardSkins.swift")
        #expect(!text.contains("Date()"), "CommuterBoardSkins reads the wall clock; use the chassisClock")
        #expect(text.contains("clock.now()"))
    }
}
