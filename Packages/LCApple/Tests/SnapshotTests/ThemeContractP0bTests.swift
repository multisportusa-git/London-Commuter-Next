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
import Device
import TokenSkins
import TemplateLine
import ThemeWayfinder
import ThemeWireframe

// P0b "theme contract" (presentation brief section 5 P0b, failure row 13; ADR-025 and ADR-026, accepted by JB
// 2026-10-14 21:42). After it a theme (Convoy H, Grid J) is its own target plus one registry line (F10), with custom
// fonts and the shape and text tokens those themes need, and Wayfinder and Wireframe draw exactly as before (the P0
// goldens, `GoldenRenderTests`, are the proof and are not touched here).

/// A theme declared outside the Chassis, as a theme target would (ADR-025).
extension ThemeID {
    static let p0bProbe = ThemeID("p0b-probe")
}

@MainActor
enum P0bProbe {
    static let solid = SolidContrast(foreground: .black, background: .white)
    static let green = Color(.sRGB, red: 0, green: 1, blue: 0)

    /// Wireframe's tokens with a green background: the "dark" form of the two-appearance probe.
    static var darkTokens: ThemeTokens {
        var t = ThemeWireframe.theme.tokens
        t.colors.background = green
        return t
    }

    static func theme(light: ThemeTokens = ThemeWireframe.theme.tokens, dark: ThemeTokens? = nil, fonts: [ThemeFont] = []) -> Theme {
        if let dark {
            return Theme(id: .p0bProbe, light: light, dark: dark, skins: ThemeWireframe.theme.skins,
                         maxDynamicType: ThemeWireframe.theme.maxDynamicType, trip: ThemeWireframe.theme.trip, fonts: fonts)
        }
        return Theme(id: .p0bProbe, tokens: light, skins: ThemeWireframe.theme.skins, maxDynamicType: ThemeWireframe.theme.maxDynamicType,
                     trip: ThemeWireframe.theme.trip, fonts: fonts)
    }

    /// Convoy- and Grid-shaped tokens: sticker outline, offset shadow, outlined and glowing display type, a door colour.
    static var decorated: ThemeTokens {
        var t = ThemeWayfinder.theme.tokens
        t.shape.outline = ShapeOutline(width: 2.5, color: Color(.sRGB, red: 0.05, green: 0.16, blue: 0.28))
        t.shape.offsetShadow = OffsetShadow(x: 3, y: 4, color: Color(.sRGB, red: 0.05, green: 0.16, blue: 0.28))
        t.type.display.effect = TextEffect(outline: TextOutline(width: 1, color: .white), glow: TextGlow(radius: 6, color: .blue))
        t.type.numerals.effect = TextEffect(glow: TextGlow(radius: 4, color: .blue))
        t.colors.glow = .blue
        t.colors.extra = [ThemeColorKey("doorMint"): ExtraColor(Color(.sRGB, red: 0.5, green: 0.88, blue: 0.76), solidRole: .fill),
                          ThemeColorKey("doorInk"): ExtraColor(Color(.sRGB, red: 0.05, green: 0.16, blue: 0.28), solidRole: .ink)]
        t.motion.glowAllowed = true
        return t
    }

    /// Pixels within `tolerance` of `rgb` in a PNG.
    static func count(_ rgb: (Int, Int, Int), in png: Data?, tolerance: Int = 10) -> Int {
        guard let png, let p = GoldenRender.pixels(png) else { return -1 }
        return PixelScan.count(p.rgba) { r, g, b, _ in
            abs(Int(r) - rgb.0) <= tolerance && abs(Int(g) - rgb.1) <= tolerance && abs(Int(b) - rgb.2) <= tolerance
        }
    }
}

// MARK: - ADR-025: open ThemeID, the registry is the only list

@Suite("P0b: ThemeID is open and the registry is the only list (ADR-025)")
@MainActor
struct OpenThemeIDTests {
    @Test func unknownBlankOrMissingIdsFallBackToWayfinder() {
        for id in [nil, "", "nonsense", "WAYFINDER", " wireframe", "CONVOY", "GRID", "no-such-theme"] as [String?] {
            #expect(ThemeRegistry.theme(id).id == ThemeRegistry.defaultTheme.id, "\(id ?? "nil")")
        }
        #expect(ThemeRegistry.defaultTheme.id.rawValue == "convoy", "JB, 10 Dec")
        #expect(ThemeRegistry.launch(DebugLaunch(arguments: ["app", "-theme", "nonsense"])).id == ThemeRegistry.defaultTheme.id)
    }

