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
import Testing
import TemplateLine
import ThemeWayfinder
import ThemeWireframe

// Change 143 (R74 P1, R73 P2, R72 P3), the find-a-board sheet on JB's phone: in dark mode the accessible find layout
// drew system (white) text on the theme's cream ground; two Nadine Street stops drew identical rows; the accessible
// rows drew no mode glyph. Tests draw the real screens through P0's golden path (fixed clock, static layout) and read
// the pixels, so a fix that only changes a token still has to show on the page.

@MainActor
private enum F143 {
    static let now = GoldenRender.now

    /// `t`'s skins and primary form as a one-form theme (Wayfinder before its Night form, KD-1): the promise that a
    /// one-form theme ignores the system appearance is checked on real skins.
    static func oneForm(_ t: Theme) -> Theme {
        Theme(id: t.id, tokens: t.tokens, skins: t.skins, maxDynamicType: t.maxDynamicType, trip: t.trip, appearance: t.primary,
              fonts: t.fonts, maxDynamicTypeInTemplates: t.maxDynamicTypeInTemplates)
    }

    /// Two bus stops of one name on the two sides of the road: what the search for "nadine" returns.
    static func nadine(l: String? = "L", lTowards: String? = "Charlton", m: String? = "M", mTowards: String? = "North Greenwich",
                       lHeading: String? = nil, mHeading: String? = nil) -> FindBoardModel {
        var a = Station(id: "490010146L", name: "Nadine Street", modes: ["bus"], kind: "bus-stop")
        a.stopLetter = l; a.towards = lTowards; a.heading = lHeading
        var b = Station(id: "490010146M", name: "Nadine Street", modes: ["bus"], kind: "bus-stop")
        b.stopLetter = m; b.towards = mTowards; b.heading = mHeading
        return FindBoardModel.make(query: "nadine", results: .loaded([a, b]), favourites: [], nearby: [], favouriteIDs: [], now: now)
    }

    static func draw(_ m: FindBoardModel, theme: Theme, template: Template? = nil, variant: GoldenVariant = .normal,
                     scheme: ColorScheme = .light) -> Data? {
        var view = AnyView(FindBoardScreen(model: m, send: { _ in }).environment(\.theme, theme))
        if let template { view = AnyView(view.environment(\.template, template)) }
        return GoldenRender.png(view, variant: variant, scheme: scheme)
    }

    // MARK: Pixels

    struct Image { let w: Int, h: Int, px: [UInt8]
        func rgb(_ x: Int, _ y: Int) -> (Double, Double, Double) {
            let i = (y * w + x) * 4
            return (Double(px[i]), Double(px[i + 1]), Double(px[i + 2]))
        }
    }

    static func image(_ png: Data?) throws -> Image {
        let p = try #require(png.flatMap { GoldenRender.pixels($0) })
        return Image(w: p.w, h: p.h, px: p.rgba)
    }

