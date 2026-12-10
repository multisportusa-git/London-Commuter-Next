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

// Change 261, review RV355 (P1): K10 and K16 drawn, not only computed from tokens and widths.
//
// K16: the real Board and Trip screens, in every template and theme, light and dark, with one expanded service notice. The
// card is found by drawing the screen with and without the notice (the first row that differs is the card's top), then
// its pixels are read: the card's own colour must be the theme's `surface`, and the theme's `textPrimary` must be drawn on
// it at 4.5:1 (measured on the pixels). Colours do not depend on Dynamic Type, so the Mac render is valid for K16.
//
// K10: the Mac renderer does not scale system or custom fonts with Dynamic Type, so the real destination fonts cannot be
// shown here. The WIRING is: `WholeWordText` is drawn with a style whose font size follows the Dynamic Type size the
// way iOS's body style does (17 pt at Large ... 40 pt at AX3), at a width where the rider's size cannot fit the widest
// word, and the ink of the render is read: "Cockfosters" is one line, "Walthamstow Central" two (a whole word per
// line), never a split word. The same text drawn plainly at that size splits (the control), so the test can see the bug.
// The real fonts at XXXL and AX3 stay a phone check.

// MARK: K16

@Suite("Change 261 (K16): the notice card, drawn, in every template and theme")
@MainActor
struct RenderedNoticeCardChange261Tests {
    typealias RGB = (r: Int, g: Int, b: Int)

    private static let notice = ShownNotice(
        id: "261:k16", lineID: "northern", lineName: "Northern", status: "Part Closure",
        headline: "Northern: Part Closure",
        detail: "Northern: Part Closure. No service between Camden Town and Kennington via Bank. Allow extra time.",
        display: .expanded)

    private static func rgb(_ color: Color, _ scheme: ColorScheme) -> RGB {
        var env = EnvironmentValues()
        env.colorScheme = scheme
        let c = color.resolve(in: env)
        func v(_ f: Float) -> Int { Int((Double(min(max(f, 0), 1)) * 255).rounded()) }
        return (v(c.red), v(c.green), v(c.blue))
    }