    @Test func rawValuesAreUnchangedSoStoredValuesAndLaunchArgumentsKeepWorking() {
        #expect(ThemeID.wayfinder.rawValue == "wayfinder" && ThemeID.wireframe.rawValue == "wireframe")
        #expect(ThemeRegistry.theme("grid").id.rawValue == "grid" && ThemeRegistry.theme(.wayfinder).id == .wayfinder)
    }

    /// A theme declared outside the Chassis resolves once it is in the list it is looked up in: the one-line F10 add.
    @Test func aThemeDeclaredOutsideTheChassisResolvesFromTheList() {
        let probe = P0bProbe.theme()
        #expect(ThemeRegistry.theme("p0b-probe", in: ThemeRegistry.all + [probe]).id == .p0bProbe)
        #expect(ThemeRegistry.theme("p0b-probe").id == ThemeRegistry.defaultTheme.id, "not registered: the default")
        #expect(ThemeRegistry.theme("wireframe", in: [probe]).id == ThemeRegistry.defaultTheme.id, "only the list it is given")
    }

    @Test func theRegistryListsEachThemeOnceAndTheLabPickerReadsIt() {
        let ids = ThemeRegistry.ids
        #expect(ids == ThemeRegistry.all.map(\.id) && Set(ids).count == ids.count && ids.first == .wayfinder)
        #expect(!ids.contains(.wireframe), "the tests' theme")
    }

    /// Nothing but CommuterThemes lists themes; the Chassis names none; no ThemeID enumeration survives.
    @Test func noOtherSourceListsOrNamesThemes() {
        let sources = P0bScan.sources()
        #expect(!sources.isEmpty)
        for (path, code) in sources {
            #expect(!code.contains("ThemeID.allCases"), "\(path) enumerates ThemeID")
            if path.hasPrefix("Presentation/") {
                #expect(!code.contains("\"wayfinder\"") && !code.contains("\"wireframe\"") && !code.contains("static let wayfinder"),
                        "\(path) names a theme")
                #expect(!code.contains("enum ThemeID"), "\(path) ThemeID is closed")
            }
            if !path.hasPrefix("CommuterThemes/") && !path.hasPrefix("ThemeWayfinder/") && !path.hasPrefix("ThemeWireframe/") {
                #expect(!code.contains("ThemeWayfinder.theme") && !code.contains("ThemeWireframe.theme"), "\(path) lists a theme")
            }
        }
    }

    /// TemplateLine covers every registered theme (the Line tests iterate the registry, not a hand list).
    @Test func lineDrawsInEveryRegisteredTheme() {
        #expect(LineProbe.themes.map(\.theme.id) == ThemeRegistry.ids + [.wireframe])
        for theme in TestThemes.all {
            #expect(LineProbe.draw(LineProbe.tripScreen(LineProbe.trip(.onBoard)), theme: theme).png != nil, "\(theme.id)")
        }
    }
}

// MARK: - ADR-026: tokens per appearance

@Suite("P0b: tokens per appearance (ADR-026)")
@MainActor
struct AppearanceTokenTests {
    @Test func aOneAppearanceThemeUsesItForBoth() {
        // A registered theme with one appearance (light, or dark like Grid) uses its tokens for both. KD (JB 21 Oct):
        // Wayfinder and Convoy carry a Night form, so they pick by appearance (NightDayFormsKDWiringTests).
        for theme in TestThemes.all where theme.supports != .both {
            #expect(theme.supports == .light || theme.supports == .dark, "\(theme.id)")
            #expect(theme.tokens(for: .dark) == theme.tokens && theme.tokens(for: .light) == theme.tokens, "\(theme.id)")
        }
        #expect(TestThemes.all.contains { $0.supports != .both }, "the one-form rule is still exercised")
        let nightOnly = Theme(id: .p0bProbe, tokens: P0bProbe.darkTokens, skins: ThemeWireframe.theme.skins,
                              maxDynamicType: .xxLarge, appearance: .dark)
        #expect(nightOnly.supports == .dark && nightOnly.tokens(for: .light) == P0bProbe.darkTokens)
    }