    static func luminance(_ c: (Double, Double, Double)) -> Double {
        func lin(_ v: Double) -> Double { let s = v / 255; return s <= 0.03928 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(c.0) + 0.7152 * lin(c.1) + 0.0722 * lin(c.2)
    }

    static func contrast(_ a: (Double, Double, Double), _ b: (Double, Double, Double)) -> Double {
        let la = luminance(a), lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    /// One run of rows with ink: where it is, the contrast of its text, how much ink it holds and whether that ink is
    /// blue (the system's own tint, which the Back button keeps).
    struct Band { let top: Int, bottom: Int, contrast: Double, ink: Int, bluish: Bool }

    /// Each run of rows that has ink (a pixel unlike the ground), with the contrast of its text against the ground. The
    /// text's colour is read from the 10% of the band's ink pixels that differ most from the ground (the strokes, not
    /// the anti-aliased edges, and not a chip or fill behind them), as the median of their contrasts: a faint band, or
    /// one stray dark pixel, cannot decide it. Every piece of text or outline is in such a band, so the weakest band
    /// is the faintest thing drawn.
    static func bands(_ img: Image) -> (ground: (Double, Double, Double), bands: [Band]) {
        let ground = img.rgb(img.w - 2, 1)
        let groundLuminance = luminance(ground)
        func contrastWithGround(_ c: (Double, Double, Double)) -> Double {
            let l = luminance(c)
            return (max(l, groundLuminance) + 0.05) / (min(l, groundLuminance) + 0.05)
        }
        var out: [Band] = []
        var start: Int?
        var ink: [(delta: Double, contrast: Double, rgb: (Double, Double, Double))] = []
        func flush(_ end: Int) {
            guard let s = start else { return }
            let strongest = Array(ink.sorted { $0.delta > $1.delta }.prefix(max(1, ink.count / 10)))
            let contrasts = strongest.map(\.contrast).sorted()
            let mean = strongest.reduce((0.0, 0.0, 0.0)) { ($0.0 + $1.rgb.0, $0.1 + $1.rgb.1, $0.2 + $1.rgb.2) }
            let n = Double(strongest.count)
            out.append(Band(top: s, bottom: end, contrast: contrasts[contrasts.count / 2], ink: ink.count,
                            bluish: mean.2 / n > mean.0 / n + 40))
            start = nil; ink = []
        }
        for y in 0..<img.h {
            var rowHasInk = false
            for x in 0..<img.w {
                let c = img.rgb(x, y)
                let delta = abs(c.0 - ground.0) + abs(c.1 - ground.1) + abs(c.2 - ground.2)
                if delta > 24 { rowHasInk = true; ink.append((delta, contrastWithGround(c), c)) }
            }
            if rowHasInk { if start == nil { start = y } } else { flush(y - 1) }
        }
        flush(img.h - 1)
        return (ground, out)
    }

    /// The bands of a page drawn by a theme's skins (Change 248, review of #341): text there sits on cards, chips and
    /// plates, not on the page ground, so each text pixel is measured against the surface beside it. In every row, a
    /// run of 8 or more like pixels is surface; the pixels between two surface runs are detail. Detail between two
    /// unlike surfaces is an edge (a card's rounded corner, a tile's side) and is skipped; detail on one surface, more
    /// than 24 away from it, is ink, with its contrast against that surface. A column with ink in over half the rows
    /// is a frame's side, not text, and is dropped so it cannot join every band into one. Bands and their contrast are
    /// then read as `bands` does; a band of under 40 ink pixels is the corner of a card or plate (a line of text at
    /// the largest size holds hundreds) and is not counted.
    static func surfaceBands(_ img: Image) -> [Band] {
        func delta(_ a: (Double, Double, Double), _ b: (Double, Double, Double)) -> Double {
            abs(a.0 - b.0) + abs(a.1 - b.1) + abs(a.2 - b.2)
        }
        var rows: [[(x: Int, contrast: Double, delta: Double)]] = []
        var columnInk = [Int](repeating: 0, count: img.w)
        for y in 0..<img.h {
            // Runs of like pixels: (start, end, colour of the first pixel).
            var runs: [(s: Int, e: Int, c: (Double, Double, Double))] = []
            var s = 0
            for x in 1...img.w where x == img.w || delta(img.rgb(x, y), img.rgb(s, y)) > 6 {
                runs.append((s, x - 1, img.rgb(s, y))); s = x
            }
            let isSurface = runs.map { $0.e - $0.s + 1 >= 8 }
            // The nearest surface colour to the left and to the right of each run.
            var leftOf = [(Double, Double, Double)?](repeating: nil, count: runs.count), rightOf = leftOf
            for i in runs.indices.dropFirst() { leftOf[i] = isSurface[i - 1] ? runs[i - 1].c : leftOf[i - 1] }
            for i in runs.indices.reversed().dropFirst() { rightOf[i] = isSurface[i + 1] ? runs[i + 1].c : rightOf[i + 1] }
            var ink: [(x: Int, contrast: Double, delta: Double)] = []
            for (i, r) in runs.enumerated() where !isSurface[i] {
                let left = leftOf[i], right = rightOf[i]
                if let l = left, let rt = right, delta(l, rt) > 24 { continue }
                guard let ground = left ?? right else { continue }
                for x in r.s...r.e {
                    let c = img.rgb(x, y), d = delta(c, ground)
                    guard d > 24 else { continue }
                    ink.append((x, contrast(c, ground), d)); columnInk[x] += 1
                }
            }
            rows.append(ink)
        }
        let frames = Set(columnInk.indices.filter { columnInk[$0] * 2 > img.h })
        var out: [Band] = []
        var start: Int?
        var ink: [(x: Int, contrast: Double, delta: Double)] = []
        func flush(_ end: Int) {
            guard let s = start else { return }
            defer { start = nil; ink = [] }
            guard ink.count >= 40 else { return }
            let strongest = Array(ink.sorted { $0.delta > $1.delta }.prefix(max(1, ink.count / 10)))
            let contrasts = strongest.map(\.contrast).sorted()
            out.append(Band(top: s, bottom: end, contrast: contrasts[contrasts.count / 2], ink: ink.count, bluish: false))
        }
        for (y, row) in rows.enumerated() {
            let text = row.filter { !frames.contains($0.x) }
            if text.isEmpty { flush(y - 1) } else { if start == nil { start = y }; ink += text }
        }
        flush(img.h - 1)
        return out
    }

    /// A copy of `base` whose colours differ by appearance, as ADR-026 tokens will: a light cream paper with dark ink in
    /// light mode, a near-black ground with white text in dark mode. `textPrimary` may be overridden (a hue test).
    /// With `surfaces`, the cards and plates turn dark too, as a whole ADR-026 theme would (a themed host draws its skins
    /// on them; white text on a white card is the synthetic theme's fault, not the host's).
    static func appearanceDependent(_ base: Theme, textPrimary: Color? = nil, accentText: Color? = nil, surfaces: Bool = false) -> Theme {
        func dynamic(light: (CGFloat, CGFloat, CGFloat), dark: (CGFloat, CGFloat, CGFloat)) -> Color {
            Color(nsColor: NSColor(name: nil) { appearance in
                let c = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
                return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1)
            })
        }
        var colors = base.tokens.colors
        colors.background = dynamic(light: (0.96, 0.95, 0.91), dark: (0.07, 0.07, 0.09))
        colors.textPrimary = textPrimary ?? dynamic(light: (0.08, 0.09, 0.10), dark: (0.97, 0.97, 0.97))
        colors.textSecondary = dynamic(light: (0.25, 0.27, 0.30), dark: (0.80, 0.81, 0.83))
        if let accentText { colors.accentText = accentText }
        if surfaces {
            colors.surface = dynamic(light: (1, 1, 1), dark: (0.15, 0.15, 0.17))
            colors.separator = dynamic(light: (0.89, 0.87, 0.83), dark: (0.25, 0.25, 0.28))
        }
        var tokens = base.tokens
        tokens.colors = colors
        return Theme(id: base.id, tokens: tokens, skins: base.skins, maxDynamicType: base.maxDynamicType, trip: base.trip)
    }

    /// The hero of the first platform of the f05 board, drawn at the largest text size (the Chassis accessible layout).
    static func platformPNG(_ theme: Theme, scheme: ColorScheme) throws -> (png: Data?, model: PlatformViewModel) {
        let board = LabData.model(.f05, now: now, tab: .platforms)
        let p = try #require(board.platformGroups.first.flatMap { board.platformView($0.platform.value) })
        let view = AccessibleHost(theme: theme) { ctx in
            ChassisDefaults.platformHero(p, board: board, now: now, send: ctx.send).chassisGroundText(ctx.tokens)
        }
        return (GoldenRender.png(view, variant: .largestText, scheme: scheme), p)
    }

    /// The hero of the first platform of the f05 board through the real host, at the largest text size (Change 248: the
    /// theme's skins in one column).
    /// `direction`: the platform's shared direction drawn in place of its own (the needle check's reference).
    static func platformHostPNG(_ theme: Theme, scheme: ColorScheme,
                                direction: ((TripDirectionModel?) -> TripDirectionModel?)? = nil) throws -> Data? {
        let board = LabData.model(.f05, now: now, tab: .platforms)
        var p = try #require(board.platformGroups.first.flatMap { board.platformView($0.platform.value) })
        if let direction {
            p = PlatformViewModel(station: p.station, platform: p.platform, title: p.title, direction: direction(p.direction),
                                  coaches: p.coaches, rows: p.rows, callingTitle: p.callingTitle, freshness: p.freshness,
                                  provider: p.provider)
        }
        return GoldenRender.png(PlatformScreen(model: p, board: board, send: { _ in }, refresh: {}).environment(\.theme, theme),
                                variant: .largestText, scheme: scheme)
    }

    /// The Chassis accessible find sheet in `theme`'s tokens (Change 248: a host draws it only with no theme now, so these
    /// R74 checks draw the Chassis pieces directly, as the hosts used to above a theme's limit).
    static func accessibleFind(_ m: FindBoardModel, theme: Theme, scheme: ColorScheme) -> Data? {
        GoldenRender.png(AccessibleHost(theme: theme) { ctx in ChassisDefaults.findBoard(m, ctx) }, variant: .largestText, scheme: scheme)
    }

    /// The accessible layout's frame as the hosts drew it: the theme's tokens for the scheme, padded, on the theme's ground.
    struct AccessibleHost<Content: View>: View {
        let theme: Theme
        @ViewBuilder let content: (SlotContext) -> Content
        @Environment(\.colorScheme) private var scheme

        var body: some View {
            let ctx = SlotContext(tokens: theme.drawnTokens(scheme, solid: nil, reduceMotion: false), send: { _ in })
            VStack(alignment: .leading, spacing: Space.m) { content(ctx) }
                .padding(.horizontal, Space.l)
                .padding(.vertical, Space.s)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .background(ChassisGround(ground: nil, ctx: ctx, solid: nil).ignoresSafeArea())
                .chassisA11yOverride()
        }
    }

    /// Where two renders of one screen that differ in one line differ: the first run of rows that differ (nil when the
    /// renders are the same), and in it each render's right-most ink (a pixel unlike the page ground) in a column where
    /// the two differ. Columns both draw alike (a card's side, a plate) cannot move either edge.
    static func differingLine(_ a: Image, _ b: Image) -> (top: Int, bottom: Int, aRight: Int, bRight: Int)? {
        guard a.w == b.w, a.h == b.h else { return nil }
        func same(_ x: Int, _ y: Int) -> Bool {
            let p = a.rgb(x, y), q = b.rgb(x, y)
            return abs(p.0 - q.0) + abs(p.1 - q.1) + abs(p.2 - q.2) <= 24
        }
        let differs = (0..<a.h).map { y in (0..<a.w).contains { !same($0, y) } }
        guard let top = differs.firstIndex(of: true) else { return nil }
        let bottom = (differs[top...].firstIndex(of: false) ?? a.h) - 1
        func right(_ img: Image) -> Int {
            let ground = img.rgb(img.w - 2, 1)
            var r = -1
            for x in 0..<img.w {
                for y in top...bottom where !same(x, y) {
                    let c = img.rgb(x, y)
                    if abs(c.0 - ground.0) + abs(c.1 - ground.1) + abs(c.2 - ground.2) > 24 { r = max(r, x); break }
                }
            }
            return r
        }
        return (top, bottom, right(a), right(b))
    }

    /// The left and right ink edges of the rows `top...bottom` of an image, against the ground.
    static func inkSpan(_ img: Image, top: Int, bottom: Int) -> (left: Int, right: Int)? {
        let ground = img.rgb(img.w - 2, 1)
        var left = Int.max, right = -1
        for y in top...bottom {
            for x in 0..<img.w {
                let c = img.rgb(x, y)
                if abs(c.0 - ground.0) + abs(c.1 - ground.1) + abs(c.2 - ground.2) > 24 { left = min(left, x); right = max(right, x) }
            }
        }
        return right < 0 ? nil : (left, right)
    }
}

@Suite("Change 143: the find-a-board sheet")
@MainActor
struct FindSheetChange143Tests {
    // MARK: R74: dark mode, accessible layout, themed ground

