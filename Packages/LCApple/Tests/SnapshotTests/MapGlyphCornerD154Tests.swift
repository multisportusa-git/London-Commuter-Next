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
#if canImport(MapKit)
import MapKit
#endif

// D154: the Re-centre and Expand glyphs are drawn plain (no system bezel round the 44 pt faces), and the map's fitted area
// starts below the glyph row, so no stop, label, line, glyph or rider sits under them. One constant (`glyphRowClearance`), one rule
// (`MapSceneDrawing.top`), three fitters (the drawing, the live map's fit, the live map's follow box).

private let tileWidth: CGFloat = 390
private let clearance = ChassisMap.glyphRowClearance

/// The tile as the golden environment draws it: the drawing (fixed clock), both glyphs (an Expand binding is in the environment).
@MainActor
private func tile(_ model: TripMapModel?, height: CGFloat) -> Data? {
    let theme = ThemeWayfinder.theme
    let map = ChassisMap(model: model, tokens: theme.tokens(for: .light)).frame(height: height)
        .environment(\.chassisMapExpanded, .constant(false))
    return GoldenRender.png(map.look(Look(theme: theme)), scheme: .light)
}

/// RGBA of the pixel at a point (the render is 2 px per point).
private func rgba(_ p: (w: Int, h: Int, rgba: [UInt8]), x: CGFloat, y: CGFloat) -> [UInt8] {
    let i = (Int((y * 2).rounded(.down)) * p.w + Int((x * 2).rounded(.down))) * 4
    return Array(p.rgba[i..<i + 4])
}

/// Where the two faces sit on a 390 pt tile: 44 pt squares under Space.s of top padding, 30 pt of trailing padding, Re-centre to Expand's left.
private let faceRects: (expand: CGRect, recentre: CGRect) = {
    let size = ChassisMap.glyphFaceSize, top = clearance - size
    let expand = CGRect(x: tileWidth - 30 - size, y: top, width: size, height: size)
    return (expand, expand.offsetBy(dx: -(size + 4), dy: 0))
}()

@Suite("D154: the glyph corner")
@MainActor
struct GlyphCornerD154Tests {
    /// Every place the scene draws something, as lat/lon.
    private func drawn(_ scene: MapScene) -> [GeoPoint] {
        var all = scene.stops.map(\.point) + scene.linePoints
        if let glyph = scene.glyph { all.append(glyph.point) }
        if let rider = scene.rider { all.append(rider.point) }
        return all
    }

