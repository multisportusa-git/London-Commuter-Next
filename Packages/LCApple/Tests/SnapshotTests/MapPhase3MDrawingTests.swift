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
import ThemeWayfinder

// L0 phase 3, lane M, PR 1 (map), the drawn part: R349 (a vehicle placed from TfL's times looks different from one placed from
// the rider's fix) and R336 (the line takes the app's official colour when no host set one in the environment).

@MainActor
private func draw(_ model: TripMapModel?, official: Color? = nil, glyphs: GlyphColourMode = .standard) -> Data? {
    let theme = ThemeWayfinder.theme
    let map = ChassisMap(model: model, tokens: theme.tokens(for: .light)).frame(height: 320)
        .chassisLineColour(official.map { c in { _, _ in c } })
    return GoldenRender.png(map.look(Look(theme: theme, glyphColours: glyphs)), scheme: .light)
}

/// The vehicle's plate alone (no caption, no map): the only thing that differs between two renders is the plate itself.
@MainActor
private func plate(estimated: Bool) -> Data? {
    let style = MapStyle(tokens: ThemeWayfinder.theme.tokens(for: .light), officialLine: nil)
    let mark = MapScene.GlyphMark(point: MapFx.pt(1.5), heading: nil, symbol: "bus.fill", estimated: estimated)
    return GoldenRender.png(GlyphPlate(glyph: mark, style: style, cameraHeading: 0).padding(20).background(Color.white), scheme: .light)
}

@Suite("Lane M PR 1: the map drawing (R349, R336)")
@MainActor
struct MapPhase3MDrawingTests {
    @Test func anEstimatedPlateWearsTheDashedRingAndAMeasuredOneDoesNot() throws {
        // B2 (K27 review): same style, same position, no caption; only `estimated` differs, so it fails if the ring is not drawn.
        let measured = try #require(plate(estimated: false))
        let estimated = try #require(plate(estimated: true))
        let a = try #require(GoldenRender.pixels(measured)), b = try #require(GoldenRender.pixels(estimated))
        #expect(a.rgba.count == b.rgba.count, "the same canvas")
        let differing = zip(a.rgba, b.rgba).filter { $0 != $1 }.count
        #expect(differing > 40, "the ring changes a good number of pixels on the plate, not a stray one")
        #expect(measured == (plate(estimated: false)), "a measured plate is drawn the same every time")
    }

    @Test func theLineTakesTheAppsOfficialColourWhenNoHostSetOneInTheEnvironment() throws {
        let red = Probe.groundRed
        ChassisLineColourSource.current = { _, _ in red }
        defer { ChassisLineColourSource.current = nil }
        let png = try #require(draw(MapFx.model()))
        #expect(Probe.redPixels(png) > 300, "R336: the line and the plate are in the colour the app supplies at launch")
    }

    @Test func aHostsOwnSourceStillWinsOverTheApps() throws {
        let red = Probe.groundRed
        ChassisLineColourSource.current = { _, _ in red }
        defer { ChassisLineColourSource.current = nil }
        let green = Color(.sRGB, red: 0, green: 1, blue: 0)
        let png = try #require(draw(MapFx.model(), official: green))
        #expect(Probe.redPixels(png) == 0)
    }

    // MARK: B1 (K27 review): the glyph colour setting (Change 262) reaches the map

    @Test func underTheStandardSettingTheMapTakesTheOfficialColour() throws {
        let red = Probe.groundRed
        ChassisLineColourSource.current = { _, _ in red }
        defer { ChassisLineColourSource.current = nil }
        let png = try #require(draw(MapFx.model(), glyphs: .standard))
        #expect(Probe.redPixels(png) > 300, "Standard: official colours")
    }

    @Test func underTheThemeSettingTheMapDrawsTheThemesOwnColours() throws {
        let red = Probe.groundRed
        ChassisLineColourSource.current = { _, _ in red }
        defer { ChassisLineColourSource.current = nil }
        let png = try #require(draw(MapFx.model(), glyphs: .theme))
        #expect(Probe.redPixels(png) == 0, "Theme: the line and the plate are the theme's, like every other glyph")
        // A host's own source does not override the rider's setting either.
        let hosted = try #require(draw(MapFx.model(), official: red, glyphs: .theme))
        #expect(Probe.redPixels(hosted) == 0)
    }
}
