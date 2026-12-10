@testable import Presentation
@testable import Application
@testable import Domain
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import CommuterThemes
import Foundation
import SwiftUI
import Testing
@testable import TemplateLine
import ThemeWayfinder

// KL3, L1 findings P1-C-7 and P1-C-8 (Line x Wayfinder, JB's phone, 20 Oct).
//
// P1-C-8: a tube board row named its line in plain grey text ("Jubilee"), with no line-colour badge. CLAUDE.md (glyph and badge
// colours, every theme): line and route badges keep their official colours; Standard (the default) draws them.
// The probe colour below is one no theme uses; the source gives it only when a LINE is named (the header's glyph names a mode,
// never a line), so the pixels found are the row's own badge.
//
// P1-C-7: at JB's text size a service notice (6 lines of headline, 5 lines of body, opened by the rule) pushed the first
// departure to the bottom edge, behind the tab bar. At accessibility sizes a notice the rider has not opened draws collapsed
// (its headline capped at three lines; VoiceOver still reads it whole); the rider's own choice always wins.
// The Mac renderer does not scale fonts with Dynamic Type, so height is compared at the same width between sizes: the card
// that was drawn whole at Large must be drawn much shorter at the largest size.

private let probe: (Int, Int, Int) = (0xD0, 0x10, 0xD0)

@Suite("P1-C-8: the Line board names its line in the official colour")
@MainActor
struct LineBoardLineBadgeKL3Tests {
    private let source: ChassisLineColour = { line, _ in
        line == nil ? nil : Color(.sRGB, red: Double(0xD0) / 255, green: Double(0x10) / 255, blue: Double(0xD0) / 255, opacity: 1)
    }

    private func probePixels(_ model: BoardModel, glyphs: GlyphColourMode = .standard) throws -> Int {
        let view = LineProbe.boardScreen(model).chassisLineColour(source)
            .look(Look(theme: ThemeWayfinder.theme, template: TemplateLine.template, glyphColours: glyphs))
        let png = try #require(GoldenRender.png(view))
        return LineProbe.pixels(near: probe, in: png)
    }

    @Test func aTubeRowDrawsItsLineInTheOfficialColour() throws {
        let m = try busBoard(jubileeEastbound)
        #expect(try probePixels(m) >= 50, "Jubilee is plain text: no badge in the line's colour")
    }

    @Test func aBusRowDrawsItsRouteInTheOfficialColour() throws {
        let m = try busBoard(nadine486 + "," + nadine380)
        #expect(try probePixels(m) >= 50)
    }

    @Test func theThemeSettingDrawsNoOfficialColour() throws {
        let m = try busBoard(jubileeEastbound)
        #expect(try probePixels(m, glyphs: .theme) == 0)
    }

    /// An operator on a National Rail board is a company's name, not a line: no badge, as before.
    @Test func aNationalRailOperatorIsNotBadged() throws {
        let m = LabData.model(.f05, now: GoldenRender.now)
        #expect(try probePixels(m) == 0)
    }
}

@Suite("P1-C-7: a notice does not bury the first departure at accessibility sizes")
@MainActor
struct ServiceNoticeAtLargeTextKL3Tests {
    private static let headline = String(
        repeating: "WOODLAND TERRACE, SE7: Route 380 is on diversion in both directions until 17:00 on Friday 30 October due to an unsafe structure. ",
        count: 4)
    private static func notice(_ display: NoticeDisplay) -> ShownNotice {
        ShownNotice(id: "kl3:c7:\(display)", lineID: "380", lineName: "380", status: "Special Service", headline: headline,
                    detail: headline + String(repeating: "Buses are diverted via Artillery Place, Hillreach, Littleheath and Charlton Park Road. ", count: 4),
                    display: display)
    }

    private func height(_ n: ShownNotice, _ variant: GoldenVariant, store: NoticeDisclosureStore? = nil) throws -> Int {
        let slot = ServiceNoticeSlot([n]).environment(\.noticeDisclosure, store).padding(16)
        let png = try #require(GoldenRender.png(slot, variant: variant))
        return try #require(GoldenRender.pixels(png)).h
    }

    @Test func aNoticeTheRuleOpenedDrawsCollapsedAtTheLargestSize() throws {
        let n = Self.notice(.expanded)
        let normal = try height(n, .normal), largest = try height(n, .largestText)
        #expect(normal > 0 && Double(largest) < Double(normal) * 0.6, "normal \(normal) px, largest \(largest) px")
    }

    @Test func theRidersOwnChoiceToOpenItIsKept() throws {
        let n = Self.notice(.collapsed)
        let store = NoticeDisclosureStore()
        let closed = try height(n, .largestText, store: store)
        store.toggle(n)
        let opened = try height(n, .largestText, store: store)
        #expect(opened > closed, "opened \(opened) px, closed \(closed) px")
    }

    @Test func theRidersOwnChoiceToCloseItIsKept() throws {
        let n = Self.notice(.expanded)
        let store = NoticeDisclosureStore()
        store.toggle(n)                                       // expanded by the rule, so this closes it
        let normalClosed = try height(n, .normal, store: store)
        let largestClosed = try height(n, .largestText, store: store)
        // BKA task 1: headlineLimit applies at ALL sizes; closed = 3-line cap at both → largestText renders taller
        #expect(normalClosed > 0 && Double(largestClosed) < Double(normalClosed) * 3.0,
                "closed at normal \(normalClosed) px, at the largest \(largestClosed) px — both capped at 3 lines")
    }
}
