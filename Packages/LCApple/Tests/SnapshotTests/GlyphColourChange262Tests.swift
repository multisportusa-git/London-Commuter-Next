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
@testable import TemplateCommuter
@testable import TemplateLine

// Change 262 (K15): the glyph colour setting. `.standard` (the default; JB 20 Oct) draws the official colours exactly as Classic
// does (a bus red, each line its own colour; a white plate with the line colour as its frame where the colour is too close to the
// ground); `.theme`, set explicitly in these tests, draws every mode glyph and line badge in the theme's own colours. The registry loops below take every template x every theme
// built for it, so a template or theme added later is covered with no edit here.

private func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(.sRGB, red: r, green: g, blue: b, opacity: 1) }

@Suite("Glyph colours: theme or standard, in every template x theme (Change 262)")
@MainActor
struct GlyphColourChange262Tests {
    typealias S = RenderersSupport

    private let red: ChassisLineColour = { _, _ in rgb(0xDC / 255, 0x24 / 255, 0x1F / 255) }
    private let green: ChassisLineColour = { _, _ in rgb(0x00 / 255, 0x84 / 255, 0x3D / 255) }

    private var pairs: [(template: Template, entry: ThemeEntry)] {
        ThemeRegistry.entries.flatMap { entry in
            entry.builtFor.compactMap { id in TemplateRegistry.all.first { $0.id == id }.map { (template: $0, entry: entry) } }
        }
    }

    private var screens: [(String, AnyView)] {
        [("board", AnyView(S.board)), ("trip", AnyView(S.trip)),
         ("find", AnyView(FindBoardScreen(model: LabData.find(now: S.now), send: { _ in })))]
    }

    private func png(_ screen: AnyView, _ template: Template, _ theme: Theme, source: ChassisLineColour?, glyphs: GlyphColourMode,
                     _ variant: GoldenVariant = .normal) -> Data? {
        GoldenRender.png(screen.chassisLineColour(source).look(Look(theme: theme, template: template, glyphColours: glyphs)), variant: variant)
    }

    /// F7: `.theme` ignores the app's colour source in every template x theme x screen: it draws what it drew with no source.
    @Test func themeDrawsTheThemesColoursWhateverTheSource() throws {
        for (template, entry) in pairs {
            for (name, screen) in screens {
                let tag = "\(template.id) x \(entry.theme.id) \(name)"
                let none = try #require(png(screen, template, entry.theme, source: nil, glyphs: .theme), "\(tag)")
                let withRed = try #require(png(screen, template, entry.theme, source: red, glyphs: .theme), "\(tag)")
                #expect(none == withRed, "\(tag): the official colour leaked into the theme setting")
            }
        }
    }

    /// F8: `.standard` draws the official colour: the board, whose header and rows hold the glyph, differs from `.theme` in every
    /// template x theme that draws a colour (Wireframe, the solid test skin, never does), and a different colour is a different picture.
    @Test func standardDrawsTheOfficialColoursInEveryTemplateAndTheme() throws {
        for (template, entry) in pairs where entry.theme.tokens.material != .solid {
            let tag = "\(template.id) x \(entry.theme.id)"
            let board = AnyView(S.board)
            let theme = try #require(png(board, template, entry.theme, source: red, glyphs: .theme), "\(tag)")
            let standard = try #require(png(board, template, entry.theme, source: red, glyphs: .standard), "\(tag)")
            let other = try #require(png(board, template, entry.theme, source: green, glyphs: .standard), "\(tag)")
            #expect(theme != standard, "\(tag): Standard changed nothing on the board")
            #expect(standard != other, "\(tag): Standard ignores the source's colour")
        }
    }

    /// F9: the Line template's three glyph sites (the board header chip, the find row, the trip header chip) each follow it.
    @Test func lineGlyphsFollowTheSetting() throws {
        let line = try #require(TemplateRegistry.all.first { $0.id == .line })
        for entry in ThemeRegistry.entries where entry.builtFor.contains(.line) && entry.theme.tokens.material != .solid {
            for (name, screen) in screens {
                let tag = "line x \(entry.theme.id) \(name)"
                let theme = try #require(png(screen, line, entry.theme, source: red, glyphs: .theme), "\(tag)")
                let standard = try #require(png(screen, line, entry.theme, source: red, glyphs: .standard), "\(tag)")
                #expect(theme != standard, "\(tag): Standard changed nothing")
            }
        }
    }

    /// F10: the Commuter template's board, find and trip glyphs follow it too (it drew official colours whenever a source existed).
    @Test func commuterGlyphsFollowTheSetting() throws {
        for entry in ThemeRegistry.entries where entry.builtFor.contains(.commuter) && entry.theme.tokens.material != .solid {
            for (name, screen) in screens {
                let tag = "commuter x \(entry.theme.id) \(name)"
                let theme = try #require(png(screen, .commuter, entry.theme, source: red, glyphs: .theme), "\(tag)")
                let standard = try #require(png(screen, .commuter, entry.theme, source: red, glyphs: .standard), "\(tag)")
                #expect(theme != standard, "\(tag): Standard changed nothing")
            }
        }
    }

    /// F11: High Contrast is the solid pair: no official colour either way.
    @Test func highContrastDropsTheColourInBothSettings() throws {
        for (template, entry) in pairs {
            for (name, screen) in screens {
                let tag = "\(template.id) x \(entry.theme.id) \(name)"
                let theme = try #require(png(screen, template, entry.theme, source: red, glyphs: .theme, .highContrast), "\(tag)")
                let standard = try #require(png(screen, template, entry.theme, source: red, glyphs: .standard, .highContrast), "\(tag)")
                #expect(theme == standard, "\(tag): High Contrast drew an official colour")
            }
        }
    }

    /// F12: `.standard` with no source (the package's own renders, a mode the app has no colour for) is the theme's look.
    @Test func standardWithNoColourIsTheThemesLook() throws {
        let nothing: ChassisLineColour = { _, _ in nil }
        for (template, entry) in pairs {
            let board = AnyView(S.board)
            let theme = try #require(png(board, template, entry.theme, source: nil, glyphs: .theme))
            #expect(theme == png(board, template, entry.theme, source: nil, glyphs: .standard), "\(template.id) x \(entry.theme.id): no source")
            #expect(theme == png(board, template, entry.theme, source: nothing, glyphs: .standard), "\(template.id) x \(entry.theme.id): nil colour")
        }
    }

    /// F13: the chooser reaches the colour: the pure seam returns the official colour only for `.standard`.
    @Test func theChassisSeamHonoursTheMode() {
        let src: ChassisLineColour = { _, _ in rgb(1, 0, 0) }
        #expect(ChassisOfficial.colour(source: src, glyphs: .standard, mode: .bus) == rgb(1, 0, 0))
        #expect(ChassisOfficial.colour(source: src, glyphs: .theme, mode: .bus) == nil)
        #expect(ChassisOfficial.colour(source: nil, glyphs: .standard, mode: .bus) == nil)
        #expect(ChassisOfficial.colour(source: src, glyphs: .standard, mode: nil) == nil)
    }
}
