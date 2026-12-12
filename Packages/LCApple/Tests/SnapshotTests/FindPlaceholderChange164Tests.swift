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
import Testing
@testable import TemplateLine
@testable import ThemeGrid

// Change 164: the find field's placeholder ("Station name or code") in Line's find screen. Line passed the field no
// colour, so the phone drew the SYSTEM placeholder (placeholderText: under 2:1 on a white card in light, and never the
// theme's colour) and a static render the prompt at 60% opacity. Line now passes the theme's readable secondary text
// colour on the field's card: its secondary where that reads at 4.5:1 on the card, else its primary.
//
// The placeholder is isolated by drawing the same screen twice: once with the field empty (the placeholder shows) and once
// with a single space typed (no placeholder, nothing visible). The pixels that differ are the placeholder's; each is
// compared with the same pixel of the second render (the field's own fill, whatever drew it).

@Suite("Change 164: Line's find placeholder is the theme's readable secondary")
@MainActor
struct FindPlaceholderChange164Tests {
    /// "template/theme": Line in every registered theme, and Grid's own skins-only skin (its find field is Grid's).
    nonisolated static let looks = ["line/wayfinder", "line/wireframe", "line/convoy", "line/grid", "skins-only/grid"]

    static func look(_ id: String) -> Look {
        let parts = id.split(separator: "/").map(String.init)
        return Look(theme: TestThemes.theme(parts[1]), template: TemplateRegistry.orSkinsOnly(parts[0]))
    }

    static func model(query: String) -> FindBoardModel {
        FindBoardModel.make(query: query, results: .empty(Reason("noQuery")), favourites: [], nearby: [], favouriteIDs: [],
                            now: LineProbe.now)
    }

    static func screen(_ query: String, look: Look) -> AnyView {
        AnyView(FindBoardScreen(model: model(query: query), send: { _ in }).look(look))
    }

    typealias RGB = (Double, Double, Double)

    static func rgb(_ c: Color) -> RGB {
        let s = NSColor(c).usingColorSpace(.sRGB) ?? .black
        return ((s.redComponent * 255).rounded(), (s.greenComponent * 255).rounded(), (s.blueComponent * 255).rounded())
    }

    /// The colour the placeholder must be drawn in: the theme's secondary if it reads at 4.5:1 on the card, else primary.
    static func expected(_ tokens: ThemeTokens) -> RGB {
        let c = tokens.colors
        return C149.contrast(rgb(c.textSecondary), rgb(c.surface)) >= 4.5 ? rgb(c.textSecondary) : rgb(c.textPrimary)
    }

    struct Placeholder { let contrast: Double, distance: Double, pixels: Int, ink: RGB }

    /// The placeholder's pixels: the 10% of the differing pixels that differ most (the strokes, not anti-aliased edges).
    /// `contrast` is their median contrast with the fill under them; `distance` their median distance (sum of channels)
    /// from `colour`.
    static func placeholder(empty: C149.Image, typed: C149.Image, colour: RGB) -> Placeholder {
        precondition(empty.w == typed.w && empty.h == typed.h)
        var diffs: [(delta: Double, x: Int, y: Int)] = []
        for y in 0..<empty.h {
            for x in 0..<empty.w {
                let a = empty.rgb(x, y), b = typed.rgb(x, y)
                let delta = abs(a.0 - b.0) + abs(a.1 - b.1) + abs(a.2 - b.2)
                if delta > 24 { diffs.append((delta, x, y)) }
            }
        }
        guard !diffs.isEmpty else { return Placeholder(contrast: 0, distance: .infinity, pixels: 0, ink: (0, 0, 0)) }
        let strokes = diffs.sorted { $0.delta > $1.delta }.prefix(max(1, diffs.count / 10))
        let contrasts = strokes.map { C149.contrast(empty.rgb($0.x, $0.y), typed.rgb($0.x, $0.y)) }.sorted()
        let distances = strokes.map { s -> Double in
            let p = empty.rgb(s.x, s.y)
            return abs(p.0 - colour.0) + abs(p.1 - colour.1) + abs(p.2 - colour.2)
        }.sorted()
        let first = strokes.first!
        return Placeholder(contrast: contrasts[contrasts.count / 2], distance: distances[distances.count / 2], pixels: diffs.count,
                           ink: empty.rgb(first.x, first.y))
    }

    static func image(_ png: Data?) throws -> C149.Image {
        let p = try #require(png.flatMap { GoldenRender.pixels($0) })
        return C149.Image(w: p.w, h: p.h, px: p.rgba)
    }

    static func check(_ p: Placeholder, _ what: String) {
        #expect(p.pixels > 50, "\(what): no placeholder drawn (\(p.pixels) px)")
        #expect(p.contrast >= 4.5, "\(what): placeholder \(String(format: "%.2f", p.contrast)):1")
        #expect(p.distance <= 30, "\(what): placeholder drawn in \(p.ink), not the theme's readable secondary (off by \(p.distance))")
    }

    /// Theme Lab and the P0 renders draw the field as its text (a live field cannot be rendered to a PNG).
    @Test(arguments: looks)
    func thePlaceholderIsTheThemesReadableSecondaryInAStaticRender(_ name: String) throws {
        let look = Self.look(name)
        let empty = try Self.image(LineProbe.draw(Self.screen("", look: look), theme: look.theme, template: look.template).png)
        let typed = try Self.image(LineProbe.draw(Self.screen(" ", look: look), theme: look.theme, template: look.template).png)
        Self.check(Self.placeholder(empty: empty, typed: typed, colour: Self.expected(look.theme.tokens)), "\(name) static")
    }

    /// The live field, in system light and dark: the colour of the form the theme draws in that appearance (a one-form
    /// theme's own whatever the system is set to; Wayfinder and Convoy's Night form in dark, KD-1 / KD-2).
    @Test(arguments: looks)
    func thePlaceholderIsTheThemesReadableSecondaryOnTheLiveField(_ name: String) throws {
        let look = Self.look(name)
        let file = name.replacingOccurrences(of: "/", with: "-")
        for (appearance, tag, form) in [(NSAppearance.Name.aqua, "light", Appearance.light), (.darkAqua, "dark", .dark)] {
            let empty = try C149.hosted(Self.screen("", look: look), appearance: appearance, name: "c164-\(file)-\(tag)-empty")
            let typed = try C149.hosted(Self.screen(" ", look: look), appearance: appearance, name: "c164-\(file)-\(tag)-typed")
            Self.check(Self.placeholder(empty: empty, typed: typed, colour: Self.expected(look.theme.tokens(for: form))), "\(name) live \(tag)")
        }
    }

    /// A phone with Reduce Transparency on: the live field draws the solid black and white form. These are the colours GitHub's machine,
    /// which has that setting on, gave the test above before the harness stopped taking it from the Mac.
    @Test func withReduceTransparencyTheLiveFieldIsSolidBlackOrWhite() throws {
        let look = Self.look("line/wayfinder")
        for (appearance, ink) in [(NSAppearance.Name.aqua, 0.0), (.darkAqua, 255.0)] {
            let drawn = try ["", " "].map { try C149.hosted(Self.screen($0, look: look), appearance: appearance, reduceTransparency: true, name: "c164-solid") }
            let p = Self.placeholder(empty: drawn[0], typed: drawn[1], colour: (ink, ink, ink))
            #expect(p.pixels > 50 && p.distance == 0, "\(appearance.rawValue): drawn in \(p.ink)")
        }
    }
}