    @Test func aTwoAppearanceThemePicksByAppearance() {
        let t = P0bProbe.theme(dark: P0bProbe.darkTokens)
        #expect(t.supports == .both)
        #expect(t.tokens(for: .dark).colors.background == P0bProbe.green)
        #expect(t.tokens(for: .light) == ThemeWireframe.theme.tokens)
        #expect(t.tokens == ThemeWireframe.theme.tokens, "the first supported appearance is light")
        #expect(Appearance(.dark) == .dark && Appearance(.light) == .light)
    }

    /// The Chassis host picks the tokens by the colour scheme it is drawn in (one PNG each way).
    @Test func theChassisPicksByColourScheme() {
        let theme = P0bProbe.theme(dark: P0bProbe.darkTokens)
        let board = BoardScreen(model: LabData.model(.f05, now: GoldenRender.now), send: { _ in }, refresh: {}).environment(\.theme, theme)
        let dark = GoldenRender.png(board.environment(\.colorScheme, .dark))
        let light = GoldenRender.png(board.environment(\.colorScheme, .light))
        #expect(P0bProbe.count((0, 255, 0), in: dark) > 10_000, "dark mode draws the dark tokens' background")
        #expect(P0bProbe.count((0, 255, 0), in: light) == 0, "light mode draws the light tokens")
    }

    /// High Contrast still wins in either appearance (ADR-004 unchanged).
    @Test func highContrastStillResolvesEitherAppearance() {
        let t = P0bProbe.theme(dark: P0bProbe.darkTokens)
        let hc = t.drawnTokens(.dark, solid: P0bProbe.solid, reduceMotion: false)
        #expect(hc.colors.background == .white && hc.material == .solid)
    }
}

// MARK: - Defaults reproduce today

@Suite("P0b: the new tokens default to today's look")
@MainActor
struct TokenDefaultTests {
    /// The P0 themes (Convoy, Change 155, declares decoration and fonts on purpose: ConvoyThemeTests).
    static var p0Themes: [Theme] { TestThemes.all.filter { ["wayfinder", "wireframe"].contains($0.id.rawValue) } }

    @Test func registeredThemesDeclareNoneOfTheNewDecoration() {
        #expect(Self.p0Themes.count == 2)
        for theme in Self.p0Themes {
            let t = theme.tokens
            #expect(t.shape.cutCorner == 0 && t.shape.arch == 0 && t.shape.outline == nil && t.shape.offsetShadow == nil, "\(theme.id)")
            let roles = [t.type.display, t.type.title, t.type.body, t.type.caption, t.type.numerals, t.type.board]
            #expect(roles.allSatisfy { $0.effect == nil && $0.minimumScale == nil }, "\(theme.id)")
            // Wayfinder declares the shared skin renderers' two plate roles (Change 218) and nothing else.
            let plateRoles: Set<ThemeColorKey> = theme.id.rawValue == "wayfinder" ? [.plateText, .plateSecondary] : []
            #expect(t.colors.glow == nil && Set(t.colors.extra.keys) == plateRoles && t.motion == ThemeMotion(), "\(theme.id)")
            #expect(theme.fonts.isEmpty, "\(theme.id)")
            #expect(t.resolved(nil) == t && t.resolved(nil, reduceMotion: false) == t, "\(theme.id)")
        }
    }

    /// High Contrast resolves exactly as before for today's themes: solid colours and material, nothing else changed.
    @Test func highContrastResolvesTodaysThemesAsBefore() {
        for theme in Self.p0Themes {
            var expected = theme.tokens
            expected.colors = theme.tokens.colors.solid(P0bProbe.solid)
            expected.material = .solid
            #expect(theme.tokens.resolved(P0bProbe.solid) == expected, "\(theme.id)")
        }
    }

