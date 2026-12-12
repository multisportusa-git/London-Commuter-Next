import AppKit
@testable import Presentation
@testable import Application
@testable import Domain
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import CommuterThemes
import Foundation
import ImageIO
import SwiftUI
import Testing
import TemplateLine
import ThemeWayfinder
import ThemeWireframe

// Change 149 (R87, P1). On JB's phone in system dark mode the new trip screen was blank: every word drawn black on a
// black ground, only the blue Back and a dark End trip showing. Change 144 pins a one-appearance theme's own colour
// scheme inside `.look()` (Wayfinder and Wireframe are light only), so the Chassis default layout's system text
// (`.primary`) resolved light: black. But that layout drew no ground of its own (`Color.clear`), and the ground behind
// it is the overlay's `TripScreenHost`, which paints `.background` OUTSIDE the look, in the system's dark scheme:
// black. Text and ground came from two different appearances.
//
// These tests draw the screens the way the phone does: in an `NSHostingView` inside a window whose appearance is dark
// (the system appearance), with the real scroll views (no static layout), so the ground is whatever the hosts really
// paint. Every run of rows with ink (a "band") is measured against the ground drawn in those rows (the pixel at the
// right edge, outside the padding): the median of the strongest 10% of the band's ink, as in Change 143. The renders
// are written to /tmp/claude-503/c149-renders/ to look at.

/// A window that draws at 2x whatever display the Mac has (10 Dec: this helper took the main display's scale, so on a 1x
/// external monitor v4's three contrast scans failed 30 times and its two "On board pill" scans crashed: the half-resolution
/// capture ran past the pixel tables). AppKit asks the window for its backing scale; every layer and capture follows it.
final class FixedScaleWindow: NSWindow {
    static let scale: CGFloat = 2
    override var backingScaleFactor: CGFloat { Self.scale }
}

@MainActor
enum C149 {
    static let now = GoldenRender.now
    static let size = CGSize(width: 390, height: 844)
    static let out = URL(fileURLWithPath: "/tmp/claude-503/c149-renders")

    struct Image {
        let w: Int, h: Int, px: [UInt8]
        func rgb(_ x: Int, _ y: Int) -> (Double, Double, Double) {
            let i = (y * w + x) * 4
            return (Double(px[i]), Double(px[i + 1]), Double(px[i + 2]))
        }
    }