    @Test(arguments: ["wayfinder", "wireframe"])
    func theAccessibleFindSheetIsReadableOnItsGroundInDarkMode(_ id: String) throws {
        // The idle sheet: title, search prompt, "Favourites" and "Nearby" headers, rows.
        let img = try F143.image(F143.accessibleFind(LabData.find(now: F143.now), theme: GoldenRender.theme(id), scheme: .dark))
        let (ground, bands) = F143.bands(img)
        #expect(bands.count >= 6, "\(id): found only \(bands.count) text bands")
        let weakest = bands.map(\.contrast).min() ?? 0
        #expect(weakest >= 4.5, "\(id): faintest text is \(weakest):1 on \(ground)")
    }

    @Test func theAccessibleFindSheetLooksTheSameWhateverTheSystemAppearance() throws {
        // A themed ground is its own appearance: the system's dark mode must not change what is drawn on it.
        // KD-1: Wayfinder has a Night form, so the one-form promise is checked on its skins as a one-form theme.
        let light = try F143.image(F143.accessibleFind(LabData.find(now: F143.now), theme: F143.oneForm(ThemeWayfinder.theme), scheme: .light))
        let dark = try F143.image(F143.accessibleFind(LabData.find(now: F143.now), theme: F143.oneForm(ThemeWayfinder.theme), scheme: .dark))
        #expect(light.px == dark.px)
    }