    /// `role(_:)` with no effect draws exactly what `.font(…).textCase(…)` drew.
    @Test func roleWithoutEffectDrawsTheSamePixels() {
        for theme in TestThemes.all {
            for r in [theme.tokens.type.display, theme.tokens.type.caption, theme.tokens.type.board] where r.effect == nil && r.lineHeightEm == nil {  // a role with its own line height (Convoy's Baloo) is covered by K81P3BatchTests
                let new = GoldenRender.png(Text(verbatim: "Platform 2 · 08:47").role(r))
                let old = GoldenRender.png(Text(verbatim: "Platform 2 · 08:47").font(r.font).textCase(r.uppercase ? .uppercase : nil))
                #expect(new != nil && new == old, "\(theme.id) \(r.style)")
            }
        }
    }

    /// A plate with today's shape tokens is today's rounded rectangle.
    @Test func aPlateWithDefaultTokensIsARoundedRectangle() {
        let shape = ThemeWayfinder.theme.tokens.shape
        let rect = CGRect(x: 0, y: 0, width: 120, height: 60)
        #expect(TokenPlateShape(shape, size: .m).path(in: rect).boundingRect == RoundedRectangle(cornerRadius: shape.radiusM, style: .continuous).path(in: rect).boundingRect)
        var cut = shape; cut.cutCorner = 14
        #expect(!TokenPlateShape(cut).path(in: rect).contains(CGPoint(x: 1, y: 1)), "a chamfered corner is cut")
        var arch = shape; arch.arch = 30
        #expect(!TokenPlateShape(arch).path(in: rect).contains(CGPoint(x: 2, y: 2)) && TokenPlateShape(arch).path(in: rect).contains(CGPoint(x: 1, y: 59)),
                "an arch rounds the top only")
        #expect(TokenPlateShape(shape).path(in: .zero).isEmpty, "an empty rect draws nothing, never traps")
    }
}

// MARK: - Outline, shadow, glow under High Contrast and Reduce Motion

@Suite("P0b: outline, shadow and glow tokens yield to the accessibility settings")
@MainActor
struct DecorationAccessibilityTests {
    @Test func highContrastDropsShadowAndTextEffectsAndKeepsASolidOutline() {
        let hc = P0bProbe.decorated.resolved(P0bProbe.solid)
        #expect(hc.shape.offsetShadow == nil)
        #expect(hc.shape.outline == ShapeOutline(width: 2.5, color: .black), "the sticker outline stays, in the solid foreground")
        #expect(hc.type.display.effect == nil && hc.type.numerals.effect == nil)
        #expect(hc.colors.glow == nil)
        #expect(hc.colors.extra[ThemeColorKey("doorMint")]?.color == .white && hc.colors.extra[ThemeColorKey("doorInk")]?.color == .black,
                "theme-private colours resolve too (fill → background, ink → foreground)")
        #expect(hc.colors.extra(ThemeColorKey("missing"), or: .red) == .red)
    }

    /// Reduce Motion drops glow (review SHOULD 9: only glow; the static outline is not motion) and steps.
    @Test func reduceMotionDropsGlowKeepsTheOutlineAndSteps() {
        let rm = P0bProbe.decorated.resolved(nil, reduceMotion: true)
        #expect(rm.type.display.effect?.glow == nil && rm.type.display.effect?.outline != nil, "outline stays, glow goes")
        #expect(rm.type.numerals.effect == nil, "a glow-only effect goes entirely")
        #expect(rm.colors.glow == nil, "review SHOULD 5: no glow colour either")
        #expect(!rm.motion.glowAllowed && rm.motion.vehicleMotion == .step)
        #expect(rm.shape.offsetShadow != nil && rm.shape.outline != nil, "shape decoration is not motion")
    }

    @Test func glowIsDrawnOnlyWhereTheThemeAllowsIt() {
        var t = P0bProbe.decorated
        #expect(t.resolved(nil).type.display.effect?.glow != nil)
        t.motion.glowAllowed = false
        let off = t.resolved(nil)
        #expect(off.type.display.effect?.glow == nil && off.type.display.effect?.outline != nil, "outline without glow")
        #expect(off.type.numerals.effect == nil, "a glow-only effect goes entirely")
        #expect(off.colors.glow == nil, "review SHOULD 5: no glow colour where glow is not allowed")
    }

    /// The Chassis host resolves Reduce Motion as it resolves High Contrast.
    @Test func theHostResolvesReduceMotion() {
        let theme = P0bProbe.theme(light: P0bProbe.decorated)
        #expect(theme.drawnTokens(.light, solid: nil, reduceMotion: true).type.display.effect?.glow == nil)
        #expect(theme.drawnTokens(.light, solid: nil, reduceMotion: false).type.display.effect != nil)
    }

    /// Decorated plates and type render in every setting, and the decoration shows only where allowed.
    @Test func decoratedPlatesAndTypeRender() {
        let t = P0bProbe.decorated
        func plate(_ tokens: ThemeTokens) -> Data? {
            GoldenRender.png(Text(verbatim: "Mint").role(tokens.type.display).padding(20)
                .tokenPlate(tokens, size: .l, fill: tokens.colors.extra(ThemeColorKey("doorMint"), or: tokens.colors.surface)).padding(10))
        }
        let normal = plate(t), hc = plate(t.resolved(P0bProbe.solid)), rm = plate(t.resolved(nil, reduceMotion: true))
        #expect(normal != nil && hc != nil && rm != nil)
        #expect(P0bProbe.count((13, 41, 71), in: normal) > 100, "outline and shadow in the ink colour")
        #expect(P0bProbe.count((13, 41, 71), in: hc) == 0, "no ink under High Contrast")
        #expect(normal != rm, "Reduce Motion drops the type's glow")
    }
}