    /// `view` in an NSHostingView in a borderless window of `appearance` (the system appearance; SwiftUI's colour
    /// scheme follows it), at 390 x 844 pt, drawn by AppKit (scroll views included). Written to `out/name.png`.
    /// The Mac's own Accessibility settings do not reach it (12 Dec: GitHub's machine has Reduce Transparency on, so the live screens drew
    /// their solid black and white form there and 8 tests failed); `reduceTransparency` draws as a phone with that setting.
    static func hosted(_ view: some View, appearance: NSAppearance.Name, typeSize: DynamicTypeSize = .large,
                       reduceTransparency: Bool = false, name: String) throws -> Image {
        _ = NSApplication.shared
        let root = view
            .environment(\.chassisClock, .fixed(now))
            .environment(\.dynamicTypeSize, typeSize)
            .environment(\.locale, Locale(identifier: "en_GB"))
            .environment(\.timeZone, Clock.london)
            .environment(\.displayScale, FixedScaleWindow.scale)
            .environment(\._accessibilityReduceTransparency, reduceTransparency)
            .environment(\._colorSchemeContrast, .standard)
            .environment(\._accessibilityReduceMotion, false)
        let rect = NSRect(origin: .zero, size: size)
        let host = NSHostingView(rootView: root)
        let window = FixedScaleWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: appearance)
        // D6: the window takes the main display's profile otherwise, and the pixels read back shift with the Mac's
        // display setup (a #FF6A00 mark read #EC6833 under "Color LCD"). Pin the window and the read-back to sRGB.
        window.colorSpace = .sRGB
        window.contentView = host
        host.frame = rect
        defer { window.contentView = nil; window.close() }
        // Settle: lay out and draw until two consecutive captures match (capped at ~0.5 s), so a loaded
        // machine can't hand the contrast checks a half-drawn frame.
        func capture() -> Data? {
            host.layoutSubtreeIfNeeded()
            host.display()
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
            host.cacheDisplay(in: host.bounds, to: rep)
            let srgb = rep.converting(to: .sRGB, renderingIntent: .default) ?? rep
            return srgb.representation(using: .png, properties: [:])
        }
        var previous = capture()
        var png = previous
        for _ in 0..<10 {
            runMainLoopUntilIdle()
            png = capture()
            if png != nil, png == previous { break }
            previous = png
        }
        let settled = try #require(png)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        try? settled.write(to: out.appendingPathComponent("\(name).png"))
        let p = try #require(srgbPixels(settled))
        return Image(w: p.w, h: p.h, px: p.rgba)
    }

    /// RGBA pixels of a PNG drawn into an sRGB context (`GoldenRender.pixels` reads through DeviceRGB, which is left
    /// alone: the goldens must not move).
    static func srgbPixels(_ png: Data) -> (w: Int, h: Int, rgba: [UInt8])? {
        guard let src = CGImageSourceCreateWithData(png as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(src, 0, nil),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let w = image.width, h = image.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let drew: Bool = px.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return drew ? (w, h, px) : nil
    }

    static func luminance(_ c: (Double, Double, Double)) -> Double {
        func lin(_ v: Double) -> Double { let s = v / 255; return s <= 0.03928 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(c.0) + 0.7152 * lin(c.1) + 0.0722 * lin(c.2)
    }

    static func contrast(_ a: (Double, Double, Double), _ b: (Double, Double, Double)) -> Double {
        let la = luminance(a), lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    struct Band: CustomStringConvertible {
        let top: Int, bottom: Int, contrast: Double, ink: Int
        var description: String { "\(top)-\(bottom): \(String(format: "%.2f", contrast)):1" }
    }

    /// Each run of rows with ink. A row's ground is its own pixel at `groundX` (default: 1 pt in from the right edge,
    /// the ground really drawn there, whichever view drew it); ink is a pixel of columns `xs` (default: all but 20 pt
    /// each side, so a frame's border lines are not text) more than 24 (sum of channels) from it; the band's contrast is
    /// the median contrast, with its row's ground, of the 10% of its ink that differs most (the strokes, not
    /// anti-aliased edges, not a chip's fill).
    static func bands(_ img: Image, xs: Range<Int>? = nil, ys: Range<Int>? = nil, groundX: Int? = nil) -> [Band] {
        let xs = xs ?? 40..<(img.w - 40), ys = ys ?? 0..<img.h, gx = groundX ?? img.w - 2
        var out: [Band] = []
        var start: Int?
        // Integer arithmetic on the raw bytes (a debug build scans ~100 full-screen images per run).
        var ink: [(delta: Int, at: Int, ground: Int)] = []
        func rgb(_ i: Int) -> (Double, Double, Double) { (Double(img.px[i]), Double(img.px[i + 1]), Double(img.px[i + 2])) }
        func flush(_ end: Int) {
            guard let s = start else { return }
            // The strongest 10% by a histogram of the deltas (no sort of every ink pixel).
            var histogram = [Int](repeating: 0, count: 766)
            for p in ink { histogram[p.delta] += 1 }
            let wanted = max(1, ink.count / 10)
            var threshold = 765, taken = 0
            while threshold > 0 && taken + histogram[threshold] < wanted { taken += histogram[threshold]; threshold -= 1 }
            let strongest = ink.filter { $0.delta >= threshold }.map { contrast(rgb($0.at), rgb($0.ground)) }.sorted()
            out.append(Band(top: s, bottom: end, contrast: strongest[strongest.count / 2], ink: ink.count))
            start = nil; ink = []
        }
        img.px.withUnsafeBufferPointer { px in
            for y in ys {
                let g = (y * img.w + gx) * 4
                let g0 = Int(px[g]), g1 = Int(px[g + 1]), g2 = Int(px[g + 2])
                var rowHasInk = false
                for x in xs {
                    let i = (y * img.w + x) * 4
                    let delta = abs(Int(px[i]) - g0) + abs(Int(px[i + 1]) - g1) + abs(Int(px[i + 2]) - g2)
                    if delta > 24 { rowHasInk = true; ink.append((delta, i, g)) }
                }
                if rowHasInk { if start == nil { start = y } } else { flush(y - 1) }
            }
        }
        flush(ys.upperBound - 1)
        return out
    }

    /// The bands of `dark` that do not read: under 4.5:1, unless the same band in `light` (the screen as it ships in
    /// light mode, which this change must not move) is itself under 4.5:1 and dark reads at least as well as light did.
    /// System secondary text in the Chassis default layout is such a band in both appearances (a separate finding).
    static func unreadable(dark: [Band], light: [Band]) -> [Band] {
        dark.filter { d in
            guard d.contrast < 4.5 else { return false }
            let twin = light.first { abs($0.top - d.top) <= 2 && abs($0.bottom - d.bottom) <= 2 }
            guard let twin, twin.contrast < 4.5 else { return true }
            return d.contrast < min(twin.contrast, 4.5) - 0.25
        }
    }

    // MARK: The screens, as the app hosts them

    /// The trip screen in the overlay: `TripScreenHost` (its ground painted outside the look) with the wired factory.
    static func overlayTrip(_ fixture: TripFixture, look: Look) -> some View {
        let session = ScriptedTripSession(TripFixtures.make(fixture, now: now))
        let root = TripRoot(session: { session }, now: { Date() })
        // R-INT: fx (port defect 3) hands the overlay its trip screen explicitly; the environment route is gone.
        return TripScreenHost(root: root, locked: false, screen: TripRoot.tripScreenFactory(look: look))
    }

    static func screen(_ name: String, look: Look) -> AnyView {
        switch name {
        case "board":
            return AnyView(BoardScreen(model: LabData.model(.f05, now: now), send: { _ in }, refresh: {}).look(look))
        case "platform":
            let board = LabData.model(.f05, now: now, tab: .platforms)
            guard let p = board.platformGroups.first.flatMap({ board.platformView($0.platform.value) }) else { return AnyView(EmptyView()) }
            return AnyView(PlatformScreen(model: p, board: board, send: { _ in }, refresh: {}).look(look))
        case "find":
            return AnyView(FindBoardScreen(model: LabData.find(now: now), send: { _ in }).look(look))
        default:
            let fixture = TripFixture(rawValue: name.replacingOccurrences(of: "trip-", with: "")) ?? .onBoard
            return AnyView(overlayTrip(fixture, look: look))
        }
    }

    /// The themes with one form (dark mode changes nothing) and with a Day and a Night form (KD-1, KD-2, KD-4). Literal, so
    /// `@Test(arguments:)` can read them outside the main actor; `theRegisteredThemesAndTemplatesAreTheOnesCovered`
    /// checks them against the registry.
    nonisolated static let oneFormThemes = ["wireframe"]
    nonisolated static let dayAndNightThemes = ["wayfinder", "convoy", "grid"]

    struct Case: CustomTestStringConvertible, Sendable {
        let theme: String, template: String, screen: String, largest: Bool
        var name: String { "\(theme)-\(template)-\(screen)\(largest ? "-largest" : "")" }
        var testDescription: String { name }

        static let screens = ["trip-atStop", "trip-onBoard", "trip-offline", "board", "platform", "find"]
        /// Every registered theme x template x screen, normal and largest text.
        static let all: [Case] = ["wayfinder", "wireframe", "convoy"].flatMap { t in
            ["skins-only", "line"].flatMap { tp in
                screens.flatMap { s in [false, true].map { Case(theme: t, template: tp, screen: s, largest: $0) } }
            }
        }
    }
}

@Suite("Change 149 (R87): Chassis screens read in system dark mode, on the ground the hosts really draw")
@MainActor
struct DarkGroundChange149Tests {
    @Test func theRegisteredThemesAndTemplatesAreTheOnesCovered() {
        // Grid (P3, Change 156) is covered by GridContrastTests: each form (Day, Night since KD-4) strict 4.5:1 in its system appearance.
        #expect(Set(TestThemes.all.map(\.id.rawValue)) == ["wayfinder", "wireframe", "convoy", "grid"])
        #expect(Set(TemplateRegistry.all.map(\.id.rawValue)) == ["line", "traveler"])
        // The parameterised tests below take literal ids (the registry is main-actor and `@Test(arguments:)` is not):
        // they must still be the registry's one-form and Day-and-Night themes.
        #expect(Set(TestThemes.all.filter { $0.supports != .both }.map(\.id.rawValue)) == Set(C149.oneFormThemes))
        #expect(Set(TestThemes.all.filter { $0.supports == .both }.map(\.id.rawValue)) == Set(C149.dayAndNightThemes))
    }

    /// Every screen in every theme and template, normal and largest text, in a dark system appearance: every band of
    /// text reads on the ground drawn under it, and nothing light mode draws goes missing. A theme with a Night form
    /// (Wayfinder, Convoy: KD-1, KD-2) draws it in dark: its panels are fills a row band reads as one piece, so the dark
    /// screen is cut into pieces of text (`R94.leaves`) and every piece must read on the Night form (4.5:1).
    @Test(arguments: C149.Case.all)
    func everyChassisScreenReadsInDarkMode(_ c: C149.Case) throws {
        let look = Look(theme: TestThemes.theme(c.theme), template: TemplateRegistry.orSkinsOnly(c.template))
        let typeSize: DynamicTypeSize = c.largest ? .accessibility5 : .large
        let darkImage = try C149.hosted(C149.screen(c.screen, look: look), appearance: .darkAqua, typeSize: typeSize, name: "\(c.name)-dark")
        let dark = C149.bands(darkImage)
        let light = C149.bands(try C149.hosted(C149.screen(c.screen, look: look), appearance: .aqua, typeSize: typeSize, name: "\(c.name)-light"))
        #expect(light.count >= 3, "\(c.name): light mode drew only \(light.count) bands")
        #expect(dark.count >= light.count, "\(c.name): dark drew \(dark.count) bands, light \(light.count) (text vanished)")
        let theme = TestThemes.theme(c.theme)
        if theme.supports == .both {
            let v = R94.verdict(darkImage, tokens: theme.tokens(for: .dark))
            #expect(v.failing.isEmpty, "\(c.name): under 4.5:1 on the Night form: \(v.failing)")
        } else {
            let bad = C149.unreadable(dark: dark, light: light)
            #expect(bad.isEmpty, "\(c.name): unreadable in dark mode: \(bad)")
        }
    }

    /// The exact phone failure: Wayfinder (light only), skins-only template, the trip in the overlay, system dark, drawn by
    /// the Chassis default layout. Wayfinder has its own trip skins since P4 (Change 210), so the same case is Wayfinder's
    /// board with no trip skins (Grid still draws it this way until P6); `wayfindersOwnTripIsNotBlankInDarkMode` checks
    /// the skins.
    @Test func theOverlayTripScreenIsNotBlankInDarkMode() throws {
        let w = ThemeWayfinder.theme
        let chassisTrip = Theme(id: w.id, tokens: w.tokens, skins: w.skins, maxDynamicType: w.maxDynamicType)
        let img = try C149.hosted(C149.overlayTrip(.onBoard, look: Look(theme: chassisTrip)), appearance: .darkAqua, name: "R87-wayfinder-trip-onBoard-dark")
        let bands = C149.bands(img)
        #expect(bands.count >= 15, "the trip drew \(bands.count) bands")
        // The title, the instruction, the vehicle and the stops are primary text: they read like ink on paper. (On the
        // phone at 05:28 every band measured ~1.2:1.)
        let ink = bands.filter { $0.contrast >= 7 }
        #expect(ink.count >= 12, "only \(ink.count) bands read at 7:1 or better: \(bands)")
    }

    /// P4: Wayfinder's own trip skins in the overlay, system dark. Its paper cards and Night Plates are fills, which a row
    /// band reads as one piece, so the screen is cut into pieces of text (`R94.leaves`): the words read like ink on paper
    /// and nothing is under 4.5:1.
    @Test func wayfindersOwnTripIsNotBlankInDarkMode() throws {
        let img = try C149.hosted(C149.overlayTrip(.onBoard, look: Look(theme: ThemeWayfinder.theme)).buttonStyle(.borderless),
                                  appearance: .darkAqua, name: "P4-wayfinder-trip-onBoard-dark")
        let v = R94.verdict(img, tokens: ThemeWayfinder.theme.tokens(for: .dark))
        let ink = v.text.filter { $0.contrast >= 7 }
        #expect(ink.count >= 12, "only \(ink.count) pieces read at 7:1 or better: \(v.text)")
        #expect(v.failing.isEmpty, "under 4.5:1 in dark mode: \(v.failing)")
    }

    /// A one-appearance theme looks the same whatever the system appearance, in the overlay host too: the system's dark
    /// mode must not change a single pixel of the trip screen (Back bar included). (Wayfinder and Convoy have a Night
    /// form since KD-1 / KD-2: `aDayAndNightThemesTripScreenDrawsItsNightFormInDarkMode`.)
    @Test(arguments: C149.oneFormThemes)
    func aOneAppearanceThemesTripScreenIsTheSameInEitherMode(_ id: String) throws {
        let look = Look(theme: TestThemes.theme(id))
        let dark = try C149.hosted(C149.overlayTrip(.onBoard, look: look), appearance: .darkAqua, name: "same-\(id)-dark")
        let light = try C149.hosted(C149.overlayTrip(.onBoard, look: look), appearance: .aqua, name: "same-\(id)-light")
        #expect(dark.w == light.w && dark.h == light.h)
        let differing = PixelScan.differingRGB(dark.px, light.px)
        #expect(differing == 0, "\(id): \(differing) pixels differ between dark and light")
    }

    /// KD-1, KD-2: a theme with Day and Night forms draws the Night form in system dark, in the overlay host too, and
    /// every piece of the trip reads on it.
    @Test(arguments: C149.dayAndNightThemes)
    func aDayAndNightThemesTripScreenDrawsItsNightFormInDarkMode(_ id: String) throws {
        let theme = TestThemes.theme(id), look = Look(theme: theme)
        let dark = try C149.hosted(C149.overlayTrip(.onBoard, look: look).buttonStyle(.borderless), appearance: .darkAqua, name: "night-\(id)-dark")
        let light = try C149.hosted(C149.overlayTrip(.onBoard, look: look).buttonStyle(.borderless), appearance: .aqua, name: "night-\(id)-light")
        #expect(PixelScan.differingRGB(dark.px, light.px) > 0, "\(id): dark mode drew the Day form")
        let v = R94.verdict(dark, tokens: theme.tokens(for: .dark))
        #expect(v.failing.isEmpty, "\(id): under 4.5:1 on the Night form: \(v.failing)")
    }

    /// The On board pill (system chrome, not themed, so it follows the system appearance) reads in dark mode.
    @Test(arguments: [TripFixture.onBoard, .offline])
    func theOnBoardPillReadsInDarkMode(_ fixture: TripFixture) throws {
        let session = ScriptedTripSession(TripFixtures.make(fixture, now: C149.now))
        let root = TripRoot(session: { session }, now: { Date() })
        let pill = try #require(OnBoardPillPresentation.make(session.current, at: C149.now))
        let view = OnBoardPillView(root: root, pill: pill).padding(12).frame(maxHeight: .infinity, alignment: .top)
        let img = try C149.hosted(view, appearance: .darkAqua, name: "pill-\(fixture.rawValue)-dark")
        // Inside the capsule: its rows are where the column right of the words (left of the close button) is the
        // capsule's fill, not the window behind; the ground is that fill.
        let gx = 640, outside = img.rgb(gx, img.h - 10)
        let rows = (0..<img.h).filter { y in let c = img.rgb(gx, y); return abs(c.0 - outside.0) + abs(c.1 - outside.1) + abs(c.2 - outside.2) > 24 }
        let top = try #require(rows.first), bottom = try #require(rows.last)
        try #require(bottom - top > 60, "no capsule found")
        let bands = C149.bands(img, xs: 60..<620, ys: (top + 8)..<(bottom - 8), groundX: gx)
        #expect(!bands.isEmpty)
        let weakest = bands.map(\.contrast).min() ?? 0
        #expect(weakest >= 4.5, "pill \(fixture): faintest \(weakest):1 \(bands)")
    }
}
