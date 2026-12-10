@testable import Presentation
@testable import Application
@testable import Domain
@testable import TestSupport
import Foundation
import SwiftUI
import Testing
import ThemeGrid
import ThemeWayfinder

// Card 4: the amber leg is on the screen (light and dark), only when the rider's GPS and the glyph are not synced, and the dotted GPS dot
// is drawn when the plate is away from the fix. Pixel counts, so the drawing is covered as well as the rules (AmberLegTests).

private let red = Color(.sRGB, red: 0xDC / 255, green: 0x24 / 255, blue: 0x1F / 255)

@MainActor
private func render(_ model: TripMapModel, dark: Bool = false) -> Data? {
    let theme = dark ? ThemeGrid.theme : ThemeWayfinder.theme
    let scene = MapScene.make(model, tokens: theme.tokens(for: dark ? .dark : .light), officialLine: red, now: MapFx.t0)
    return GoldenRender.png(MapSceneDrawing(scene: scene).frame(height: 320), scheme: dark ? .dark : .light)
}

/// Pixels in the amber leg's colour (#FFB400).
@MainActor private func amberPixels(_ png: Data?) -> Int {
    guard let png, let p = GoldenRender.pixels(png) else { return -1 }
    return PixelScan.count(p.rgba) { r, g, b, _ in abs(Int(r) - 255) <= 10 && abs(Int(g) - 180) <= 14 && Int(b) <= 40 }
}

@Suite("Card 4: the amber leg is drawn (pixels)")
@MainActor
struct AmberLegPixelTests {
    private func gps(_ rider: TripMapModel.Rider?) -> TripMapModel {
        MapFx.model(vehicle: .some(MapFx.vehicle(at: 1.5, basis: .riderGPS, source: .fromYourGPS, fixAge: 3)), rider: rider)
    }
    private func dot(at i: Double) -> TripMapModel.Rider { TripMapModel.Rider(point: MapFx.pt(i), accuracy: 10, asOf: MapFx.t0, style: .dot) }
    private func halo() -> TripMapModel.Rider { TripMapModel.Rider(point: MapFx.pt(1.5), accuracy: 10, asOf: MapFx.t0, style: .halo) }

    @Test func syncedDrawsNoAmberAndNotSyncedDoes() {
        #expect(amberPixels(render(gps(halo()))) == 0, "tracked and synced: the legacy plate only")
        // The verified point is well behind the glyph: the leg from 0.5 to the next stop (point 2) is long enough to show beside the plate, the
        // direction badge and the stop dot, which cover the last ~0.3 of a point (a dot at 1.7 left 0 amber pixels in the render).
        #expect(amberPixels(render(gps(dot(at: 0.5)))) > 150, "H2: a verified point the glyph is not synced with")
        #expect(amberPixels(render(MapFx.model())) > 150, "H1: estimated, no verified point")
    }

    @Test func theAmberLegIsDrawnOnADarkGroundToo() {
        #expect(amberPixels(render(gps(dot(at: 0.5)), dark: true)) > 150)
        #expect(amberPixels(render(MapFx.model(), dark: true)) > 150)
        #expect(amberPixels(render(gps(halo()), dark: true)) == 0)
    }

    @Test func theDottedGPSDotIsDrawnWhenThereIsAVerifiedPointTheGlyphIsNotSyncedWith() throws {
        // The same scene twice: as the rules make it (the dotted GPS dot on the verified point) and rebuilt with only that one flag off (the
        // plain blue dot). If the drawing never drew the dotted dot the two pictures would be the same bytes.
        let theme = ThemeWayfinder.theme
        let scene = MapScene.make(gps(dot(at: 0.5)), tokens: theme.tokens(for: .light), officialLine: red, now: MapFx.t0)
        let mark = try #require(scene.rider)
        #expect(scene.mode == .gps && mark.gpsDot, "the rules give the dotted dot here")
        func picture(gpsDot: Bool) throws -> Data {
            let m = MapScene.RiderMark(point: mark.point, accuracy: mark.accuracy, halo: mark.halo, gpsDot: gpsDot)
            let s = MapScene(passed: scene.passed, ahead: scene.ahead, amber: scene.amber, mode: scene.mode, isChords: scene.isChords, stops: scene.stops,
                             glyph: scene.glyph, rider: m, lines: scene.lines, framing: scene.framing, followPoints: scene.followPoints, style: scene.style)
            return try #require(GoldenRender.png(MapSceneDrawing(scene: s).frame(height: 320), scheme: .light))
        }
        let dotted = try picture(gpsDot: true), plain = try picture(gpsDot: false)
        #expect(dotted == (try picture(gpsDot: true)), "the render is deterministic")
        #expect(dotted != plain, "the dotted GPS dot is drawn, and it is not the plain blue dot")
        // And the synced scene has no dotted dot to draw.
        let synced = MapScene.make(gps(halo()), tokens: theme.tokens(for: .light), officialLine: red, now: MapFx.t0)
        #expect(synced.rider?.gpsDot == false)
    }
}
