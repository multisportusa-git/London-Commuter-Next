import Foundation
import Testing
import TestSupport

// Change 255, R240: the skins-only template's spoken row labels read the wall clock (`Date()`), where the Line template uses
// the injected chassis clock, so a replayed or frozen-clock board spoke a different "in 3 minutes" than it drew.

@Suite("R240: the skins-only board skins use the chassis clock")
struct SkinsClockR240Tests {
    @Test("no wall-clock Date() in the skins-only board skins")
    func noWallClock() throws {
        let text = try SourceTree.read("TokenSkins/SkinBoard.swift")
        #expect(!text.contains("Date()"), "SkinBoard reads the wall clock; use the chassisClock")
        #expect(text.contains("clock.now()"))
    }
}
