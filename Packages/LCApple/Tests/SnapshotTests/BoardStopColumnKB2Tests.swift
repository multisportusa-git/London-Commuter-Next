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
import ThemeHallows
import ThemeObsidian
import ThemeWayfinder

// KB2 (Change 296, J26 defect D2, JB 22 Oct): on the Commuter board (Hallows, Convoy, Obsidian, Wayfinder x Serif / System)
// the STOP column heading wraps mid-word ("STO" over "P") and a first row's "Due, checking" runs left over the stop letter.
// Cause: fixed scaled columns (`CommuterBoardColumns.base` 30 / 74 pt): the heading has no line limit, and the status is
// one line at its own width in a 74 pt frame.
//
// The Mac renderer does not scale system text and draws text styles at Mac sizes, so (as P2B2BusBoardTimeWrapTests) the board
// and heading roles are replaced by installed faces at the iOS point sizes of the style: Helvetica Neue (System), Georgia
// (Serif), Arial Rounded (Rounded), Menlo (Terminal Mono), all bold, with the style rounded UP to the iOS size at that
// Dynamic Type step, so the test is never kinder than the phone. Rules the fix must meet in every combination:
//  1. the column headings are on one line (the header's text has exactly one band of ink: "STO"/"P" is two);
//  2. a status never leaves its column: nothing is drawn in the 8 pt gap that separates the platform cell from the status
//     column (pre-fix, "DUE, CHECKING" and "CANCELLED" run left through it, over the platform).

@Suite("KB2: the Commuter board's stop/platform heading is one line and the status stays in its column")
@MainActor
struct BoardStopColumnKB2Tests {
    private static let panelWidth: CGFloat = 375 - 2 * Space.l  // the narrowest phone, less the slot's padding
    private static let rowWidth: CGFloat = panelWidth - 2 * Space.m
    private static let lead: CGFloat = 28

    private static let themes: [Theme] = [ThemeWayfinder.theme, ThemeConvoy.theme, ThemeObsidian.theme, ThemeHallows.theme]
    private static let faces: [(label: String, name: String)] = [
        ("System", "HelveticaNeue-Bold"), ("Serif", "Georgia-Bold"), ("Rounded", "ArialRoundedMTBold"), ("Terminal Mono", "Menlo-Bold"),
    ]
    /// The Dynamic Type steps that draw the columns, with the text style the board and heading roles take there.
    private static let sizes: [(size: DynamicTypeSize, board: Font.TextStyle, heading: Font.TextStyle)] = [
        (.xSmall, .footnote, .caption), (.large, .footnote, .caption), (.xLarge, .subheadline, .footnote),
    ]

    private static func tokens(_ theme: Theme, _ face: String, _ board: Font.TextStyle, _ heading: Font.TextStyle, _ size: DynamicTypeSize) -> ThemeTokens {
        var t = theme.drawnTokens(.light, solid: nil, reduceMotion: false, typeSize: size)
        t.shape = ThemeWayfinder.theme.drawnTokens(.light, solid: nil, reduceMotion: false, typeSize: size).shape
        var b = t.type.board, h = t.type.caption
        for i in 0..<2 {
            var role = i == 0 ? b : h
            role.family = .custom(face, fallback: .default)
            role.style = i == 0 ? board : heading
            role.minimumScale = nil
            role.largeTextFamily = nil
            role.effect = nil
            if i == 0 { b = role } else { h = role }
        }
        t.type.board = b
        t.type.caption = h
        t.colors.boardText = .black
        t.colors.boardAlert = .black
        t.colors.boardBackground = .white
        t.colors.accent = .white
        // Every theme-declared colour (the quiet heading ink, the status ink, the row rules) back to the board's black, so
        // all the words are measurable ink on white.
        t.colors.extra = [:]
        return t
    }

    private struct Pixels {
        let w: Int, h: Int, rgba: [UInt8], scale: Double, png: Data
        func isInk(_ x: Int, _ y: Int) -> Bool {
            guard x >= 0, x < w, y >= 0, y < h else { return false }
            let i = (y * w + x) * 4
            return rgba[i + 3] > 200 && Int(rgba[i]) + Int(rgba[i + 1]) + Int(rgba[i + 2]) < 600
        }
    }

    /// The right edge, in points, of a view `width` wide drawn by `draw`: the render centres the padded view in its canvas.
    private static func rightEdge(of width: CGFloat) -> CGFloat { (CGFloat(GoldenRender.width) + lead + width) / 2 }

