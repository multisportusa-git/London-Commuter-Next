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
@testable import TokenSkins
import Testing

// P1-AP-1, P1-AP-2 (L1 click-through, 21 Oct): Settings › Appearance changed only Settings. JB 21 Oct 02:18: Palette is the
// theme's accent only (D2), Font is every text role (D3), High Contrast and Text size reach every screen. These render
// every template x theme pair through `.look(_:appearance:)` with a fixed choice and check what the pixels and the
// environment say. (The Mac renderer does not scale text with Dynamic Type; the size is read from the environment.)

@MainActor
private final class EnvBox {
    var scheme: ColorScheme?
    var size: DynamicTypeSize?
    var forced: SolidContrast?
    var choice: AppearanceChoice?
}

private struct EnvProbe: View {
    let box: EnvBox
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.forcedSolidContrast) private var forced
    @Environment(\.chassisAppearanceChoice) private var choice

    var body: some View {
        box.scheme = scheme
        box.size = size
        box.forced = forced
        box.choice = choice
        return Color.clear.frame(width: 4, height: 4)
    }
}

@Suite("P1-AP: Appearance reaches every template x theme pair")
@MainActor
struct AppearanceLookP1APTests {
    let now = GoldenRender.now

    private func pairs() -> [(tag: String, theme: Theme, template: Template)] {
        ThemeRegistry.entries.flatMap { entry in
            entry.builtFor.map { id in
                ("\(id.rawValue) x \(entry.theme.id.rawValue)", entry.theme, TemplateRegistry.all.first { $0.id == id } ?? .skinsOnly)
            }
        }
    }

    private func screens() -> [(name: String, view: AnyView)] {
        let f05 = LabData.model(.f05, now: now)
        let live = C237.liveScreen(now: now)
        return [
            ("board", LineProbe.boardScreen(f05)),
            ("find", LineProbe.findScreen(LabData.find(now: now))),
            ("trip", LineProbe.tripScreen(LineProbe.trip(.onBoard))),
            ("commute", AnyView(CommuteScreenView(model: CommuteScreenModel.make(live, fare: live.route?.fare, now: now),
                                                  send: { _ in }, refresh: {}).environment(\.chassisClock, .fixed(now)))),
        ]
    }

    private func draw(_ view: AnyView, _ theme: Theme, _ template: Template, _ choice: AppearanceChoice) -> Data? {
        GoldenRender.png(view.look(Look(theme: theme, template: template), appearance: choice))
    }

    /// Share of pixels that are near black, and the count within a few levels of `hex`.
    private func stats(_ png: Data?, hex: String? = nil) -> (black: Double, accent: Int) {
        guard let png, let p = GoldenRender.pixels(png) else { return (0, 0) }
        let target = hex.flatMap { UInt32($0.dropFirst(), radix: 16) }
        var dark = 0, hits = 0
        for i in stride(from: 0, to: p.rgba.count, by: 4) {
            let r = Int(p.rgba[i]), g = Int(p.rgba[i + 1]), b = Int(p.rgba[i + 2])
            if r < 24 && g < 24 && b < 24 { dark += 1 }
            if let t = target, abs(r - Int((t >> 16) & 255)) <= 3, abs(g - Int((t >> 8) & 255)) <= 3, abs(b - Int(t & 255)) <= 3 { hits += 1 }
        }
        return (Double(dark) / Double(max(1, p.w * p.h)), hits)
    }

    @Test("High Contrast: every screen of every pair draws on black, and differently from the default")
    func highContrastEverywhere() {
        let hc = AppearanceChoice(mode: .highContrast)
        for (tag, theme, template) in pairs() {
            for (name, view) in screens() {
                let plain = draw(view, theme, template, .system), solid = draw(view, theme, template, hc)
                #expect(solid != nil && solid != plain, "\(tag) \(name): High Contrast changed nothing")
                #expect(stats(solid).black > 0.4, "\(tag) \(name): High Contrast is not mostly black (\(stats(solid).black))")
            }
        }
    }