    @Test func theAccessiblePlatformHeroIsReadableOnItsGroundInDarkMode() throws {
        let img = try F143.image(F143.platformPNG(ThemeWayfinder.theme, scheme: .dark).png)
        let (ground, bands) = F143.bands(img)
        #expect(bands.count >= 4)
        // Every band of the hero, the Back button's included: Back takes the theme's text colour like the rest (the
        // system blue measured 3.15:1 on Wayfinder's paper), and nothing here assumes which band it is.
        let weakest = bands.map(\.contrast).min() ?? 0
        #expect(weakest >= 4.5, "faintest platform text (Back included) is \(weakest):1 on \(ground)")
    }

    @Test func theAccessiblePlatformHeroTakesItsTextFromTheThemeNotTheSystem() throws {
        // A theme whose ink is a deep navy: every band of the hero, Back included, must be drawn in that navy, not in
        // system black or the system's blue.
        let navy = Color(.sRGB, red: 0.0, green: 0.0, blue: 0.55, opacity: 1)
        let img = try F143.image(F143.platformPNG(F143.appearanceDependent(ThemeWayfinder.theme, textPrimary: navy), scheme: .light).png)
        let (ground, bands) = F143.bands(img)
        var notNavy: [String] = []
        for band in bands {
            var darkest = (255.0, 255.0, 255.0)
            for y in band.top...band.bottom {
                for x in 0..<img.w {
                    let c = img.rgb(x, y)
                    if F143.luminance(c) < F143.luminance(darkest) { darkest = c }
                }
            }
            let isNavy = darkest.2 > darkest.0 + 60 && darkest.1 < 90
            if !isNavy { notNavy.append("\(band.top)-\(band.bottom): \(darkest)") }
        }
        #expect(bands.count >= 4)
        #expect(notNavy.isEmpty, "ink on \(ground) that is not the theme's navy: \(notNavy)")
    }