    private static func draw(_ view: some View, _ size: DynamicTypeSize, width: CGFloat, clock: Date = GoldenRender.now) -> Pixels? {
        let content = view
            .frame(width: width, alignment: .leading)
            .padding(.leading, lead)
            .background(Color.white)
            .environment(\.dynamicTypeSize, size)
            .environment(\.chassisClock, .fixed(clock))
            .environment(\.chassisStaticLayout, true)
        guard let png = GoldenRender.png(content), let img = GoldenRender.pixels(png) else { return nil }
        return Pixels(w: img.w, h: img.h, rgba: img.rgba, scale: Double(img.w) / Double(GoldenRender.width), png: png)
    }

    private static func busModel(_ rows: String, headerOnly: Bool = false) throws -> BoardModel {
        let json = #"{"board":"departures","generatedAt":"2026-10-12T08:00:02+01:00","messages":[],"rows":[\#(rows)]}"#
        let board = try JSONDecoder().decode(BoardWire.self, from: Data(json.utf8))
        return make(.loaded(data(board, source: .liveTfL)), nr: false, headerOnly: headerOnly)
    }

    /// `headerOnly`: the board has no row to show (Settings holds no mode), but keeps the heading of the points it had
    /// ("Stop" at a bus stop, "Plat" at a station): the header is all the panel draws.
    private static func make(_ state: LoadState<BoardData>, nr: Bool, headerOnly: Bool) -> BoardModel {
        BoardModel.make(stationName: "Charlton", isNationalRail: nr, state: state, capabilities: .baseline, tab: .departures,
                        filter: .all, expandedRowID: nil, modesOff: headerOnly)
    }

    // MARK: 1. the heading is one line

    /// The number of text bands (>= 5 pt tall) of ink in the platform column of the header, the 40 pt left of the gap before
    /// the status column. The model has no row, so the header is all the panel draws. Only that column is read: the other
    /// headings are centred on the line and, beside a wrapped one, fill the space between its two lines into one band.
    private static func bands(_ m: BoardModel, _ c: SlotContext, _ size: DynamicTypeSize) -> Int? {
        guard let img = draw(CommuterBoardPanel(m: m, c: c), size, width: panelWidth), let column = expectedColumn(size, c) else { return nil }
        let right = rightEdge(of: panelWidth) - Space.m - column - Space.s
        let x0 = Int((right - 40) * img.scale), x1 = Int(right * img.scale)
        var count = 0, run = 0
        for y in 0..<img.h {
            if (x0..<x1).contains(where: { img.isInk($0, y) }) { run += 1 } else {
                if Double(run) >= 5 * img.scale { count += 1 }
                run = 0
            }
        }
        if Double(run) >= 5 * img.scale { count += 1 }
        return count
    }