// MARK: - Fonts (brief failure row 13)

/// Counts registrar calls across threads.
final class CallCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    func hit() { lock.lock(); n += 1; lock.unlock() }
    var count: Int { lock.lock(); defer { lock.unlock() }; return n }
}

/// Names a fake lookup knows, settable across threads.
final class NameBox: @unchecked Sendable {
    private let lock = NSLock()
    private var names: Set<String> = []
    func add(_ n: String) { lock.lock(); names.insert(n); lock.unlock() }
    func has(_ n: String) -> Bool { lock.lock(); defer { lock.unlock() }; return names.contains(n) }
}

@Suite("FontFallbackTests: a custom font that is missing or fails to register is the system font of its role", .endsAHangInTheSnapshotRun)
struct FontFallbackTests {
    static func file(_ name: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("p0b-\(UUID().uuidString)-\(name)")
    }

    @Test func aMissingFileFallsBackAndIsNeverHandedToCoreText() {
        let calls = CallCounter()
        let r = FontRegistry(register: { _ in calls.hit(); return .init(ok: true, alreadyRegistered: false) }, lookup: { _ in false })
        let none = ThemeFont("P0bNoSuchFace-Bold", url: nil)
        let gone = ThemeFont("P0bGoneFace-Bold", url: Self.file("gone.ttf"))
        let out = r.register([none, gone])
        #expect(out["P0bNoSuchFace-Bold"] == .missingFile && out["P0bGoneFace-Bold"] == .missingFile)
        #expect(calls.count == 0)
        #expect(r.outcome(for: none) == .missingFile)
        #expect(!r.isAvailable("P0bNoSuchFace-Bold"))
        let role = TypeRole(.custom("P0bNoSuchFace-Bold"), .heavy, .title3)
        #expect(role.font(registry: r) == Font.system(.title3, design: .default, weight: .heavy))
        let mono = TypeRole(.custom("P0bNoSuchFace-Bold", fallback: .monospaced), .semibold, .footnote)
        #expect(mono.font(registry: r) == Font.system(.footnote, design: .monospaced, weight: .semibold), "the fallback keeps its design")
        #expect(ThemeFont("P0bNoSuchFace", file: "NoSuchFace", in: .main).url == nil, "a file not in the bundle has no URL")
    }