    // MARK: ADR-026: tokens that differ by appearance

    @Test func theGroundSchemeFollowsTheGroundAsDrawnNotAlwaysLight() throws {
        // Dynamic tokens: the ground is near-black in dark mode, so the text must be the dark mode's white. Resolving the
        // ground in a fixed light environment read it as cream, chose the light scheme and drew ink on black.
        let theme = F143.appearanceDependent(ThemeWayfinder.theme)
        for scheme in [ColorScheme.dark, .light] {
            let img = try F143.image(F143.accessibleFind(LabData.find(now: F143.now), theme: theme, scheme: scheme))
            let (ground, bands) = F143.bands(img)
            #expect(bands.count >= 6)
            let weakest = bands.map(\.contrast).min() ?? 0
            #expect(weakest >= 4.5, "\(scheme): faintest text is \(weakest):1 on \(ground)")
        }
    }

    // MARK: Direction rule on the accessible platform hero (CLAUDE.md: the sign alone; else the italic bound with its needle)

    @Test func theAccessiblePlatformHeroDrawsTheWorkedOutBoundWithItsNeedle() throws {
        let (png, model) = try F143.platformPNG(ThemeWayfinder.theme, scheme: .light)
        let direction = try #require(model.direction)
        let bound = try #require(direction.heading?.text(), "the f05 platform's direction is a worked-out bound")
        #expect(direction.sign == nil && direction.headingPoint != nil)
        let img = try F143.image(png)
        let (_, bands) = F143.bands(img)
        // The direction line is the band under the title, the hero's heaviest text (largest type, bold).
        let hero = bands
        let titleIndex = try #require(hero.indices.max { hero[$0].ink < hero[$1].ink })
        try #require(hero.indices.contains(titleIndex + 1), "no band below the title")
        let line = hero[titleIndex + 1]
        let drawn = try #require(F143.inkSpan(img, top: line.top, bottom: line.bottom))
        // The same bound as plain text, for width: the needle makes the real line wider.
        let ref = try F143.image(GoldenRender.png(
            Text(bound).foregroundStyle(.black).padding(8).frame(maxWidth: .infinity, alignment: .leading).background(Color.white),
            variant: .largestText))
        let refBand = try #require(F143.bands(ref).bands.first)
        let plain = try #require(F143.inkSpan(ref, top: refBand.top, bottom: refBand.bottom))
        #expect(drawn.right - drawn.left > (plain.right - plain.left) + 8, "no needle after \(bound): \(drawn) vs \(plain)")
    }