    private static func contrast(_ a: RGB, _ b: RGB) -> Double {
        func lin(_ v: Int) -> Double { let s = Double(v) / 255; return s <= 0.03928 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4) }
        func lum(_ c: RGB) -> Double { 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b) }
        let la = lum(a), lb = lum(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    private static func distance(_ a: RGB, _ b: RGB) -> Int { abs(a.r - b.r) + abs(a.g - b.g) + abs(a.b - b.b) }

    private static func screen(_ name: String, notices: [ShownNotice]) -> AnyView {
        if name == "board" {
            var model = LabData.model(.f05, now: GoldenRender.now)
            model.notices = notices
            return AnyView(BoardScreen(model: model, send: { _ in }, refresh: {}))
        }
        var model = TripScreenModel.make(TripFixtures.make(.onBoard, now: GoldenRender.now))
        model.notices = notices
        return AnyView(TripScreen(model: model, send: { _ in }))
    }

    private static func draw(_ screenName: String, notices: [ShownNotice], theme: Theme, template: Template, scheme: ColorScheme)
        -> (w: Int, h: Int, rgba: [UInt8])? {
        let view = screen(screenName, notices: notices).look(Look(theme: theme, template: template))
        guard let png = GoldenRender.png(view, scheme: scheme) else { return nil }
        return GoldenRender.pixels(png)
    }

    @Test(arguments: ["board", "trip"])
    func theCardIsThemesSurfaceWithItsTextDrawnOnIt(screenName: String) {
        for template in TemplateRegistry.all {
            for theme in ThemeRegistry.all {
                for requested in [ColorScheme.light, .dark] {
                    let scheme = theme.scheme(for: requested)
                    // A theme without a dark appearance draws light for both: once is enough.
                    if requested == .dark && scheme == .light { continue }
                    let label = "\(template.id.rawValue) x \(theme.id.rawValue) \(scheme == .dark ? "dark" : "light") \(screenName)"
                    guard let base = Self.draw(screenName, notices: [], theme: theme, template: template, scheme: requested),
                          let with = Self.draw(screenName, notices: [Self.notice], theme: theme, template: template, scheme: requested)
                    else { Issue.record("\(label): nothing rendered"); continue }
                    check(base: base, with: with, theme: theme, scheme: scheme, label)
                }
            }
        }
    }

    private func check(base: (w: Int, h: Int, rgba: [UInt8]), with: (w: Int, h: Int, rgba: [UInt8]),
                       theme: Theme, scheme: ColorScheme, _ label: String) {
        let w = with.w
        guard base.w == w else { Issue.record("\(label): widths differ"); return }
        let rows = min(base.h, with.h)
        func row(_ img: (w: Int, h: Int, rgba: [UInt8]), _ y: Int) -> ArraySlice<UInt8> { img.rgba[(y * w * 4)..<((y + 1) * w * 4)] }
        guard let top = (0..<rows).first(where: { row(base, $0) != row(with, $0) }) else {
            Issue.record("\(label): the notice drew nothing (no row differs from the screen without it)")
            return
        }
        func px(_ x: Int, _ y: Int) -> RGB { let i = (y * w + x) * 4; return (Int(with.rgba[i]), Int(with.rgba[i + 1]), Int(with.rgba[i + 2])) }

        // The card: its first line of text is a few points under its top edge. Centre columns give its own colour.
        let ys = (top + 6)..<min(top + 64, with.h)
        var counts: [Int: Int] = [:]
        for y in ys { for x in (w / 2 - 40)..<(w / 2 + 40) { let p = px(x, y); counts[(p.r << 16) | (p.g << 8) | p.b, default: 0] += 1 } }
        guard let modal = counts.max(by: { $0.value < $1.value })?.key else { Issue.record("\(label): no pixels"); return }
        let ground: RGB = ((modal >> 16) & 255, (modal >> 8) & 255, modal & 255)

        let tokens = theme.drawnTokens(scheme, solid: nil, reduceMotion: false, typeSize: .large)
        let wantGround = Self.rgb(tokens.colors.surface, scheme)
        let wantText = Self.rgb(tokens.colors.textPrimary, scheme)
        #expect(Self.distance(ground, wantGround) <= 14, "\(label): the card is \(ground), the theme's surface is \(wantGround)")

        // The text: the drawn pixel closest to the theme's text colour in the card's first lines. KG4: the first differing row can
        // sit above the card (the card covers the soft glow of the plate under the heading above it: Line x Grid Day), so the
        // text is looked for a little further down than the ground is sampled.
        let textYs = (top + 6)..<min(top + 96, with.h)
        var best: (d: Int, p: RGB)?
        for y in textYs { for x in 40..<(w - 40) { let p = px(x, y); let d = Self.distance(p, wantText); if best == nil || d < best!.d { best = (d, p) } } }
        guard let best else { Issue.record("\(label): no pixels"); return }
        #expect(best.d <= 14, "\(label): the theme's text colour \(wantText) is not drawn on the card (nearest \(best.p))")
        let ratio = Self.contrast(best.p, ground)
        #expect(ratio >= 4.5, "\(label): text \(best.p) on card \(ground) is \(ratio):1")
    }
}

// MARK: K10

private struct ScaledStyle: View {
    @Environment(\.dynamicTypeSize) private var size
    let text: Text

    /// The points of iOS's body style at each Dynamic Type size.
    static func points(_ s: DynamicTypeSize) -> CGFloat {
        switch s {
        case .xSmall: 14
        case .small: 15
        case .medium: 16
        case .large: 17
        case .xLarge: 19
        case .xxLarge: 21
        case .xxxLarge: 23
        case .accessibility1: 28
        case .accessibility2: 33
        case .accessibility3: 40
        case .accessibility4: 47
        case .accessibility5: 53
        @unknown default: 17
        }
    }

    var body: some View { text.font(.system(size: Self.points(size), weight: .semibold)).foregroundStyle(Color.black) }
}