    /// A bogus PostScript name, looked up in the real CoreText: the system font, logged once however often it is asked.
    @Test func aBadNameFallsBackAndIsLoggedOnce() {
        let r = FontRegistry()
        let bogus = "P0bBogusFontName-\(UUID().uuidString)"
        for _ in 0..<5 { #expect(!r.isAvailable(bogus)) }
        #expect(r.loggedFallbacks[bogus] == 1)
        #expect(TypeRole(.custom(bogus), .bold, .body).font(registry: r) == Font.system(.body, design: .default, weight: .bold))
        #expect(TypeRole(.custom(bogus), .bold, .body).font == Font.system(.body, design: .default, weight: .bold), "the shared registry too")
    }

    /// A face that exists (Helvetica, on every Mac and iPhone) is drawn as a custom font relative to its text style,
    /// so Dynamic Type scales it.
    @MainActor @Test func anAvailableFaceIsUsedAndScalesWithDynamicType() throws {
        let r = FontRegistry()
        #expect(r.isAvailable("Helvetica"))
        let role = TypeRole(.custom("Helvetica"), .regular, .title3)
        #expect(role.font(registry: r) == Font.custom("Helvetica", size: 20, relativeTo: .title3).weight(.regular))
        #expect(role.font(registry: r) != Font.custom("Helvetica", fixedSize: 20).weight(.regular), "relative to its style, never fixed")
        func height(_ font: Font, _ size: DynamicTypeSize) throws -> Double {
            let png = try #require(GoldenRender.png(Text(verbatim: "08:47").font(font).environment(\.dynamicTypeSize, size)))
            return Double(try #require(GoldenRender.pixels(png)).h)
        }
        // The custom face grows with the text size exactly as the system font of its style does. On the Mac SwiftUI
        // applies no Dynamic Type to text styles (checked: ×1.0 for both, and `Font.resolve` gives 20 pt at every size),
        // so here this proves parity only; the growth itself is seen on the iPhone (Theme Lab F17, P2/P3).
        let system = Font.system(.title3, design: .default, weight: .regular)
        let customGrowth = try height(role.font(registry: r), .accessibility3) / height(role.font(registry: r), .large)
        let systemGrowth = try height(system, .accessibility3) / height(system, .large)
        #expect(abs(customGrowth - systemGrowth) < 0.15, "custom ×\(customGrowth), system ×\(systemGrowth)")
    }

    /// A file that is not a font (plain text, written here; no font file is generated or downloaded): CoreText refuses
    /// it, the outcome says so, nothing traps.
    @Test func aFileThatIsNotAFontFailsToRegisterAndFallsBack() throws {
        let url = Self.file("not-a-font.ttf")
        try Data("not a font".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let r = FontRegistry()
        let name = "P0bNotAFont-\(UUID().uuidString)"
        #expect(r.register([ThemeFont(name, url: url)])[name] == .failed)
        #expect(!r.isAvailable(name))
        #expect(TypeRole(.custom(name), .regular, .caption).font(registry: r) == Font.system(.caption, design: .default, weight: .regular))
    }

    @Test func registeringTwiceCallsCoreTextOnce() throws {
        let url = Self.file("twice.ttf")
        try Data("x".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let calls = CallCounter()
        let r = FontRegistry(register: { _ in calls.hit(); return .init(ok: true, alreadyRegistered: false) }, lookup: { _ in true })
        let f = ThemeFont("P0bTwice", url: url)
        let first = r.register([f]), second = r.register([f, f])
        #expect(first == ["P0bTwice": .registered] && second == first)
        #expect(calls.count == 1)
        // CoreText's own "already registered" (another process part got there first) is success, not failure.
        let already = FontRegistry(register: { _ in .init(ok: false, alreadyRegistered: true) }, lookup: { _ in true })
        #expect(already.register([f])["P0bTwice"] == .alreadyAvailable)
    }

    @Test func concurrentRegistrationRegistersOnceAndNeverTraps() throws {
        let url = Self.file("busy.ttf")
        try Data("x".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let calls = CallCounter()
        let names = NameBox()
        // The registration finishes only once a second caller has come: each says so just before it calls, and the two
        // threads below (this one and `other`) are there however few the pool gives.
        let arrived = DispatchSemaphore(value: 0), ended = DispatchSemaphore(value: 0)
        let r = FontRegistry(register: { _ in
            calls.hit()
            arrived.wait(); arrived.wait()
            names.add("P0bBusy")
            return .init(ok: true, alreadyRegistered: false)
        }, lookup: { names.has($0) })
        let f = ThemeFont("P0bBusy", url: url)
        let outcomes = CallCounter()
        let other = Thread { arrived.signal(); _ = r.register([f]); ended.signal() }
        other.start()
        DispatchQueue.concurrentPerform(iterations: 64) { i in
            arrived.signal()
            if i.isMultiple(of: 2) {
                if r.register([f])["P0bBusy"] == .registered { outcomes.hit() }
            } else {
                _ = r.isAvailable("P0bBusy")
            }
        }
        ended.wait()
        #expect(calls.count == 1)
        #expect(outcomes.count == 32, "every caller sees the one outcome")
        #expect(r.isAvailable("P0bBusy"), "available once registered, even if a lookup ran before")
    }

    /// The one injection point registers a theme's fonts (ADR-026: "registered by the Chassis at start").
    @MainActor @Test func makingALookRegistersTheThemesFonts() {
        let f = ThemeFont("P0bLookProbe-\(UUID().uuidString)", url: nil)
        _ = Look(theme: P0bProbe.theme(fonts: [f]))
        #expect(FontRegistry.shared.outcome(for: f) == .missingFile)
    }
}

// MARK: - Source scanners

/// Reads the package's sources (comments and string literals removed) for the scanners.
enum P0bScan {
    static let root = SourceTree.package("LCApple").appendingPathComponent("Sources")   // rk: shared locator

    /// "Target/File.swift" → code with `//` comments removed (string literals kept: the theme-name check needs them).
    static func sources() -> [(path: String, code: String)] {
        guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { return [] }
        var out: [(String, String)] = []
        for case let url as URL in e where url.pathExtension == "swift" {
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let rel = url.path.replacingOccurrences(of: root.path + "/", with: "")
            out.append((rel, stripComments(text)))
        }
        return out.sorted { $0.0 < $1.0 }
    }

    static func stripComments(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            if let r = line.range(of: "//") { return String(line[..<r.lowerBound]) }
            return String(line)
        }.joined(separator: "\n")
    }

    /// Force unwraps, force tries and force casts in `code` (string literals blanked first). `!=`, prefix `!` and
    /// `!` inside strings are not unwraps.
    static func forceUnwraps(_ code: String) -> [String] {
        var rest = code.replacingOccurrences(of: #""(?:[^"\\]|\\.)*""#, with: "\"\"", options: .regularExpression)
        var hits: [String] = []
        func scan(_ pattern: String) {
            guard let re = try? NSRegularExpression(pattern: pattern) else { return }
            let ns = rest as NSString
            hits += re.matches(in: rest, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) }
        }
        scan(#"\btry!"#)
        scan(#"\bas!"#)
        rest = rest.replacingOccurrences(of: #"\b(try|as)!"#, with: "$1", options: .regularExpression)
        scan(#"[\w\)\]]!(?!=)"#)
        return hits
    }

    /// The files P0b wrote or reshaped.
    static let p0bFiles = ["Presentation/Theme/ThemeID.swift", "Presentation/Theme/ThemeTokens.swift",
                           "Presentation/Theme/TokenShapes.swift", "Presentation/Theme/FontRegistry.swift",
                           "Presentation/Theme/Theme.swift", "CommuterThemes/CommuterThemes.swift"]
}

@Suite("P0b: no force unwraps in the theme contract")
struct P0bForceUnwrapTests {
    @Test func theScannerCatchesWhatItClaims() {
        #expect(P0bScan.forceUnwraps("let x = y!") == ["y!"])
        #expect(P0bScan.forceUnwraps("let x = try! f()") == ["try!"])
        #expect(P0bScan.forceUnwraps("let x = a as! B") == ["as!"])
        #expect(P0bScan.forceUnwraps("if a != b, !flag { }").isEmpty)
        #expect(P0bScan.forceUnwraps("Text(\"Hello!\")").isEmpty)
    }

    @Test func theContractFilesHaveNone() {
        let all = Dictionary(uniqueKeysWithValues: P0bScan.sources().map { ($0.path, $0.code) })
        for f in P0bScan.p0bFiles {
            let code = all[f]
            #expect(code != nil, "\(f) is read")
            #expect(P0bScan.forceUnwraps(code ?? "").isEmpty, "\(f): \(P0bScan.forceUnwraps(code ?? ""))")
        }
    }
}