    // MARK: The same guards through the real hosts (review of #341: a themed host draws the theme's skins at every size)

    @Test(arguments: ["wayfinder", "wireframe"])
    func theFindSheetIsReadableOnItsGroundInDarkModeAtTheLargestSizeThroughTheHost(_ id: String) throws {
        let img = try F143.image(F143.draw(LabData.find(now: F143.now), theme: GoldenRender.theme(id), variant: .largestText, scheme: .dark))
        let bands = F143.surfaceBands(img)
        #expect(bands.count >= 6, "\(id): found only \(bands.count) text bands")
        let weakest = bands.map(\.contrast).min() ?? 0
        #expect(weakest >= 4.5, "\(id): faintest text is \(weakest):1 on its surface")
    }

    @Test func theFindSheetLooksTheSameWhateverTheSystemAppearanceAtTheLargestSizeThroughTheHost() throws {
        let light = try F143.image(F143.draw(LabData.find(now: F143.now), theme: F143.oneForm(ThemeWayfinder.theme), variant: .largestText, scheme: .light))
        let dark = try F143.image(F143.draw(LabData.find(now: F143.now), theme: F143.oneForm(ThemeWayfinder.theme), variant: .largestText, scheme: .dark))
        #expect(light.px == dark.px)
    }

    @Test func thePlatformHeroIsReadableOnItsGroundInDarkModeAtTheLargestSizeThroughTheHost() throws {
        let img = try F143.image(F143.platformHostPNG(ThemeWayfinder.theme, scheme: .dark))
        let bands = F143.surfaceBands(img)
        #expect(bands.count >= 4, "found only \(bands.count) text bands")
        let weakest = bands.map(\.contrast).min() ?? 0
        #expect(weakest >= 4.5, "faintest platform text is \(weakest):1 on its surface")
    }

    @Test func theGroundSchemeFollowsTheGroundAtTheLargestSizeThroughTheHost() throws {
        let theme = F143.appearanceDependent(ThemeWayfinder.theme, surfaces: true)
        for scheme in [ColorScheme.dark, .light] {
            let img = try F143.image(F143.draw(LabData.find(now: F143.now), theme: theme, variant: .largestText, scheme: scheme))
            let bands = F143.surfaceBands(img)
            #expect(bands.count >= 6, "\(scheme): found only \(bands.count) text bands")
            let weakest = bands.map(\.contrast).min() ?? 0
            #expect(weakest >= 4.5, "\(scheme): faintest text is \(weakest):1 on its surface")
        }
    }

