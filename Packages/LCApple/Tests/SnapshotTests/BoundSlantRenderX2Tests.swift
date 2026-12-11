import AppKit
@testable import Domain
@testable import Presentation
@testable import Application
@testable import TestSupport
import Foundation
import ImageIO
import SwiftUI
import Testing
import ThemeConvoy
import ThemeGrid
import ThemeWayfinder

// X2 (JB decision 6): proof in pixels. Vertical bars ("IIII") drawn upright lean 0 px between the top and the bottom of
// the glyphs; drawn through `boundItalic()` in Convoy's and Grid's own faces they lean right, as the system italic does
// in Wayfinder. Failure modes: the slant is not applied (custom face stays upright: X2-1); the system path loses its
// italic (X2-5).

@MainActor
enum BoundLean {
    static func of(_ view: some View) -> Double? { lean(view) }
}

@MainActor
private func lean(_ view: some View) -> Double? {
    guard let png = GoldenRender.png(view.padding(8).foregroundStyle(.black).frame(maxWidth: .infinity, alignment: .leading)),
          let px = GoldenRender.pixels(png) else { return nil }
    var rows: [(y: Int, sum: Double, n: Int)] = []
    for y in 0..<px.h {
        var sum = 0.0, n = 0
        for x in 0..<px.w where px.rgba[(y * px.w + x) * 4 + 3] > 128 { sum += Double(x); n += 1 }
        if n > 0 { rows.append((y, sum, n)) }
    }
    guard rows.count >= 10 else { return nil }
    let band = max(2, rows.count * 3 / 10)
    func centroid(_ r: ArraySlice<(y: Int, sum: Double, n: Int)>) -> Double { r.reduce(0) { $0 + $1.sum } / Double(r.reduce(0) { $0 + $1.n }) }
    return centroid(rows.prefix(band)) - centroid(rows.suffix(band))
}

@Suite("X2: the slanted bound, drawn (JB decision 6)")
@MainActor
struct BoundSlantRenderX2Tests {
    private func proof(_ role: TypeRole, in theme: Theme) throws -> (plain: Double, slanted: Double) {
        let plain = try #require(lean(Text("IIII").role(role).environment(\.theme, theme)))
        let slanted = try #require(lean(Text("IIII").boundItalic().role(role).environment(\.theme, theme)))
        return (plain, slanted)
    }

    @Test func convoyLeansRight() throws {
        _ = FontRegistry.shared.register(ThemeConvoy.theme.fonts)
        let r = try proof(ThemeConvoy.theme.tokens.type.body, in: ThemeConvoy.theme)
        #expect(abs(r.plain) < 0.75, "upright bars do not lean: \(r.plain)")
        #expect(r.slanted - r.plain > 1.5, "X2-1: Nunito slanted \(r.slanted) vs upright \(r.plain)")
    }

    @Test func gridLeansRight() throws {
        _ = FontRegistry.shared.register(ThemeGrid.theme.fonts)
        let r = try proof(ThemeGrid.theme.tokens.type.body, in: ThemeGrid.theme)
        #expect(abs(r.plain) < 0.75, "\(r.plain)")
        #expect(r.slanted - r.plain > 1.5, "X2-1: Titillium Web slanted \(r.slanted) vs upright \(r.plain)")
    }

    /// K32 review finding 1: the call-site shapes the skins-only board and the Commute screen really use: another role above, the text
    /// then set in a role's font by hand (`.font(caption.font)`), with no `.role` on the text itself.
    @Test func theBoundLeansWhenTheTextIsSetInARolesFontUnderAnotherRole() throws {
        for (name, theme) in [("Convoy", ThemeConvoy.theme), ("Grid", ThemeGrid.theme)] {
            _ = FontRegistry.shared.register(theme.fonts)
            let t = theme.tokens.type
            for (roleName, role) in [("caption", t.caption), ("body", t.body), ("numerals", t.numerals)] {
                func lean(bound: Bool) throws -> Double {
                    let text = bound ? AnyView(Text("IIII").boundItalic()) : AnyView(Text("IIII"))
                    return try #require(BoundLean.of(VStack { text.font(role.font) }.role(t.board).environment(\.theme, theme)))
                }
                let plain = try lean(bound: false), slanted = try lean(bound: true)
                #expect(slanted - plain > 1.5, "\(name) .font(\(roleName).font) under .role(board): slanted \(slanted) vs upright \(plain)")
            }
        }
    }

    @Test func wayfinderStillLeansWithTheSystemItalic() throws {
        let r = try proof(ThemeWayfinder.theme.tokens.type.body, in: ThemeWayfinder.theme)
        #expect(r.slanted - r.plain > 1.5, "X2-5: system italic \(r.slanted) vs upright \(r.plain)")
    }
}
