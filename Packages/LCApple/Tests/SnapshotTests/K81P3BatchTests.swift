import AppKit
@testable import Presentation
@testable import Application
@testable import Domain
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import CommuterThemes
import Foundation
import SwiftUI
@testable import TemplateCommuter
import Testing
import ThemeConvoy
import ThemeGrid
import ThemeWayfinder

// M0-K81 P3 batch (JB 24 Oct: the open P3 defects from the M0 click-through, fixed now). Each test was run first against
// the code before the fix and failed on its assertions; the failing run is quoted in the PR.
//   (a) M0-K81-theme-3  the landing page's bottom bar: a flat full-width bar, every label in the accent, no selected button.
//   (b) M0-P4-board-1   Departures | Arrivals | Platforms stacked as three rows while Departures (the widest label, in the
//                       semibold selected weight) is selected, one row when another tab is.
//   (c) M0-P5-board-1   a wrapped title in Convoy's Baloo 2 drew a blank line between its lines (the face's own line height).
//   (d) stray mark      an empty board drew an empty board panel: a black dot (Wayfinder) or a hollow ring (Grid) under the notice.

@MainActor
private func hosted(_ view: some View, width: CGFloat) -> NSHostingView<AnyView> {
    let host = NSHostingView(rootView: AnyView(view.frame(width: width)))
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 1200), styleMask: [.titled], backing: .buffered, defer: false)
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    return host
}

@MainActor private final class BarFrames { var all: [String: CGRect] = [:] }

@MainActor
@Suite("M0-K81 P3 batch")
struct K81P3BatchTests {
    private let now = GoldenRender.now

    // MARK: (b) the board's tab row does not change shape with the selection

    /// The row's height for each selected tab, at one width: the selection must never decide whether the tabs share a line.
    private func heights(_ variant: CommuterVariants.Tabs, theme: Theme, template: Template, width: CGFloat) -> [CGFloat] {
        let ctx = SlotContext(tokens: theme.tokens, send: { _ in })
        return [BoardTab.departures, .arrivals, .platforms].map { tab in
            let m = LabData.model(.f05, now: now, tab: tab)
            return hosted(CommuterTabs(m: m, c: ctx, variant: variant).look(Look(theme: theme, template: template)), width: width).fittingSize.height.rounded()
        }
    }

    @Test func theTabRowHasTheSameShapeWhicheverTabIsSelected() {
        #expect(LabData.model(.f05, now: now).tabs.count == 3, "the fixture board has Departures, Arrivals and Platforms")
        let cases: [(Theme, Template, CommuterVariants.Tabs)] = [
            (ThemeWayfinder.theme, .commuter, .segmented), (ThemeGrid.theme, .commuter, .capsules), (ThemeConvoy.theme, .commuter, .capsules)]
        for (theme, template, variant) in cases {
            // Every width from a small phone's line to a large one: the semibold selected word is a little wider than the regular
            // one, so somewhere in here Departures selected used to stack while Arrivals selected did not.
            for width in stride(from: 250 as CGFloat, through: 440, by: 3) {
                let h = heights(variant, theme: theme, template: template, width: width)
                #expect(Set(h).count == 1, "\(theme.id.rawValue) \(variant) at \(width) pt: the row is \(h) high for Departures, Arrivals, Platforms selected")
            }
        }
    }

    // MARK: (c) a wrapped title in Convoy's own face keeps a normal line height

    @Test func aWrappedConvoyTitleHasNormalLeading() throws {
        let theme = ThemeConvoy.theme
        _ = FontRegistry.shared.register(theme.fonts)
        let type = theme.tokens.type
        for (name, role) in [("display", type.display), ("title", type.title), ("numerals", type.numerals)] {
            guard case let .custom(face, _) = role.family else { Issue.record("\(name) is not a custom face"); continue }
            try #require(FontRegistry.shared.isAvailable(face), "\(face) is registered for this test")
            func height(_ text: String) -> CGFloat {
                hosted(Text(text).role(role).fixedSize().look(Look(theme: theme, template: Template.commuter)), width: 600).fittingSize.height
            }
            let size = TypeRole.basePointSize(role.style)
            let pitch = height("Charlton\nHouse\nNorth") - height("Charlton\nHouse")
            // Baloo 2 is 1.60 em tall per line as shipped (ascent 1078, descent 524, per 1000): 1.25 to 1.40 em reads as one line
            // of type; over 1.45 em draws a blank line between wrapped lines (M0-P5-board-1).
            #expect(pitch <= size * 1.40, "\(name): lines are \(pitch) pt apart for \(size) pt type (\(pitch / size) em)")
            #expect(pitch >= size * 1.0, "\(name): lines overlap, \(pitch) pt apart for \(size) pt type")
        }
    }