    /// Review r2 of #341, B4: the direction rule through the real platform host, not only the hand-built one. The
    /// shared direction of the f05 platform is a worked-out bound, drawn italic with its needle. The reference draws the
    /// same words as a sign (regular, and by the rule no needle): only the slant and the needle tell the two apart, so the
    /// line drawn with the needle reaches further right.
    @Test func thePlatformHeroDrawsTheWorkedOutBoundWithItsNeedleAtTheLargestSizeThroughTheHost() throws {
        let board = LabData.model(.f05, now: F143.now, tab: .platforms)
        let p = try #require(board.platformGroups.first.flatMap { board.platformView($0.platform.value) })
        let direction = try #require(p.direction)
        let bound = try #require(direction.heading?.text(), "the f05 platform's direction is a worked-out bound")
        #expect(direction.sign == nil && direction.headingPoint != nil)
        let asSign = TripDirectionModel(sign: Phrase(.tripDirectionSign, text: ["sign": bound]), headingPoint: nil)
        for id in ["wayfinder", "convoy", "grid"] {
            let theme = GoldenRender.theme(id)
            let withNeedle = try F143.image(F143.platformHostPNG(theme, scheme: .light))
            let signOnly = try F143.image(F143.platformHostPNG(theme, scheme: .light, direction: { _ in asSign }))
            let line = try #require(F143.differingLine(withNeedle, signOnly), "\(id): the platform host draws no direction")
            #expect(line.bottom - line.top < withNeedle.h / 4, "\(id): more than the direction line moved: \(line)")
            #expect(line.aRight > line.bRight + 8, "\(id): no needle after \(bound) through the host: \(line)")
        }
    }

    /// Review r2 of #341, B4: the theme's ink through the real platform host. Two themes that differ only in their text
    /// and accent colours (navy, maroon): what the host draws in the theme's text must change with them (Back, the title,
    /// the direction), and in the navy render it is navy, not the system's black or blue.
    @Test func thePlatformHeroTakesItsTextFromTheThemeAtTheLargestSizeThroughTheHost() throws {
        let navy = Color(.sRGB, red: 0.0, green: 0.0, blue: 0.55, opacity: 1)
        let maroon = Color(.sRGB, red: 0.5, green: 0.0, blue: 0.0, opacity: 1)
        func png(_ ink: Color) throws -> F143.Image {
            try F143.image(F143.platformHostPNG(F143.appearanceDependent(ThemeWayfinder.theme, textPrimary: ink, accentText: ink),
                                                scheme: .light))
        }
        let a = try png(navy), b = try png(maroon)
        try #require(a.w == b.w && a.h == b.h)
        // Runs of rows in which the two differ, and the darkest changed pixel of each in the navy render.
        var bands: [(top: Int, bottom: Int, darkest: (Double, Double, Double))] = []
        var open: (top: Int, darkest: (Double, Double, Double))?
        for y in 0..<a.h {
            var darkest: (Double, Double, Double)?
            for x in 0..<a.w {
                let p = a.rgb(x, y), q = b.rgb(x, y)
                guard abs(p.0 - q.0) + abs(p.1 - q.1) + abs(p.2 - q.2) > 24 else { continue }
                if darkest.map({ F143.luminance(p) < F143.luminance($0) }) ?? true { darkest = p }
            }
            if let d = darkest {
                let kept = open.map { F143.luminance($0.darkest) <= F143.luminance(d) ? $0.darkest : d } ?? d
                open = (open?.top ?? y, kept)
            } else if let o = open {
                bands.append((o.top, y - 1, o.darkest)); open = nil
            }
        }
        if let o = open { bands.append((o.top, a.h - 1, o.darkest)) }
        #expect(bands.count >= 2, "the theme's text colour changes only \(bands.count) run(s) of the hero (Back and the title at least)")
        let notNavy = bands.filter { !($0.darkest.2 > $0.darkest.0 + 60 && $0.darkest.1 < 90) }
        #expect(notNavy.isEmpty, "ink that is not the theme's navy: \(notNavy.map { "\($0.top)-\($0.bottom): \($0.darkest)" })")
    }

    // MARK: R73: two stops of one name

