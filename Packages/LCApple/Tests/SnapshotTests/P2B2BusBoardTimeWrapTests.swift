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
import ThemeWayfinder

// P2-B-2 (J11 phone check, 2026-10-21; J12 saw the same on the rail board): on Commuter x Wayfinder at JB's text size
// (xxxLarge) the departure time in a board sign row wraps in the middle of the number: "03:3" over "6" on the bus board
// (Charlton Park Road), "08:1" over "9" on the rail board (Charlton, Departures). Line x Wayfinder, same boards, is fine.
//
// At xxxLarge the row is `.destinationBelow`: the time sits in a frame `cols.time` wide (52 pt at Large) and, there,
// `boardLine(wraps: true)` lets it wrap at that width, so a time wider than the frame splits its digits. The Mac renderer
// does not scale system text with Dynamic Type (see RenderedFixesChange261Tests), so the real footnote size cannot be
// shown here. This test draws the REAL row (`CommuterBoardRow`, Wayfinder's tokens) with the board role's face replaced
// by Menlo at the title3 size, 20 pt, which is what the board role (SF Mono semibold footnote, 19 pt at xxxLarge) draws
// on the phone: five digits of it are ~60 pt, wider than the 52 pt column. The rule the fix must meet, at any size: the
// time is one line, whole, never split. Ink is read from the render: the first line's leftmost run of ink (the time, then
// a gap before the platform and status) must be as wide as five characters, not four.

@Suite("P2-B-2: the board sign row's time never wraps mid-number (bus and rail, Commuter x Wayfinder, JB's size)")
@MainActor
struct P2B2BusBoardTimeWrapTests {
    /// The board role's face at JB's size: 20 pt monospaced (Menlo; its digits are 0.602 em).
    private static let stand = TypeRole(.custom("Menlo-Bold", fallback: .monospaced), .semibold, .title3, uppercase: true)
    private static let rowWidth: CGFloat = 375 - 2 * Space.l - 2 * Space.m  // the narrowest phone, less slot and panel padding
    private static let digit = 0.602 * 20.0

    private static func tokens() -> ThemeTokens {
        var t = ThemeWayfinder.theme.drawnTokens(.light, solid: nil, reduceMotion: false, typeSize: .xxxLarge)
        t.type.board = stand
        t.colors.boardText = .black
        t.colors.boardAlert = .black
        t.colors.boardBackground = .white
        t.colors.accent = .white  // the Stops control and a changed platform draw in the accent: not ink here
        return t
    }

    /// Width in points of the leftmost run of ink on the first line of `view` (items less than 6 pt apart are one run).
    private static func firstRun(_ view: some View) -> Double? {
        let content = view
            .frame(width: rowWidth, alignment: .leading)
            .padding(.leading, 28)
            .background(Color.white)
            .environment(\.dynamicTypeSize, .xxxLarge)
        guard let png = GoldenRender.png(content), let img = GoldenRender.pixels(png) else { return nil }
        let scale = Double(img.w) / Double(GoldenRender.width)
        func isInk(_ x: Int, _ y: Int) -> Bool {
            let i = (y * img.w + x) * 4
            return img.rgba[i + 3] > 200 && Int(img.rgba[i]) + Int(img.rgba[i + 1]) + Int(img.rgba[i + 2]) < 450
        }
        // The first line: from the first row with ink to the first blank row after it.
        guard let top = (0..<img.h).first(where: { y in (0..<img.w).contains { isInk($0, y) } }) else { return nil }
        var bottom = top
        while bottom < img.h, (0..<img.w).contains(where: { isInk($0, bottom) }) { bottom += 1 }
        let columns = (0..<img.w).filter { x in (top..<bottom).contains { isInk(x, $0) } }
        guard let first = columns.first else { return nil }
        var end = first
        for x in columns.dropFirst() {
            if Double(x - end) > 6 * scale { break }
            end = x
        }
        return Double(end - first + 1) / scale
    }

    private func row(_ r: BoardRowModel, _ m: BoardModel) -> some View {
        CommuterBoardRow(r: r, m: m, c: SlotContext(tokens: Self.tokens(), send: { _ in }))
            .environment(\.chassisClock, .fixed(GoldenRender.now))
            .environment(\.chassisStaticLayout, true)
    }

    private func check(_ label: String, _ m: BoardModel) throws {
        try #require(!m.rows.isEmpty, "\(label): no rows")
        #expect(CommuterBoardRowArrangement.at(.xxxLarge) == .destinationBelow, "JB's size draws the destination below the time")
        for r in m.rows.prefix(3) {
            let clock = BoardFormat.clock(r.scheduled.value)
            // The control: the same time, unframed, in the same face, is five characters wide. If it is not, the test is
            // measuring something else.
            let whole = try #require(Self.firstRun(Text(clock).role(Self.tokens().type.board).foregroundStyle(Color.black).fixedSize()))
            try #require(whole > 4.5 * Self.digit, "\(label) \(clock): the control is \(whole) pt, not five characters")
            let drawn = try #require(Self.firstRun(row(r, m)), "\(label) \(clock): nothing drawn")
            #expect(drawn >= 4.5 * Self.digit,
                    "\(label) \(clock): the first line's time run is \(drawn) pt, \(whole) pt whole: the time wrapped mid-number")
        }
    }

    @Test func theBusBoardsTimeIsOneLine() throws {
        try check("bus", try busBoard(nadine486 + "," + nadine380))
    }

    @Test func theRailBoardsTimeIsOneLine() throws {
        try check("rail", LabData.model(.f05, now: GoldenRender.now))
    }
}
