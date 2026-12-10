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

// JB, 17 Oct, every theme: the mode glyphs retain their official colours (lines their line colours, buses red) as Classic did; where
// that colour is too close to what the badge sits on, the alternative: the colour as a frame, a white plate, a black glyph.
// The colours come from the app's one palette through `ChassisLineColour` (a source the host sets); the template names no hex.

private extension Color {
    static func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(.sRGB, red: r, green: g, blue: b, opacity: 1) }
}

@Suite("Official colours: how a badge is drawn on its ground (JB, 17 Oct)")
@MainActor
struct OfficialBadgeStyleTests {
    static let busRed = Color.rgb(0xDC / 255, 0x24 / 255, 0x1F / 255)
    static let circleYellow = Color.rgb(1, 0xD3 / 255, 0)
    static let northernBlack = Color.rgb(0, 0, 0)
    static let white = Color.rgb(1, 1, 1)
    static let navy = Color.rgb(0x0E / 255, 0x2A / 255, 0x47 / 255)

    @Test func aColourThatReadsOnItsGroundIsTheFill() {
        // Bus red on white (4.6:1): filled, white glyph.
        #expect(CommuterBadgeStyle.resolve(official: Self.busRed, ground: Self.white, solid: false) == .filled(fill: Self.busRed, ink: .white))
        // Circle yellow on navy: filled, black glyph (the better of the two on yellow).
        #expect(CommuterBadgeStyle.resolve(official: Self.circleYellow, ground: Self.navy, solid: false) == .filled(fill: Self.circleYellow, ink: .black))
    }

    @Test func aColourTooCloseToItsGroundIsTheFramedAlternative() {
        // Circle yellow on white (1.4:1) and Northern black on navy (1.3:1): the colour as a frame, white plate, black glyph.
        #expect(CommuterBadgeStyle.resolve(official: Self.circleYellow, ground: Self.white, solid: false) == .framed(line: Self.circleYellow))
        #expect(CommuterBadgeStyle.resolve(official: Self.northernBlack, ground: Self.navy, solid: false) == .framed(line: Self.northernBlack))
    }

    @Test func noColourOrHighContrastIsThePlainThemeBadge() {
        #expect(CommuterBadgeStyle.resolve(official: nil, ground: Self.white, solid: false) == .plain)
        #expect(CommuterBadgeStyle.resolve(official: Self.busRed, ground: Self.white, solid: true) == .plain, "High Contrast drops the colour")
    }

    /// A glyph is white on its colour as Classic draws it, wherever white reaches 3:1 (DLR 3.06, Victoria 3.3, the river bus 4.0);
    /// black only where it does not (Overground 2.8, Circle yellow). Words (a line number) take the better of the two (4.5:1).
    @Test func aGlyphIsWhiteWhereWhiteReaches3To1() {
        let dlr = Color.rgb(0, 0xA4 / 255, 0xA7 / 255), victoria = Color.rgb(0, 0x98 / 255, 0xD4 / 255), overground = Color.rgb(0xEE / 255, 0x7C / 255, 0x0E / 255)
        #expect(CommuterBadgeStyle.resolve(official: dlr, ground: Self.white, solid: false) == .filled(fill: dlr, ink: .white))
        #expect(CommuterBadgeStyle.resolve(official: victoria, ground: Self.white, solid: false) == .filled(fill: victoria, ink: .white))
        #expect(CommuterBadgeStyle.resolve(official: overground, ground: Self.navy, solid: false) == .filled(fill: overground, ink: .black))
        // Words on DLR (white is 3.06:1, black 6.9:1): the better one, black.
        #expect(CommuterBadgeStyle.resolve(official: dlr, ground: Self.white, solid: false, words: true) == .filled(fill: dlr, ink: .black))
        #expect(CommuterBadgeStyle.resolve(official: Self.busRed, ground: Self.white, solid: false, words: true) == .filled(fill: Self.busRed, ink: .white))
    }

    @Test func contrastIsWCAG() {
        #expect(abs(CommuterContrast.ratio(Self.white, Self.northernBlack) - 21) < 0.01)
        #expect(abs(CommuterContrast.ratio(Self.white, Self.white) - 1) < 0.001)
    }
}

@Suite("Official colours: the host's source reaches the Commuter screens")
@MainActor
struct OfficialBadgeRenderTests {
    typealias S = RenderersSupport

    private func source(_ colour: Color) -> ChassisLineColour { { _, _ in colour } }

    private func png(_ screen: AnyView, _ theme: Theme, source: ChassisLineColour?, _ variant: GoldenVariant = .normal) -> Data? {
        S.png(screen.chassisLineColour(source).environment(\.chassisGlyphColours, .standard), theme, variant)
    }

    /// The station plate and the Find rows draw their glyphs on the source's colour; the trip's header and vehicle badge too.
    @Test func eachBadgeIsDrawnOnTheSourcesColour() throws {
        let red = OfficialBadgeStyleTests.busRed
        let find = AnyView(FindBoardScreen(model: LabData.find(now: S.now), send: { _ in }))
        let screens: [(String, AnyView)] = [("board", AnyView(S.board)), ("find", find), ("trip", AnyView(S.trip))]
        for id in ["wayfinder", "convoy"] {
            let theme = ThemeRegistry.theme(id)
            for (name, screen) in screens {
                let plain = try #require(png(screen, theme, source: nil)), coloured = try #require(png(screen, theme, source: source(red)))
                #expect(plain != coloured, "\(id) \(name): the official colour changed nothing")
            }
        }
    }

    /// A source with no colour for the mode (it returns nil) is the same as no source.
    @Test func aSourceWithNoColourChangesNothing() throws {
        let nothing: ChassisLineColour = { _, _ in nil }
        for screen in [AnyView(S.board), AnyView(S.trip)] {
            let a = try #require(png(screen, S.wayfinder, source: nil)), b = try #require(png(screen, S.wayfinder, source: nothing))
            #expect(a == b)
        }
    }

    /// High Contrast is the solid pair: no official colour in it.
    @Test func highContrastDropsTheOfficialColour() throws {
        let red = source(OfficialBadgeStyleTests.busRed)
        for screen in [AnyView(S.board), AnyView(S.trip)] {
            let a = try #require(png(screen, S.wayfinder, source: nil, .highContrast)), b = try #require(png(screen, S.wayfinder, source: red, .highContrast))
            #expect(a == b)
        }
    }

    /// The env source wins over the process-wide one, and the glyph maps to its mode (neutral to none).
    @Test func theEnvironmentsSourceWinsAndGlyphsMapToModes() {
        let env: ChassisLineColour = { _, _ in .rgb(1, 0, 0) }
        #expect(ChassisOfficial.colour(source: env, mode: .bus) == .rgb(1, 0, 0))
        #expect(ChassisOfficial.colour(source: env, mode: nil) == nil && ChassisOfficial.colour(source: nil, mode: .bus) == nil)
        // The environment's source is the one chosen (the process-wide one is nil in the package's tests).
        #expect(ChassisOfficial.source(env: env)?(nil, .bus) == .rgb(1, 0, 0))
        #expect(ChassisOfficial.source(env: nil) == nil)
        for glyph in StationGlyph.allCases where glyph != .neutral { #expect(glyph.wireMode != nil, "\(glyph)") }
        #expect(StationGlyph.neutral.wireMode == nil && StationGlyph.bus.wireMode == .bus && StationGlyph.tube.wireMode == .tube)
    }
}