    @Test func twoStopsOfOneNameAreToldApartInTheModelAndWhatIsSpoken() {
        let m = F143.nadine()
        let rows = m.sections[0].rows
        #expect(rows.count == 2 && rows[0].name.value == rows[1].name.value)
        #expect(rows[0].accessibilityLabel != rows[1].accessibilityLabel)
        #expect(rows[0].accessibilityLabel.contains("Stop L") && rows[0].accessibilityLabel.contains("towards Charlton"))
        #expect(rows[1].accessibilityLabel.contains("Stop M") && rows[1].accessibilityLabel.contains("towards North Greenwich"))
    }

    @Test func aStopWithNoLetterOrFlagIsDrawnAsBefore() {
        let m = F143.nadine(l: nil, lTowards: nil, m: nil, mTowards: nil)
        #expect(m.sections[0].rows[0].accessibilityLabel == "Nadine Street, Bus stop")
    }

    @Test func aPlaceholderLetterOrFlagIsNeverShown() {
        // TfL sends the string "null" for a stop with no flag (Placeholders).
        let m = F143.nadine(l: "null", lTowards: "null", m: "", mTowards: "")
        #expect(m.sections[0].rows[0].accessibilityLabel == "Nadine Street, Bus stop")
        #expect(m.sections[0].rows[1].accessibilityLabel == "Nadine Street, Bus stop")
    }

    /// Where each layout draws the two rows: the accessible layout (Wayfinder, largest text), Wayfinder's own skin and Line.
    private static func layout(_ name: String) -> (theme: Theme, template: Template?, variant: GoldenVariant) {
        switch name {
        case "accessible": (ThemeWayfinder.theme, nil, .largestText)
        case "wayfinder": (ThemeWayfinder.theme, nil, .normal)
        case "wireframe": (ThemeWireframe.theme, nil, .normal)
        default: (ThemeWayfinder.theme, TemplateLine.template, .normal)
        }
    }

    @Test(arguments: ["accessible", "wayfinder", "wireframe", "line"])
    func eachLayoutDrawsTheStopLetterAndTheFlag(_ name: String) throws {
        let l = Self.layout(name)
        func png(_ m: FindBoardModel) -> Data? { F143.draw(m, theme: l.theme, template: l.template, variant: l.variant) }
        let both = png(F143.nadine())
        let bare = png(F143.nadine(l: nil, lTowards: nil, m: nil, mTowards: nil))
        let onlyLetters = png(F143.nadine(lTowards: nil, mTowards: nil))
        let onlyFlags = png(F143.nadine(l: nil, m: nil))
        #expect(both != nil && bare != nil)
        #expect(both != bare, "\(name): the letters and flags are not drawn")
        #expect(onlyLetters != bare, "\(name): the stop letter is not drawn")
        #expect(onlyFlags != bare, "\(name): the stop flag is not drawn")
        // The letters tell the two rows apart: swap them and the picture changes.
        #expect(both != png(F143.nadine(l: "M", m: "L")), "\(name): the letter is not what tells the rows apart")
        #expect(both != png(F143.nadine(lTowards: "North Greenwich", mTowards: "Charlton")), "\(name): the flag is not drawn")
    }

    // MARK: R72: the glyph in the accessible row

    @Test func theAccessibleRowDrawsItsModeGlyph() throws {
        // The same row twice, a bus stop and a place nothing is known about (a different symbol). Only a drawn glyph
        // can make the pictures differ, and it sits in the row, left of the name.
        func rowPNG(_ s: Station) -> Data? {
            F143.draw(FindBoardModel.make(query: "x", results: .loaded([s]), favourites: [], nearby: [], favouriteIDs: [], now: F143.now),
                       theme: ThemeWayfinder.theme, variant: .largestText)
        }
        // No modes, so no "Bus" line either: the words are identical and only the glyph differs (a bus by its NaPTAN
        // prefix, a neutral pin by an id that says nothing).
        let bus = Station(id: "490010146L", name: "Nadine Street", modes: nil)
        let neutralStation = Station(id: "ZZTOP9", name: "Nadine Street", modes: nil)
        let a = try F143.image(rowPNG(bus)), b = try F143.image(rowPNG(neutralStation))
        #expect(a.w == b.w)
        #expect(a.px != b.px, "the accessible find row draws no glyph")
    }
}
