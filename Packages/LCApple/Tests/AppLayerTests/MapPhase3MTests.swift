@testable import Presentation
@testable import Application
@testable import Domain
@testable import TestSupport
import Foundation
import SwiftUI
import Testing
@testable import ThemeGrid
@testable import ThemeWayfinder

// L0 phase 3, lane M, PR 1 (map): R349 (an estimated vehicle is never drawn as a measured one), R348 (an official line colour
// is never invisible on the tiles, the glyph reads on its plate). Each test failed first (the PR description lists how).

private func hex(_ rgb: Int) -> Color {
    Color(.sRGB, red: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
}

/// The official colours the map can be handed (TransitPalette's table): buses, every Underground line, Overground, DLR, Elizabeth,
/// tram, river bus.
private let officialColours: [(name: String, colour: Color)] = [
    ("bus", hex(0xDC241F)), ("bakerloo", hex(0xB36305)), ("central", hex(0xE32017)), ("circle", hex(0xFFD300)),
    ("district", hex(0x00782A)), ("hammersmith", hex(0xF3A9BB)), ("jubilee", hex(0xA0A5A9)), ("metropolitan", hex(0x9B0056)),
    ("northern", hex(0x000000)), ("piccadilly", hex(0x003688)), ("victoria", hex(0x0098D4)), ("waterloo", hex(0x95CDBA)),
    ("elizabeth", hex(0x6950A1)), ("dlr", hex(0x00AFAD)), ("overground", hex(0xEE7C0E)), ("tram", hex(0x66CC00)),
    ("riverbus", hex(0x00A4A7)),
]

@Suite("Lane M PR 1: the map's glyph and line (R349, R348)")
@MainActor
struct MapPhase3MTests {
    private func scene(_ m: TripMapModel?, tokens: ThemeTokens = ThemeWayfinder.theme.tokens(for: .light), official: Color? = nil) -> MapScene {
        MapScene.make(m, tokens: tokens, officialLine: official, now: MapFx.t0)
    }

    // MARK: R349

    @Test func aGlyphPlacedFromTfLsTimesIsMarkedEstimated() {
        let interpolated = scene(MapFx.model(vehicle: .some(MapFx.vehicle(basis: .interpolated, source: .estimated))))
        #expect(interpolated.glyph?.estimated == true, "TfL gives times, not places")
        let carried = scene(MapFx.model(vehicle: .some(MapFx.vehicle(basis: .tunnelCarry, source: .estimated, fixAge: 40))))
        #expect(carried.glyph?.estimated == true, "carried on through a tunnel is still not measured")
    }

    @Test func aGlyphPlacedFromTheRidersOwnFixIsNotEstimated() {
        for basis in [VehicleMapPosition.Basis.riderGPS, .riderHeld] {
            let s = scene(MapFx.model(vehicle: .some(MapFx.vehicle(basis: basis, source: .fromYourGPS, fixAge: 3))))
            #expect(s.glyph?.estimated == false, "\(basis)")
        }
    }

    @Test func theSourceLineStillComesWithEveryVehicle() {
        for v in [MapFx.vehicle(), MapFx.vehicle(basis: .riderGPS, source: .fromYourGPS, fixAge: 3)] {
            let s = scene(MapFx.model(vehicle: .some(v)))
            #expect(s.glyph != nil && s.lines.first != nil && s.lines.first?.key != .mapSourceNone, "a vehicle always says how it was placed")
        }
    }

    // MARK: R348

    @Test(arguments: officialColours.map { $0.name })
    func theGlyphReadsOnItsPlateInEveryOfficialColour(_ name: String) throws {
        let colour = try #require(officialColours.first { $0.name == name }).colour
        let style = scene(MapFx.model(), official: colour).style
        let r = CommuterContrast.ratio(style.plateInk, style.plateFill)
        #expect(r >= 4.5, "\(name): the glyph on its plate is \(String(format: "%.2f", r)):1")
    }

    @Test func theLineIsNeverInvisibleOnTheTiles() throws {
        let light = ThemeWayfinder.theme.tokens(for: .light), dark = ThemeGrid.theme.tokens(for: .dark)
        for (tokens, label) in [(light, "light"), (dark, "dark")] {
            for (name, colour) in officialColours {
                let style = scene(MapFx.model(), tokens: tokens, official: colour).style
                let lineOnGround = CommuterContrast.ratio(style.line, style.ground)
                let casingOnGround = CommuterContrast.ratio(style.casing, style.ground)
                #expect(lineOnGround >= 3 || casingOnGround >= 3,
                        "\(name) on \(label) tiles: line \(String(format: "%.2f", lineOnGround)):1, casing \(String(format: "%.2f", casingOnGround)):1")
            }
        }
    }

    @Test func aLineThatReadsOnTheTilesKeepsTheGroundForACasing() {
        let style = scene(MapFx.model(), official: hex(0xDC241F)).style
        #expect(style.casing == style.ground, "the usual halo is untouched")
        let theme = scene(MapFx.model()).style
        #expect(theme.casing == theme.ground && theme.plateFrame == ThemeWayfinder.theme.tokens(for: .light).colors.accent,
                "no official colour: the theme's own accent is the plate's frame (card 4)")
    }

    // MARK: B1 (K27 review): the glyph colour setting (Change 262)

    @Test func theMapsOfficialLineFollowsTheGlyphColourSetting() {
        let red = hex(0xDC241F), host = hex(0x00782A)
        let model = MapFx.model()
        let app: ChassisLineColour = { _, _ in red }, hosted: ChassisLineColour = { _, _ in host }
        ChassisLineColourSource.current = app
        defer { ChassisLineColourSource.current = nil }
        #expect(MapContent.officialLine(env: nil, glyphs: .standard, model: model) == red, "Standard: the app's official colour")
        #expect(MapContent.officialLine(env: hosted, glyphs: .standard, model: model) == host, "a host's source still wins")
        #expect(MapContent.officialLine(env: nil, glyphs: .theme, model: model) == nil, "Theme: the theme's own colours")
        #expect(MapContent.officialLine(env: hosted, glyphs: .theme, model: model) == nil, "Theme beats a host's source too")
    }

    // MARK: B2 (K27 review): one description of the ring, drawn by SwiftUI and by the MKMapView host

    @Test func onlyAnEstimatedGlyphHasARing() {
        let style = scene(MapFx.model()).style
        let mark = { (e: Bool) in MapScene.GlyphMark(point: MapFx.pt(1), heading: nil, symbol: "bus.fill", estimated: e) }
        #expect(mark(false).ring(style: style) == nil, "measured: no ring")
        let ring = mark(true).ring(style: style)
        #expect(ring != nil, "estimated: a ring")
        #expect(ring?.dash == [4, 3] && ring?.lineWidth == 1.5 && ring?.inset == style.plateFrameWidth + 1, "dashed, 1.5 pt, 1 pt inside the 3 pt frame")
        #expect(ring?.colour == style.plateInk, "in the glyph's ink, which reads on the plate")
    }

    @Test func bothDrawersTakeTheirRingFromTheSameDescription() throws {
        let host = try SourceTree.read("ChassisMapHost.swift")
        let drawing = try SourceTree.read("MapSceneDrawing.swift")
        #expect(host.contains("a.mark.ring(style: s)"), "the MKMapView host reads the ring from the glyph mark")
        #expect(host.contains("estimatedRing.isHidden = ring == nil"), "and hides it for a measured place")
        #expect(drawing.contains("glyph.ring(style: style)"), "the SwiftUI drawing reads the same")
    }

    #if canImport(UIKit)
    @Test func theMapKitGlyphViewShowsTheDashedRingOnlyForAnEstimatedPlace() throws {
        let style = scene(MapFx.model()).style
        func view(estimated: Bool) -> (GlyphAnnotationView, GlyphAnnotation) {
            let mark = MapScene.GlyphMark(point: MapFx.pt(1), heading: nil, symbol: "bus.fill", estimated: estimated)
            let a = GlyphAnnotation(mark: mark, halo: false, style: style)
            let v = GlyphAnnotationView(annotation: a, reuseIdentifier: nil)
            v.refresh()
            return (v, a)
        }
        func rings(_ v: GlyphAnnotationView) -> [CAShapeLayer] {
            func walk(_ l: CALayer) -> [CAShapeLayer] {
                ((l as? CAShapeLayer).map { $0.lineDashPattern != nil ? [$0] : [] } ?? []) + (l.sublayers ?? []).flatMap(walk)
            }
            return walk(v.layer)
        }
        let (estimatedView, a) = view(estimated: true)
        let ring = try #require(rings(estimatedView).first, "the view carries a dashed layer")
        #expect(!ring.isHidden && ring.lineDashPattern == [4, 3] && ring.lineWidth == 1.5, "estimated: the ring shows")
        let (measuredView, _) = view(estimated: false)
        let hidden = try #require(rings(measuredView).first)
        #expect(hidden.isHidden, "measured: the ring is hidden")
        // A measured place that becomes estimated (and back) on the same view redraws.
        a.mark = MapScene.GlyphMark(point: a.mark.point, heading: nil, symbol: a.mark.symbol, estimated: false)
        estimatedView.refresh()
        let flipped = try #require(rings(estimatedView).first)
        #expect(flipped.isHidden, "a flip to measured hides it")
    }
    #endif
}