    // (a) the fit: nothing the scene draws projects above the glyph row, on every fixture at every tile height.
    @Test func everythingTheSceneDrawsIsFittedBelowTheGlyphRow() throws {
        let tokens = ThemeWayfinder.theme.tokens(for: .light)
        for fixture in MapFixture.allCases {
            let model = try #require(MapFixtures.make(fixture, now: MapFixtures.referenceNow), "\(fixture)")
            let scene = MapScene.make(model, tokens: tokens, now: MapFixtures.referenceNow)
            for height in [240, 340, 480, 680] as [CGFloat] {
                let proj = try #require(MapSceneDrawing.projection(scene, size: CGSize(width: tileWidth, height: height), topInset: clearance),
                                        "\(fixture) \(height)")
                let points = drawn(scene)
                #expect(!points.isEmpty, "\(fixture) \(height)")
                for p in points {
                    let at = proj.point(p)
                    #expect(at.y >= clearance, "\(fixture) at \(height): a point at y = \(at.y) is under the glyph row (\(clearance))")
                    #expect(at.y <= height && at.x >= 0 && at.x <= tileWidth, "\(fixture) at \(height): and it is inside the tile")
                }
            }
        }
    }

    // (b) the bezel: the pixels just outside each face (left, top, bottom edge midpoints) are the map's ground.
    @Test func theGlyphFacesHaveNoBezelRoundThem() throws {
        let png = try #require(tile(MapFx.model(route: nil, stops: [], vehicle: .some(nil)), height: 340))
        let p = try #require(GoldenRender.pixels(png))
        #expect(p.w == 780 && p.h == 680)
        let ground = rgba(p, x: 10, y: 330)
        // Expand: x 316..360; Re-centre: x 268..312 (trailing 30, 4 between); both y 8..52. Three points outside the left, top and
        // bottom edge midpoints.
        let faces = faceRects
        for (name, face) in [("Expand", faces.expand), ("Re-centre", faces.recentre)] {
            #expect(rgba(p, x: face.minX - 3, y: face.midY) == ground, "\(name): left of the face")
            #expect(rgba(p, x: face.midX, y: face.minY - 3) == ground, "\(name): above the face")
            #expect(rgba(p, x: face.midX, y: face.maxY + 3) == ground, "\(name): below the face")
            // And the face is drawn (the check above is not passing on an empty corner).
            #expect(rgba(p, x: face.midX, y: face.midY) != ground, "\(name): the face is there")
        }
    }

    // (c) the wiring: ChassisMap gives the drawing the clearance, so the strip above the fit is ground outside the two faces.
    @Test func theTileLeavesTheGlyphRowClearOfTheMap() throws {
        let model = try #require(MapFixtures.make(.estimated, now: MapFixtures.referenceNow))
        let png = try #require(tile(model, height: 340))
        let p = try #require(GoldenRender.pixels(png))
        let ground = rgba(p, x: 10, y: 330)
        var stray = 0
        for py in 0..<Int(clearance * 2) {
            for px in 0..<p.w {
                let x = CGFloat(px) / 2, y = CGFloat(py) / 2
                let onFace = [faceRects.expand, faceRects.recentre].contains { $0.insetBy(dx: -1, dy: -1).contains(CGPoint(x: x, y: y)) }
                if onFace { continue }
                if rgba(p, x: x, y: y) != ground { stray += 1 }
            }
        }
        #expect(stray == 0, "\(stray) pixels above y = \(clearance) outside the glyph faces are not the ground")
    }

    // (e) the live map's wiring, which the SwiftUI drawing tests above do not reach (the MKMapView path is the one JB sees on the
    // phone). A source check, as `MapPhase3MTests.bothDrawersTakeTheirRingFromTheSameDescription` does: the call sites that make
    // the live map fit and follow below the glyph row.
    @Test func theLiveMapIsFittedAndFollowedBelowTheGlyphRow() throws {
        let dir = try SourceTree.layer("Presentation/Map")   // rk: shared locator
        let chassis = try String(contentsOf: dir.appendingPathComponent("ChassisMap.swift"), encoding: .utf8)
        let host = try String(contentsOf: dir.appendingPathComponent("ChassisMapHost.swift"), encoding: .utf8)
        func count(_ needle: String, in text: String) -> Int { text.components(separatedBy: needle).count - 1 }
        let rule = "let t = MapSceneDrawing.top(height: map.bounds.height, topInset: topInset)"
        // The host receives the constant from the one place that builds it, and hands it to its Coordinator.
        #expect(chassis.contains("focus: model.focus(openKey: stopExpansion?.openKey), topInset: ChassisMap.glyphRowClearance)"),
                "ChassisMap gives ChassisMapHost topInset: ChassisMap.glyphRowClearance")
        #expect(host.contains("c.topInset = topInset"), "the host passes it to the Coordinator")
        // Both camera paths read the one rule.
        #expect(count(rule, in: host) == 2, "move() and followCamera each take t from MapSceneDrawing.top")
        // move(): the fitted rect keeps clear of the row.
        #expect(host.contains("map.setVisibleMapRect(rect, edgePadding: UIEdgeInsets(top: t, left: 0, bottom: 0, right: 0), animated: animated)"),
                "move() fits the rect with the top inset")
        // followCamera: the comfort box starts below the row, and the decision is given the same t.
        #expect(host.contains("let visible = (x: 0.0, y: Double(t), width: Double(map.bounds.width), height: Double(map.bounds.height - t))"),
                "the follow box starts at y: t")
        #expect(host.contains("MapGlide.followMove(") && host.contains("height: Double(map.bounds.height), top: Double(t))"),
                "followCamera calls MapGlide.followMove with t")
    }

    // (d) the rule and the live map's rect.
    @Test func theTopInsetIsGivenUpOnlyByATileTallEnoughToSpareIt() {
        #expect(MapSceneDrawing.top(height: 240, topInset: 52) == 52)
        #expect(MapSceneDrawing.top(height: 100, topInset: 52) == 0)
        #expect(MapSceneDrawing.top(height: 104, topInset: 52) == 0, "a tile of twice the inset is not given up")
        #expect(MapSceneDrawing.top(height: 240, topInset: -5) == 0 && MapSceneDrawing.top(height: .nan, topInset: 52) == 0)
    }

    #if canImport(MapKit)
    /// The rect covers the same place as the region (not only a finite, positive one): its NW and SE corners are the region's.
    /// Coverage of `GeoRegion.mapRect`, which this change adds (its red-first run is the stub that returned nil).
    @Test func aMapRectCoversTheRegionItCameFrom() throws {
        let london = GeoRegion(latitude: 51.5, longitude: -0.1, latitudeDelta: 0.05, longitudeDelta: 0.08)
        let rect = try #require(london.mapRect)
        let nw = MKMapPoint(x: rect.minX, y: rect.minY).coordinate, se = MKMapPoint(x: rect.maxX, y: rect.maxY).coordinate
        #expect(abs(nw.latitude - 51.525) < 1e-6 && abs(nw.longitude - (-0.14)) < 1e-6, "NW \(nw)")
        #expect(abs(se.latitude - 51.475) < 1e-6 && abs(se.longitude - (-0.06)) < 1e-6, "SE \(se)")
        let middle = MKMapPoint(x: rect.midX, y: rect.midY).coordinate
        #expect(abs(middle.latitude - 51.5) < 0.05 * 0.01 && abs(middle.longitude - (-0.1)) < 1e-6, "centre \(middle)")
        // A region past the map's limits is clamped to them, never beyond.
        let tall = GeoRegion(latitude: 80, longitude: 175, latitudeDelta: 30, longitudeDelta: 30)
        let big = try #require(tall.mapRect)
        let top = MKMapPoint(x: big.minX, y: big.minY).coordinate
        #expect(abs(top.latitude - 85) < 1e-6, "clamped: \(top)")
        #expect(big.maxX <= MKMapRect.world.maxX + 1e-6 && big.minY >= 0, "clamped: \(big)")
    }

    @Test func aRegionIsAMapRect() {
        let london = GeoRegion(latitude: 51.5, longitude: -0.1, latitudeDelta: 0.05, longitudeDelta: 0.08)
        let whole = GeoRegion(latitude: 0, longitude: 0, latitudeDelta: 180, longitudeDelta: 360)
        for region in [london, whole] {
            let rect = region.mapRect
            #expect(rect != nil, "\(region)")
            if let rect {
                #expect(rect.size.width.isFinite && rect.size.height.isFinite && rect.size.width > 0 && rect.size.height > 0, "\(region)")
                #expect(rect.origin.x.isFinite && rect.origin.y.isFinite, "\(region)")
            }
        }
        let bad = GeoRegion(latitude: .nan, longitude: 0, latitudeDelta: 1, longitudeDelta: 1)
        #expect(bad.mapRect == nil && GeoRegion(latitude: 0, longitude: 0, latitudeDelta: 0, longitudeDelta: 1).mapRect == nil)
    }
    #endif
}