    @Test func aWrappedGridTitleIsNotSqueezed() {
        // Grid's faces already have a normal line height: no role of another theme changes (the role's leading is Convoy's own).
        for role in [ThemeGrid.theme.tokens.type.display, ThemeWayfinder.theme.tokens.type.display, ThemeWayfinder.theme.tokens.type.title] {
            #expect(role.lineHeightEm == nil, "\(role.family)")
        }
    }

    // MARK: (d) an empty board draws no panel

    @Test func anEmptyBoardDrawsNothingUnderItsNotice() throws {
        let empty = LabData.model(.f08, now: now)
        try #require(empty.rows.isEmpty && empty.stateLine(now: now) != nil, "the fixture is the empty board with its notice")
        for theme in [ThemeWayfinder.theme, ThemeGrid.theme, ThemeConvoy.theme] {
            let ctx = SlotContext(tokens: theme.tokens, send: { _ in })
            let board = theme.skins.board(empty, ctx)
            // JB's size (xxLarge and up) draws no column headings; at the sizes that do, a board with no row keeps its heading (KB2).
            let h = hosted(board.look(Look(theme: theme, template: Template.commuter)).environment(\.dynamicTypeSize, .xxxLarge), width: 390).fittingSize.height
            #expect(h <= 2, "\(theme.id.rawValue): the board slot is \(h) pt high with no row: the empty plate is the stray dot/ring under the notice")
            let headed = hosted(board.look(Look(theme: theme, template: Template.commuter)).environment(\.dynamicTypeSize, .large), width: 390).fittingSize.height
            #expect(headed > 20, "\(theme.id.rawValue): at the default size the header-only panel stays (KB2): \(headed)")
        }
    }

    @Test func aBoardWithRowsStillDrawsItsPanel() throws {
        let m = LabData.model(.f05, now: now)
        try #require(!m.rows.isEmpty)
        let ctx = SlotContext(tokens: ThemeWayfinder.theme.tokens, send: { _ in })
        let h = hosted(ThemeWayfinder.theme.skins.board(m, ctx).look(Look(theme: ThemeWayfinder.theme, template: Template.commuter)), width: 390).fittingSize.height
        #expect(h > 100, "\(h)")
    }

    // MARK: (a) the landing page's bar

    private let items = TabBarItem.defaultOrder
    private let colours = FloatingTabBar.Colours(accent: .orange, ink: .black, surface: .white, edge: .gray)

