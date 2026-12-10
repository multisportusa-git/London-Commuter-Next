@testable import Presentation
@testable import Application
import Foundation
import SwiftUI
import Testing
import TestSupport

// X4 (JB, 20 Oct, "X2: FIX NOW"; P9 round 2, build 0ab046ba): the Choose-journey cards (and the chip rows on the Commute tab, the
// line timeline and the countdown) drew the worked-out bound upright. Those screens set their text in a bundled custom face by
// PostScript name, which has no italic, and X2 only slanted faces found from a theme. Failure modes: X4-1 a legacy screen's bound
// stays upright (the card); X4-2 a face that is not installed crashes or draws a slant of nothing; X4-3 a call site is missed
// (signed descriptors are regular by TripDirectionText itself: only the computed run goes through boundItalic).

private func source(_ path: String) -> String {
    // v4 named a path under the kit; LC Next finds the file by name (a missing or ambiguous name reads as "").
    (try? SourceTree.read((path as NSString).lastPathComponent)) ?? ""
}

@Suite("X4: the legacy screens draw the worked-out bound slanted")
@MainActor
struct LegacyBoundItalicX4Tests {
    @Test func anInstalledBundledFaceGetsASlantedCopy() throws {
        let face = LegacyBoundFace(postScriptName: "Helvetica", size: 12)
        let slanted = try #require(BoundSlant.legacySlanted(face, dynamicTypeSize: .large), "X4-1: a custom face has no italic, so it is slanted")
        #expect(slanted != Font.custom("Helvetica", size: 12))
    }

    @Test func aFaceThatIsNotInstalledIsNeverSlantedAndNeverCrashes() {
        #expect(BoundSlant.legacySlanted(LegacyBoundFace(postScriptName: "No-Such-Face", size: 12), dynamicTypeSize: .large) == nil, "X4-2")
        #expect(BoundSlant.legacySlanted(LegacyBoundFace(postScriptName: "", size: 0), dynamicTypeSize: .large) == nil, "X4-2")
    }

    /// X4-3: every legacy screen that draws the direction label names the face its text is in.
    @Test func everyLegacyScreenThatDrawsTheDirectionNamesItsFace() {
        for path in ["../LondonCommuter/TransitGlyph.swift", "../LondonCommuter/CommuteRoutes.swift",
                     "../LondonCommuter/LineTimelineView.swift", "../LondonCommuter/CountdownView.swift"] {
            let s = source(path)
            #expect(s.contains("TripDirectionText("), "\(path) is read")
            #expect(s.contains(".legacyBoundFace("), "X4-3: \(path) draws the bound without naming its face")
        }
        #expect(source("../LondonCommuter/AppSettings.swift").contains("func boundFace("))
    }
}