@Suite("Change 261 (K10): a destination is drawn whole at the rider's size, drawn")
@MainActor
struct RenderedWholeWordChange261Tests {
    /// Ink rows and columns of a render of `view` (black on white, 2x).
    private struct Ink { var widths: [Double] = []; var width = 0.0; var bands: Int { widths.count } }

    private static func ink(_ view: some View, width: CGFloat, size: DynamicTypeSize) -> Ink? {
        let content = view
            .frame(width: width, alignment: .leading)
            .background(Color.white)
            .environment(\.dynamicTypeSize, size)
        guard let png = GoldenRender.png(content), let img = GoldenRender.pixels(png) else { return nil }
        func isInk(_ x: Int, _ y: Int) -> Bool {
            let i = (y * img.w + x) * 4
            return img.rgba[i + 3] > 200 && Int(img.rgba[i]) + Int(img.rgba[i + 1]) + Int(img.rgba[i + 2]) < 300
        }
        var result = Ink()
        var inBand = false
        var minX = Int.max, maxX = -1
        var bandMin = Int.max, bandMax = -1
        for y in 0..<img.h {
            var any = false
            for x in 0..<img.w where isInk(x, y) {
                any = true
                minX = min(minX, x); maxX = max(maxX, x)
                bandMin = min(bandMin, x); bandMax = max(bandMax, x)
            }
            if inBand && !any { result.widths.append(Double(bandMax - bandMin + 1) / 2); bandMin = .max; bandMax = -1 }
            inBand = any
        }
        if inBand { result.widths.append(Double(bandMax - bandMin + 1) / 2) }
        result.width = maxX >= minX ? Double(maxX - minX + 1) / 2 : 0
        return result
    }

    /// The width of the widest word on one line at Large.
    private static func widestWordAtLarge(_ text: String) -> Double {
        WholeWordFit.words(in: text).map { word in
            ink(ScaledStyle(text: Text(word)).fixedSize(), width: 300, size: .large)?.width ?? 0
        }.max() ?? 0
    }

    @Test(arguments: [DynamicTypeSize.xxxLarge, .accessibility3])
    func cockfostersIsOneLineAndWalthamstowCentralWrapsAtItsSpace(size: DynamicTypeSize) throws {
        for text in ["Cockfosters", "Walthamstow Central"] {
            let words = WholeWordFit.words(in: text)
            // The words one to a line at Large: what a whole-word wrap draws (one word on each line, in order).
            let wholeWords = words.map { Self.ink(ScaledStyle(text: Text($0)).fixedSize(), width: 300, size: .large)?.width ?? 0 }
            let widest = wholeWords.max() ?? 0
            try #require(widest > 20, "\(text): the word at Large drew nothing (\(widest))")
            // A line the widest word fits at Large (by 5%) and not at the rider's size nor the next step down.
            let line = (widest * 1.05).rounded(.up)

            func isWholeWords(_ ink: Ink) -> Bool {
                ink.widths.count == wholeWords.count && zip(ink.widths, wholeWords).allSatisfy { abs($0 - $1) <= 1.5 }
            }
            let plain = try #require(Self.ink(ScaledStyle(text: Text(text)), width: line, size: size))
            #expect(!isWholeWords(plain), "\(text) at \(size): the control keeps whole words at \(line) pt (\(plain.widths)); the test cannot see the bug")

            let whole = try #require(Self.ink(WholeWordText(text) { ScaledStyle(text: $0) }, width: line, size: size))
            #expect(isWholeWords(whole), "\(text) at \(size): lines \(whole.widths) pt at \(line) pt, expected one whole word per line \(wholeWords)")
        }
    }

    /// With room, nothing shrinks: the rider's size stays.
    @Test func withRoomTheRidersSizeIsKept() throws {
        let line: CGFloat = 400
        let plain = try #require(Self.ink(ScaledStyle(text: Text("Cockfosters")), width: line, size: .accessibility3))
        let whole = try #require(Self.ink(WholeWordText("Cockfosters") { ScaledStyle(text: $0) }, width: line, size: .accessibility3))
        #expect(whole.bands == 1 && abs(whole.width - plain.width) < 1, "shrunk with room to spare: \(whole.width) vs \(plain.width)")
    }
}