    private func frames(selected: TabBarItem?, width: CGFloat) -> [String: CGRect] {
        let store = BarFrames()
        let bar = ZStack(alignment: .bottom) {
            Color.clear.frame(width: width, height: 400)
            FloatingTabBar(items: items, selected: selected, colours: colours, labelFont: .system(size: 11, weight: .medium), a11yID: { $0.rawValue }) { _ in }
        }
        .frame(width: width, height: 400)
        .onPreferenceChange(FloatingTabBarFrames.self) { store.all = $0 }
        let host = hosted(bar, width: width)
        for _ in 0..<4 {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        return store.all
    }

    private func rgba(selected: TabBarItem?, width: CGFloat) -> (pixels: [UInt8], w: Int, h: Int)? {
        let bar = FloatingTabBar(items: items, selected: selected, colours: colours, labelFont: .system(size: 11, weight: .medium), a11yID: { $0.rawValue }) { _ in }
            .padding(.vertical, 8).frame(width: width).background(Color(white: 0.8))
        let r = ImageRenderer(content: bar)
        r.scale = 1
        guard let cg = r.cgImage else { return nil }
        var px = [UInt8](repeating: 0, count: cg.width * cg.height * 4)
        let ctx = CGContext(data: &px, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: cg.width * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        ctx?.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        return (px, cg.width, cg.height)
    }

    @Test func theBarFloatsInsideTheScreenEdges() throws {
        let f = frames(selected: .commute, width: 390)
        let bar = try #require(f["bar"], "the bar reports its frame")
        let base = try #require(f["cell.\(items[0].rawValue)"])
        #expect(bar.minX >= 8, "a floating bar keeps clear of the left edge: \(bar)")
        #expect(bar.maxX <= 390 - 8, "a floating bar keeps clear of the right edge: \(bar)")
        #expect(bar.width < 390 - 16 + 0.5)
        #expect(base.minX > bar.minX, "the first button sits inside the bar's own padding")
    }

    @Test func everyLabelFitsItsButtonAtASmallPhoneWidth() throws {
        let f = frames(selected: .commute, width: 320)
        for item in items {
            let cell = try #require(f["cell.\(item.rawValue)"], "\(item) has a button")
            let label = try #require(f["label.\(item.rawValue)"], "\(item) has a label")
            #expect(label.minX >= cell.minX - 0.5 && label.maxX <= cell.maxX + 0.5, "\(item.title): the label \(label) leaves its button \(cell)")
        }
        let cells = items.compactMap { f["cell.\($0.rawValue)"] }.sorted { $0.minX < $1.minX }
        for (a, b) in zip(cells, cells.dropFirst()) { #expect(a.maxX <= b.minX + 0.5, "buttons overlap: \(a) \(b)") }
    }

    @Test func theSelectedButtonIsDrawnDifferentlyFromTheOthers() throws {
        let none = try #require(rgba(selected: nil, width: 390))
        let commute = try #require(rgba(selected: .commute, width: 390))
        let board = try #require(rgba(selected: .board, width: 390))
        #expect(PixelScan.differingRGB(none.pixels, commute.pixels) > 400, "a selected button changes the picture")
        #expect(PixelScan.differingRGB(commute.pixels, board.pixels) > 400, "the selection follows the button")
        // The selected plate is behind exactly one fifth of the bar: the two selections differ by about two buttons' plates.
        let nonePlate = PixelScan.differingRGB(none.pixels, commute.pixels), boardPlate = PixelScan.differingRGB(none.pixels, board.pixels)
        #expect(abs(nonePlate - boardPlate) < Swift.max(nonePlate, boardPlate) / 2, "one button's plate each: \(nonePlate) vs \(boardPlate)")
    }

    @Test func unselectedButtonsAreNotDrawnInTheAccentColour() throws {
        // All five labels in the accent, no way to tell which is open, was the defect. With Board selected, the first button
        // (the left 70 pt: Near Me) is in the ink: no orange pixel there.
        let p = try #require(rgba(selected: .board, width: 390))
        var orange = 0
        for y in 0..<p.h {
            for x in 0..<70 {
                let i = (y * p.w + x) * 4
                if p.pixels[i] > 200, p.pixels[i + 1] > 100, p.pixels[i + 1] < 190, p.pixels[i + 2] < 80 { orange += 1 }
            }
        }
        #expect(orange == 0, "\(orange) accent pixels in an unselected button")
    }

    @Test func landingBarSourceIsTheSharedBarNotAFlatMaterialStrip() throws {
        let src = try SourceTree.read("AppFeature/LandingPage.swift")   // rk: shared locator
        let bar = try #require(src.range(of: "struct LandingTabBar").map { String(src[$0.lowerBound...]) })
        let body = String(bar.prefix(upTo: bar.range(of: "struct TabBarSettingsPage")?.lowerBound ?? bar.endIndex))
        #expect(body.contains("FloatingTabBar("), "drawn by the shared floating bar")
        #expect(body.contains("TabBarItem.selected(by:"), "the open tab is marked")
        #expect(!body.contains(".background(.bar)"), "no flat full-width material strip")
    }
}
