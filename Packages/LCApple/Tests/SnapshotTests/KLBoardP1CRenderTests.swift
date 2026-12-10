import AppKit
@testable import Presentation
@testable import Application
@testable import Domain
@testable import TestSupport
import CommuterThemes
import Foundation
import SwiftUI
@testable import TemplateCommuter
@testable import TemplateLine
import Testing
import ThemeWayfinder

// KL (JB's phone at his text size, L1 click-through of Line x Wayfinder, 20 Oct).
// P1-C-4: the Find sheet's Favourites rows drew an OUTLINE star, which reads as "not a favourite". A favourite draws the
// FILLED star, in every template that draws a star at all (Line, Commuter; Traveler uses Commuter's skin).
// P1-C-3: the Departures / Arrivals / Platforms row clipped "Platforms" at the right edge (a sideways-scrolling chip row at
// every size short of accessibility). No board tab row may scroll, clip or truncate a label.

@MainActor
@Suite("KL P1-C-3/4: a favourite draws a filled star; no tab is cut off")
struct KLBoardP1CRenderTests {
    private let favourite: StationRowModel = {
        let s = Station(id: "CTN", name: "Charlton", modes: ["national-rail"])
        return FindBoardModel.make(query: "", results: .empty(Reason("noQuery")), favourites: [s], nearby: [], favouriteIDs: ["CTN"], now: GoldenRender.now)
            .sections.first { $0.section == .favourites }!.rows[0]
    }()

    /// Pixels in the right-hand 56 pt strip that differ from the top-left pixel (the ground), in a 390 pt wide, 2x render.
    private func strip(_ view: some View) -> Int {
        guard let png = GoldenRender.png(view), let p = GoldenRender.pixels(png) else { return -1 }
        let bg = Array(p.rgba[0..<4])
        var n = 0
        for y in 0..<p.h {
            for x in (p.w - 112)..<p.w where Array(p.rgba[(y * p.w + x) * 4..<(y * p.w + x) * 4 + 4]) != bg { n += 1 }
        }
        return n
    }

    /// What a lone trailing icon leaves in that strip: the outline star and the filled star, at the default size the rows use.
    private func reference(_ symbol: String) -> Int {
        strip(HStack { Spacer(); Image(systemName: symbol).foregroundStyle(.black) }.padding(.horizontal, Space.m))
    }

    private func rowInk(line: Bool) -> Int {
        let theme = ThemeWayfinder.theme
        let ctx = SlotContext(tokens: theme.tokens, send: { _ in })
        let row: AnyView = line
            ? AnyView(LineStationRow(row: favourite, nearby: false, ctx: ctx, divider: false).look(Look(theme: theme, template: TemplateLine.template)))
            : AnyView(CommuterStationRow(r: favourite, c: ctx, nearby: false).look(Look(theme: theme, template: .commuter)))
        return strip(row)
    }

    @Test func aFavouriteRowDrawsAFilledStarInLine() {
        let outline = reference("star"), filled = reference("star.fill")
        #expect(filled * 4 > outline * 5, "reference: outline \(outline), filled \(filled)")
        let ink = rowInk(line: true)
        #expect(ink >= (outline + filled) / 2, "Line favourite row's star has \(ink) px (outline \(outline), filled \(filled)): drawn as an outline")
    }

    @Test func aFavouriteRowDrawsAFilledStarInCommuter() {
        let outline = reference("star"), filled = reference("star.fill")
        let ink = rowInk(line: false)
        #expect(ink >= (outline + filled) / 2, "Commuter favourite row's star has \(ink) px (outline \(outline), filled \(filled)): drawn as an outline")
    }

    // MARK: tabs

    /// The code (comments removed) between two markers of a Sources file.
    private func region(_ file: String, from start: String, to end: String) -> String {
        // rk: found by the shared locator (TestSupport), not this file's path; a missing file fails loudly.
        let text = (try? SourceTree.read(file)) ?? ""
        guard let a = text.range(of: start), let b = text.range(of: end, range: a.upperBound..<text.endIndex) else { return "" }
        return text[a.lowerBound..<b.lowerBound].split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            line.range(of: "//").map { String(line[..<$0.lowerBound]) } ?? String(line)
        }.joined(separator: "\n")
    }

    @Test func noBoardTabRowScrollsOrCutsALabel() {
        let line = region("TemplateLine/LineBoardScreen.swift", from: "struct LineBoardTabs", to: "struct LineBoardFilters")
        #expect(!line.isEmpty && !line.contains("LineChips") && !line.contains("ChassisHorizontalScroll"), "Line's tabs scroll sideways")
        #expect(!line.contains("lineLimit(typeSize.isAccessibilitySize ? nil : 1)"), "Line's tab labels are held to one line")
        let commuter = region("TemplateCommuter/CommuterBoardSkins.swift", from: "struct CommuterTabs", to: "// MARK: boardFilters")
        #expect(commuter.contains("ChassisTabRow"), "Commuter's tabs squeeze three equal columns whatever the label")
        let wireframe = region("ThemeWireframe/ThemeWireframe.swift", from: "boardTabs:", to: "boardFilters:")
        #expect(wireframe.contains("ChassisTabRow"), "Wireframe's tabs are a bare HStack")
        let chassis = region("Presentation/Board/BoardChassisView.swift", from: "@ViewBuilder private var tabs", to: "// MARK: boardFilters")
        #expect(chassis.contains("ChassisTabRow"), "the Chassis tabs are a native segmented control, which truncates at large sizes")
    }
}