    @Test("Palette: the chosen accent reaches every pair and is drawn on at least one of its screens; official colours stay out of it")
    func paletteEverywhere() {
        let choice = AppearanceChoice(accentHex: "#E2667A")
        for (tag, theme, template) in pairs() {
            // The accent drawn is the palette's, moved toward the text colour only as far as the 3:1 floor on the theme's
            // own ground asks (Heritage is 2.9:1 on Wayfinder's paper and Convoy's sky), so the pixels to look for are the applied ones.
            // KY (Change 297): a theme that keeps its own colours takes no Palette, so its screens must draw identically with one.
            if theme.keepsOwnColours {
                for (name, view) in screens() {
                    #expect(draw(view, theme, template, .system) == draw(view, theme, template, choice), "\(tag) \(name): palette must change nothing")
                }
                continue
            }
            let applied = theme.tokens(for: Appearance(theme.scheme(for: .light))).applying(choice).colors.accent.resolve(in: EnvironmentValues())
            let hex = String(format: "#%02X%02X%02X", Int((applied.red * 255).rounded()), Int((applied.green * 255).rounded()),
                             Int((applied.blue * 255).rounded()))
            var hits = 0
            for (name, view) in screens() {
                let plain = draw(view, theme, template, .system), tinted = draw(view, theme, template, choice)
                #expect(tinted != nil, "\(tag) \(name)")
                hits += stats(tinted, hex: hex).accent - stats(plain, hex: hex).accent
            }
            // Wireframe is the internal test skin (qaOnly): its Commuter screens draw no accent fill, so only real themes are held to this.
            let qaOnly = ThemeRegistry.entries.first { $0.theme.id == theme.id }?.qaOnly ?? false
            #expect(qaOnly || hits > 0, "\(tag): no pixel of the palette accent on board, find, trip or commute")
        }
    }

    @Test("Font: a face changes every pair's text on every screen (the fallback design draws when the file is absent)")
    func fontEverywhere() {
        let serif = AppearanceChoice(font: AppearanceFont(regular: "NoSuchFace-Regular", emphasized: "NoSuchFace-Bold", fallback: .serif))
        for (tag, theme, template) in pairs() {
            for (name, view) in screens() {
                let plain = draw(view, theme, template, .system), changed = draw(view, theme, template, serif)
                #expect(changed != nil && changed != plain, "\(tag) \(name): the font changed nothing")
            }
        }
    }

    @Test("Text size is applied once, however many looks are nested; High Contrast sets the dark pair")
    func environmentOnce() {
        let theme = ThemeRegistry.defaultTheme
        func probe(_ choice: AppearanceChoice, nested: Bool) -> EnvBox {
            let box = EnvBox()
            let inner = EnvProbe(box: box).look(Look(theme: theme), appearance: choice)
            _ = nested ? GoldenRender.png(inner.look(Look(theme: theme), appearance: choice)) : GoldenRender.png(inner)
            return box
        }
        #expect(probe(AppearanceChoice(textScale: 115), nested: false).size == .xLarge)
        #expect(probe(AppearanceChoice(textScale: 115), nested: true).size == .xLarge, "the outer look is applied once, not twice")
        #expect(probe(AppearanceChoice(textScale: 130), nested: true).size == .xxxLarge)
        let hc = probe(AppearanceChoice(mode: .highContrast), nested: true)
        #expect(hc.forced == AppearanceChoice.highContrastPair)
        #expect(hc.scheme == .dark)
        #expect(probe(.system, nested: true).size == .large)
    }

    @Test("a screen inside a look reads the look's choice (the hosts hand it to the theme)")
    func hostsSeeTheChoice() {
        let box = EnvBox()
        let choice = AppearanceChoice(mode: .night, accentHex: "#39B36E")
        _ = GoldenRender.png(EnvProbe(box: box).look(Look(theme: ThemeRegistry.defaultTheme), appearance: choice))
        #expect(box.choice == choice)
        let outside = EnvBox()
        _ = GoldenRender.png(EnvProbe(box: outside))
        #expect(outside.choice == .system)
    }
}
