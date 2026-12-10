import AppKit
@testable import Domain
@testable import Presentation
@testable import Application
@testable import TestSupport
import CommuterThemes
import Foundation
import SwiftUI
import Testing

// P2-M-1 (J14 phone check, 2026-10-21): on Commuter x Wayfinder the trip map's "Re-centre" pill, which appears once the rider has
// panned, was a dark plate with near-black text, unreadable. `MapStyle` set the pill to `surfaceRaised` with `textPrimary`; for
// Wayfinder `surfaceRaised` is the night plate (#1F2A37-ish, dark) while `textPrimary` is its ink (dark): the pair is only a pair
// in the themes whose raised surface is light. The words on the pill read at 4.5:1 in every theme, in light and dark, whichever
// template shows the map (the pill takes the theme's tokens only: Commuter, Line and Traveler share `MapContent`).

@Suite("P2-M-1: the Re-centre pill reads in every theme")
@MainActor
struct P2M1RecentrePillContrastTests {
    static var themes: [Theme] { ThemeRegistry.entries.map(\.theme) }

    @Test(arguments: [ColorScheme.light, .dark])
    func theWordsReadOnThePillFillInEveryTheme(scheme: ColorScheme) {
        for theme in Self.themes {
            let style = MapStyle(tokens: theme.drawnTokens(scheme, solid: nil, reduceMotion: false))
            let r = CommuterContrast.ratio(style.buttonInk, style.buttonFill)
            #expect(r >= 4.5, "\(theme.id.rawValue) \(scheme): the Re-centre words on the pill are \(String(format: "%.2f", r)):1")
        }
    }

    /// The same, from the pixels of the drawn pill (on magenta, which no theme uses): the pill's fill is its edge-inset colour, and the
    /// words are the pixel furthest from it; it must be 4.5:1 apart.
    private static func drawnContrast(_ theme: Theme, _ scheme: ColorScheme) -> Double? {
        let tokens = theme.drawnTokens(scheme, solid: nil, reduceMotion: false)
        let view = RecentrePill(style: MapStyle(tokens: tokens), tokens: tokens)
            .fixedSize().padding(20)
            .frame(width: GoldenRender.width, alignment: .leading)
            .background(Color(.sRGB, red: 1, green: 0, blue: 1))
        guard let png = GoldenRender.png(view, scheme: scheme), let img = GoldenRender.pixels(png) else { return nil }
        func px(_ x: Int, _ y: Int) -> (Double, Double, Double) {
            let i = (y * img.w + x) * 4
            return (Double(img.rgba[i]), Double(img.rgba[i + 1]), Double(img.rgba[i + 2]))
        }
        func isMagenta(_ x: Int, _ y: Int) -> Bool { let p = px(x, y); return p.0 > 250 && p.1 < 5 && p.2 > 250 }
        var minX = img.w, maxX = 0, minY = img.h, maxY = 0
        for y in 0..<img.h { for x in 0..<img.w where !isMagenta(x, y) {
            minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
        } }
        guard maxX - minX > 40, maxY - minY > 20 else { return nil }
        let midY = (minY + maxY) / 2
        let fill = px(minX + 8, midY)
        func lum(_ p: (Double, Double, Double)) -> Double {
            func lin(_ v: Double) -> Double { let x = v / 255; return x <= 0.03928 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
            return 0.2126 * lin(p.0) + 0.7152 * lin(p.1) + 0.0722 * lin(p.2)
        }
        var best = 1.0
        for y in (minY + 6)...(maxY - 6) { for x in (minX + 10)...(maxX - 10) {
            let a = lum(px(x, y)), b = lum(fill)
            best = max(best, (max(a, b) + 0.05) / (min(a, b) + 0.05))
        } }
        return best
    }

    @Test(arguments: [ColorScheme.light, .dark])
    func theDrawnPillsWordsReadOnItsFill(scheme: ColorScheme) throws {
        for theme in Self.themes {
            let r = try #require(Self.drawnContrast(theme, scheme), "\(theme.id.rawValue) \(scheme): no pill drawn")
            #expect(r >= 4.5, "\(theme.id.rawValue) \(scheme): the drawn Re-centre words are \(String(format: "%.2f", r)):1 on the pill")
        }
    }
}
