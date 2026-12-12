@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import CommuterThemes
import Foundation
import SwiftUI
import Testing
@testable import TokenSkins
@testable import TemplateLine

// Lane N9 (K23): a bus stop's board header is the bus glyph in its official red in EVERY template x theme under Standard glyph
// colours, also when the board has no row (Nadine Street at night: "No departures in the next hour"). PC7 saw a neutral pin in
// Convoy and Grid. The registry loops cover every template and theme built, so one added later is covered with no edit here.

private func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(.sRGB, red: r, green: g, blue: b, opacity: 1) }

@Suite("N9: a bus stop's header glyph is the official bus in every template x theme")
@MainActor
struct BoardHeaderGlyphSnapshotN9Tests {
    private let red: ChassisLineColour = { _, _ in rgb(0xDC / 255, 0x24 / 255, 0x1F / 255) }

    private var pairs: [(template: Template, entry: ThemeEntry)] {
        TestThemes.entries.flatMap { entry in
            entry.builtFor.compactMap { id in TemplateRegistry.all.first { $0.id == id }.map { (template: $0, entry: entry) } }
        }
    }

    /// Nadine Street's board with no row, as the store builds it (the station's id says it is a bus stop).
    private func emptyBusBoard() -> BoardModel {
        let p = StubProvider(boards: [:], caps: .baseline)
        return BoardStore(hub: BoardFeedHub(provider: p, now: { Date() }), provider: p, stationID: "490010146N", stationName: "Nadine Street", modes: "bus", gazetteer: StationGazetteer.bundled, deadlines: HeldDeadlines(), now: { Date() }).model
    }

    /// The same board with the header glyph set by hand (the memberwise init: every other field as the model has it).
    private func board(_ m: BoardModel, glyph: StationGlyph) -> BoardModel {
        BoardModel(station: m.station, tabs: m.tabs, selectedTab: m.selectedTab, filters: m.filters, selectedFilter: m.selectedFilter,
                   content: m.content, platformGroups: m.platformGroups, messages: m.messages, freshness: m.freshness, provider: m.provider,
                   hint: m.hint, expandedRowID: m.expandedRowID, points: m.points, servesOnlyBuses: m.servesOnlyBuses,
                   headerGlyph: glyph, pointKinds: [:])
    }

    private func png(_ model: BoardModel, _ template: Template, _ theme: Theme, glyphs: GlyphColourMode) -> Data? {
        GoldenRender.png(BoardScreen(model: model, send: { _ in }, refresh: {}).chassisLineColour(red)
            .look(Look(theme: theme, template: template, glyphColours: glyphs)))
    }

    @Test func theEmptyBusBoardDrawsTheBusGlyphInEveryTemplateAndTheme() throws {
        let m = emptyBusBoard()
        let bus = board(m, glyph: .bus)
        for (template, entry) in pairs {
            let tag = "\(template.id) x \(entry.theme.id)"
            let drawn = try #require(png(m, template, entry.theme, glyphs: .standard), "\(tag)")
            let expected = try #require(png(bus, template, entry.theme, glyphs: .standard), "\(tag)")
            #expect(drawn == expected, "\(tag): the empty bus board's header is not the bus glyph")
        }
    }

    @Test func theBusGlyphIsTheOfficialColourUnderStandardInEveryTemplateAndTheme() throws {
        let m = emptyBusBoard()
        for (template, entry) in pairs where entry.theme.tokens.material != .solid {
            let tag = "\(template.id) x \(entry.theme.id)"
            let standard = try #require(png(m, template, entry.theme, glyphs: .standard), "\(tag)")
            let theme = try #require(png(m, template, entry.theme, glyphs: .theme), "\(tag)")
            #expect(standard != theme, "\(tag): Standard drew no official colour in the empty bus board's header")
        }
    }
}