    @Test(arguments: [true, false])
    func theColumnHeadingsAreOneLine(stopBoard: Bool) throws {
        // A board with no row to show: the header is all the panel draws. The stop board is a bus stop, the other a station.
        let m = stopBoard
            ? try Self.busModel(nadine486, headerOnly: true)
            : Self.make(.loaded(data(try goldenBoard("board-rail"))), nr: true, headerOnly: true)
        try #require(m.rows.isEmpty, "the model still has a row")
        try #require(m.pointColumnPhrase.text(.short) == (stopBoard ? Phrase(.boardColumnStop) : Phrase(.boardColumnPlatform)).text(.short),
                     "the heading is not the one this board is meant to test")
        for theme in Self.themes {
            for face in Self.faces {
                for s in Self.sizes {
                    let c = SlotContext(tokens: Self.tokens(theme, face.name, s.board, s.heading, s.size), send: { _ in })
                    let n = try #require(Self.bands(m, c, s.size), "nothing drawn")
                    #expect(n == 1, "\(theme.id.rawValue) \(face.label) \(s.size) \(stopBoard ? "stop" : "platform") board: the header is \(n) lines of text (a heading wrapped)")
                }
            }
        }
    }

    // MARK: 2. the status stays in its column

    /// The status column as the board lays it out: the scaled column, floored at the longest status word (header and rows).
    private struct ColumnProbe: View {
        let c: SlotContext
        private let cols = CommuterBoardColumns()
        var body: some View {
            CommuterColumnFloor(minWidth: cols.expected) {
                CommuterStatusWords(c: c)
                Color.black.frame(height: 6)
            }
        }
    }

    /// Width in points of the status column, as the board lays it out at `size`.
    private static func expectedColumn(_ size: DynamicTypeSize, _ c: SlotContext) -> CGFloat? {
        guard let img = draw(ColumnProbe(c: c), size, width: 200) else { return nil }
        let y = img.h / 2
        let n = (0..<img.w).filter { img.isInk($0, y) }.count
        return CGFloat(Double(n) / img.scale)
    }

    private func check(_ label: String, _ row: BoardRowModel, _ m: BoardModel, clock: Date) throws {
        for theme in Self.themes {
            for face in Self.faces {
                for s in Self.sizes {
                    let c = SlotContext(tokens: Self.tokens(theme, face.name, s.board, s.heading, s.size), send: { _ in })
                    let column = try #require(Self.expectedColumn(s.size, c), "no probe")
                    let r = CommuterBoardRow(r: row, m: m, c: c, showsDetail: false)
                    let img = try #require(Self.draw(r, s.size, width: Self.rowWidth, clock: clock), "nothing drawn")
                    // The 8 pt gap between the platform cell and the status column, 0.5 pt clear of the column and of the cell.
                    let right = Self.rightEdge(of: Self.rowWidth)
                    let from = Int((right - column - Space.s + 0.5) * img.scale), to = Int((right - column - 0.5) * img.scale)
                    let inked = (from..<to).filter { x in (0..<img.h).contains { img.isInk(x, $0) } }
                    #expect(inked.isEmpty,
                            "\(label) \(theme.id.rawValue) \(face.label) \(s.size): the status is drawn \(inked.count) px into the gap left of its \(Int(column)) pt column")
                }
            }
        }
    }

    @Test func dueCheckingOnTheStopBoardStaysInItsColumn() throws {
        let m = try Self.busModel(nadine486)
        let row = try #require(m.rows.first)
        // Its time passed a minute ago and the data is older than 30 s: "Due, checking" (R43).
        let clock = row.scheduled.value.addingTimeInterval(60)
        try #require(row.countdown(now: clock).text() == Phrase(.boardDueChecking).text(), "the fixture no longer says Due, checking")
        try check("stop board \"Due, checking\"", row, m, clock: clock)
    }

    @Test func theRailStatusesStayInTheirColumn() throws {
        let m = LabData.model(.f05, now: GoldenRender.now)
        try #require(m.rows.contains { $0.status != nil }, "the fixture has no row with a status")
        for row in m.rows where row.status != nil {
            try check("platform board \"\(row.status?.text() ?? "")\"", row, m, clock: GoldenRender.now)
        }
    }

    // MARK: 3. K82B (M0-P8-A-1): a long destination is whole at the columns sizes, never one line cut

    /// Height in points of the ink of a row drawn at `size` (first to last inked pixel row).
    private static func inkHeight(_ row: BoardRowModel, _ m: BoardModel, _ size: DynamicTypeSize, _ c: SlotContext) -> Double? {
        guard let img = draw(CommuterBoardRow(r: row, m: m, c: c, showsDetail: false), size, width: rowWidth) else { return nil }
        let ys = (0..<img.h).filter { y in (0..<img.w).contains { img.isInk($0, y) } }
        guard let first = ys.first, let last = ys.last else { return nil }
        return Double(last - first + 1) / img.scale
    }

    @Test func aLongDestinationWrapsInsteadOfBeingCutAtColumnSizes() throws {
        for s in Self.sizes {
            let c = SlotContext(tokens: Self.tokens(ThemeConvoy.theme, "HelveticaNeue-Bold", s.board, s.heading, s.size), send: { _ in })
            let short = try Self.busModel(nadine486.replacingOccurrences(of: "North Greenwich", with: "Bexley"))
            let long = try Self.busModel(nadine486.replacingOccurrences(of: "North Greenwich", with: "Bexleyheath, Town Centre"))
            let shortRow = try #require(short.rows.first)
            let longRow = try #require(long.rows.first)
            let a = try #require(Self.inkHeight(shortRow, short, s.size, c), "nothing drawn")
            let b = try #require(Self.inkHeight(longRow, long, s.size, c), "nothing drawn")
            #expect(CommuterBoardRowArrangement.at(s.size) == .columns)
            #expect(b > a + 5, "\(s.size): 'Bexleyheath, Town Centre' is as tall as 'Bexley' (\(b) vs \(a) pt): it is cut to one line, not wrapped")
        }
    }
}
