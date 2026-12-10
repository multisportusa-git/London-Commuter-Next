import Foundation
import Testing
import SourceTreeSupport  // R-INT: v4 read ../LondonCommuter/X by path; LC Next finds X by name
@testable import Domain

// KQ / P1-E-3 (J7, Line x Wayfinder light, Monochrome palette #C9C9C1): every Settings switch ON state drew a dull grey-olive
// track that looked disabled. Failure modes, each with a test: S1 a pale accent on a light page; S2 a dark accent on a dark
// page; S3 a bad hex never crashes or goes invisible; S4 the app's switch row asks Core (source check).

@Suite("KQ P1-E-3: the switch ON colour reads as on")
struct SwitchTintKQTests {
    @Test func contrastIsWCAG() throws {
        #expect(try #require(SwitchTint.contrast("#000000", "#FFFFFF")).rounded() == 21)
        #expect(try #require(SwitchTint.contrast("#FFFFFF", "#FFFFFF")) == 1)
    }

    @Test func aBadHexHasNoContrast() {
        #expect(SwitchTint.contrast("grey", "#FFFFFF") == nil)
        #expect(SwitchTint.contrast("#FFF", "#FFFFFF") == nil)
    }

    @Test func aPaleAccentOnWhiteIsReplaced() throws {
        let on = SwitchTint.onHex(accent: "#C9C9C1", surface: "#FFFFFF")
        #expect(on != "#C9C9C1")
        #expect(try #require(SwitchTint.contrast(on, "#FFFFFF")) >= SwitchTint.minContrast)
    }

    @Test func aStrongAccentIsKept() {
        #expect(SwitchTint.onHex(accent: "#FF6A00", surface: "#14171C") == "#FF6A00")
        #expect(SwitchTint.onHex(accent: "#1B6B3A", surface: "#FFFFFF") == "#1B6B3A")
    }

    @Test func theMonochromeAccentOnADarkPageIsKept() {
        #expect(SwitchTint.onHex(accent: "#C9C9C1", surface: "#1C1C1E") == "#C9C9C1")
    }

    @Test func aPaleAccentOnADarkPageStaysAndADarkOneIsReplaced() throws {
        let on = SwitchTint.onHex(accent: "#202020", surface: "#1C1C1E")
        #expect(on != "#202020")
        #expect(try #require(SwitchTint.contrast(on, "#1C1C1E")) >= SwitchTint.minContrast)
    }

    @Test func everyShippedAccentOnBothPagesEndsUpReadable() throws {
        let accents = ["#FF6A00", "#E2667A", "#C9A227", "#39B36E", "#C9C9C1"]
        for surface in ["#FFFFFF", "#1C1C1E", "#EDF1F4"] {
            for a in accents {
                let on = SwitchTint.onHex(accent: a, surface: surface)
                #expect(try #require(SwitchTint.contrast(on, surface)) >= SwitchTint.minContrast, "\(a) on \(surface) became \(on)")
            }
        }
    }

    @Test func aBadHexFallsBackToAReadableGreenNotACrash() throws {
        let on = SwitchTint.onHex(accent: "nope", surface: "#FFFFFF")
        #expect(try #require(SwitchTint.contrast(on, "#FFFFFF")) >= SwitchTint.minContrast)
        let on2 = SwitchTint.onHex(accent: "#C9C9C1", surface: "oops")
        #expect(on2.hasPrefix("#") && on2.count == 7)
    }
}

@Suite("KQ P1-E-3: the app's switch row asks Core (source)")
struct SwitchTintWiringKQTests {
    @Test func theRowTintsThroughSwitchTint() throws {
        let url = try SourceTree.url("SettingsSections.swift")
        let s = try String(contentsOf: url, encoding: .utf8)
        #expect(s.contains("SwitchTint.onHex("), "LegacyToggleRow picks its ON colour through Core")
    }
}
