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

// K83C, M0-P9-B-1 (P2, JB's phone QA of Traveler x Grid and Traveler x Convoy): a bus board row read "01:07 STOP P 1 MIN / WHITEHALL,
// HORSE GUARDS / TOWARDS NORTH GREENWICH" and never said which bus it was (the N53): with one route at the stop there is no chip row
// either. The row now carries its route (a bus) or line (the Underground, DLR...) on a plate in its official colour (buses red, each
// line its own; the framed alternative where the colour is too close to the board); an operator (National Rail, a rail replacement
// bus) names no line and gets no plate. Failure modes, each with a test: F1 the row names no route; F2 an operator row gets a plate;
// F3 Standard glyph colours are ignored (Theme colours draw the theme's own plate, which is still a plate with the words).

@Suite("K83C B-1: a board row carries its route or line on a plate in the official colour")
@MainActor
struct K83CRouteBadgeOnBoardRowTests {

    private func tokens() -> ThemeTokens {
        var t = ThemeWayfinder.theme.drawnTokens(.light, solid: nil, reduceMotion: false)
        t.colors.boardBackground = .white
        return t
    }

    private func png(_ r: BoardRowModel, _ m: BoardModel, source: ChassisLineColour?, glyphs: GlyphColourMode = .standard) -> Data? {
        let view = CommuterBoardRow(r: r, m: m, c: SlotContext(tokens: tokens(), send: { _ in }))
            .frame(width: 343, alignment: .leading)
            .background(Color.white)
            .environment(\.chassisClock, .fixed(GoldenRender.now))
            .environment(\.chassisStaticLayout, true)
            .environment(\.chassisGlyphColours, glyphs)
            .chassisLineColour(source)
        return GoldenRender.png(view)
    }

    private let busRed: ChassisLineColour = { _, _ in Color(.sRGB, red: 0xDC / 255, green: 0x24 / 255, blue: 0x1F / 255, opacity: 1) }

    @Test func aBusRowDrawsItsRouteOnAPlate() throws {
        let m = try busBoard(nadine486)
        let r = try #require(m.rows.first)
        #expect(r.lineBadgeKey != nil, "a bus row names a route")
        let none = try #require(png(r, m, source: nil)), red = try #require(png(r, m, source: busRed))
        #expect(none != red, "F1: the official colour changed nothing: the row draws no route plate")
    }

    @Test func aBusRowWithAPlateIsTallerThanOneWithout() throws {
        let m = try busBoard(nadine486)
        let r = try #require(m.rows.first)
        let withPlate = try #require(png(r, m, source: busRed).flatMap(GoldenRender.pixels))
        // A plate in the route's red: some pixels are the bus red (the fill) whatever the glyph colours.
        func redPixels(_ img: (w: Int, h: Int, rgba: [UInt8])) -> Int {
            stride(from: 0, to: img.rgba.count, by: 4).filter { i in img.rgba[i] > 190 && img.rgba[i + 1] < 70 && img.rgba[i + 2] < 70 && img.rgba[i + 3] > 200 }.count
        }
        #expect(redPixels(withPlate) > 150, "F1: a red route plate is on the row")
    }

    @Test func anOperatorRowGetsNoPlate() throws {
        let rows = LabData.model(.f05, now: fixtureNow)
        let rail = try #require(rows.rows.first { $0.mode == .nationalRail })
        let none = try #require(png(rail, rows, source: nil)), red = try #require(png(rail, rows, source: busRed))
        #expect(none == red, "F2: National Rail names no line: the colour source changes nothing")
    }

    @Test func themeColoursDrawTheThemesOwnPlate() throws {
        let m = try busBoard(nadine486)
        let r = try #require(m.rows.first)
        let standard = try #require(png(r, m, source: busRed)), theme = try #require(png(r, m, source: busRed, glyphs: .theme))
        let bare = try #require(png(r, m, source: nil, glyphs: .theme))
        #expect(standard != theme, "F3: Standard keeps the official colour, Theme colours draw the theme's own")
        #expect(theme == bare, "Theme colours ignore the source")
    }
}
