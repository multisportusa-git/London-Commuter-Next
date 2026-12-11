import AppKit
@testable import Presentation
@testable import Application
@testable import TestSupport
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
import TokenSkins
import CommuterThemes
import CryptoKit
import Foundation
import SwiftUI
import Testing
import TemplateLine

// Change 155 (P2, Line x Convoy; presentation brief section 5). Convoy (theme H) is its own target plus one registry
// line (F10). Each test here was run first against a stub Convoy (registered, every skin `EmptyView`, the design kit's
// raw colours, system type, no fonts) and against a registry without Convoy, and failed; the failing runs are quoted
// in the PR. What must hold is fixed HERE (ids, colour pairs, faces, screens), not read from the code under test.

@MainActor
enum ConvoyProbe {
    static var theme: Theme { TestThemes.theme("convoy") }
    static let now = GoldenRender.now

    /// The faces Convoy's roles name, by PostScript name (named instances of the two variable files).
    /// Nunito-ExtraBold is the board's face for the rider's own route ("Bold your route", N45).
    static let faces = ["Baloo2-ExtraBold", "Baloo2-Bold", "Nunito-Regular", "Nunito-Bold", "Nunito-SemiBold", "Nunito-ExtraBold"]
    static let files = ["Baloo2-wght.ttf", "Nunito-wght.ttf", "OFL-Baloo2.txt", "OFL-Nunito.txt"]

    /// sRGB components of a token colour (the tokens are declared as sRGB hex).
    static func rgb(_ c: Color) -> (Double, Double, Double) {
        let n = NSColor(c).usingColorSpace(.sRGB) ?? .black
        return (Double(n.redComponent) * 255, Double(n.greenComponent) * 255, Double(n.blueComponent) * 255)
    }

    static func contrast(_ a: Color, _ b: Color) -> Double { C149.contrast(rgb(a), rgb(b)) }

    /// `fg` drawn at `alpha` over `bg` (the board dims its headings and details with `.opacity`), as the pixel it makes.
    static func over(_ fg: Color, _ alpha: Double, _ bg: Color) -> Color {
        let f = rgb(fg), b = rgb(bg)
        func mix(_ x: Double, _ y: Double) -> Double { (x * alpha + y * (1 - alpha)) / 255 }
        return Color(.sRGB, red: mix(f.0, b.0), green: mix(f.1, b.1), blue: mix(f.2, b.2))
    }

    /// Every text colour Convoy declares, with every ground it is drawn on (by the Line template, the Chassis default
    /// layouts and the shared shared skin renderers). Fixed here: a pair that drops under 4.5:1 fails.
    static func textPairs(_ t: ThemeTokens) -> [(String, Color, Color)] {
        let c = t.colors
        let ink = c.extra(ConvoyKeys.actionInk, or: .clear), action = c.extra(ConvoyKeys.action, or: .clear)
        var pairs: [(String, Color, Color)] = []
        for (gname, ground) in [("background", c.background), ("surface", c.surface)] {
            for (name, text) in [("textPrimary", c.textPrimary), ("textSecondary", c.textSecondary), ("accent", c.accent),
                                 ("live", c.live), ("warning", c.warning), ("danger", c.danger), ("info", c.info)] {
                pairs.append(("\(name) on \(gname)", text, ground))
            }
        }
        pairs += [
            ("textOnAccent on accent", c.textOnAccent, c.accent),
            ("background on textPrimary (selected chip)", c.background, c.textPrimary),
            ("textPrimary on surfaceRaised (station plate)", c.textPrimary, c.surfaceRaised),
            ("boardText on boardBackground", c.boardText, c.boardBackground),
            ("boardAlert on boardBackground", c.boardAlert, c.boardBackground),
            ("actionInk on action", ink, action),
        ]
        // The shared skin renderers' roles (Change 219): every pair they draw on Convoy's navy plates and board.
        let k = SlotContext(tokens: t, send: { _ in })
        pairs += [
            ("plateText on plateFill", k.plateText, k.plateFill), ("plateSecondary on plateFill", k.plateSecondary, k.plateFill),
            ("plateAccent on plateFill", k.plateAccent, k.plateFill), ("actionText on actionFill", k.actionText, k.actionFill),
            ("boardAccent on boardBackground (platform change, Stops)", k.boardAccent, c.boardBackground),
            ("selectedText on selectedFill (selected tab)", k.selectedText, k.selectedFill),
            ("textOnAccent on plateFill (station glyph)", c.textOnAccent, k.plateFill),
        ]
        // The board dims its words with opacity (headings 0.65, details 0.75, "Calling at" and extra lines 0.8); the dimmed
        // pixel is what is read.
        // Change 219b: the roles of the rest of the Group A spec, and the A1 accent.
        pairs += [
            ("boardSecondary on boardBackground", k.declared(.boardSecondary) ?? .clear, c.boardBackground),
            ("boardStatus on boardBackground (Exp, Delayed)", k.boardStatus, c.boardBackground),
            ("actionText on boardStatus (changed-platform pill)", k.actionText, k.boardStatus),
            ("noticeMark on surface (message triangle)", k.noticeMark, c.surface),
            ("heroText on heroFill", k.heroText, k.heroFill), ("heroAlert on heroFill", k.heroAlert, k.heroFill),
            ("textSecondary on surface (search hint, every theme's secondary text role)", c.textSecondary, c.surface),
            ("accentText on surface", c.accentText, c.surface), ("accentText on background", c.accentText, c.background),
            ("accentText on its 15% tint over background (accessible layout)", c.accentText, over(c.accentText, 0.15, c.background)),
        ]
        let ground = c.boardBackground
        pairs += [
            ("boardText at 0.65 on boardBackground (column headings)", over(c.boardText, 0.65, ground), ground),
            ("boardText at 0.75 on boardBackground (row details)", over(c.boardText, 0.75, ground), ground),
            ("boardText at 0.8 on boardBackground (calling at, hero extras)", over(c.boardText, 0.8, ground), ground),
            ("boardAlert at 0.8 on boardBackground (a cancelled row's extras)", over(c.boardAlert, 0.8, ground), ground),
        ]
        for key in ConvoyKeys.doors { pairs.append(("textPrimary on \(key.rawValue)", c.textPrimary, c.extra(key, or: .clear))) }
        return pairs
    }

    /// The contrast of the strongest 10% of ink in `rows` (columns 40 pt in from each side) against the rows' own
    /// ground, the most common colour there; nil when nothing in the rows differs from that ground (a card's fill alone).
    static func localContrast(_ img: C149.Image, rows: ClosedRange<Int>) -> Double? {
        var counts: [Int: Int] = [:]
        let xs = 40..<(img.w - 40)
        for y in rows { for x in xs { let i = (y * img.w + x) * 4; counts[Int(img.px[i]) << 16 | Int(img.px[i + 1]) << 8 | Int(img.px[i + 2]), default: 0] += 1 } }
        guard let mode = counts.max(by: { $0.value < $1.value })?.key else { return nil }
        let g = (Double(mode >> 16), Double((mode >> 8) & 0xFF), Double(mode & 0xFF))
        var ink: [(Int, (Double, Double, Double))] = []
        for y in rows {
            for x in xs {
                let c = img.rgb(x, y)
                let d = Int(abs(c.0 - g.0) + abs(c.1 - g.1) + abs(c.2 - g.2))
                if d > 24 { ink.append((d, c)) }
            }
        }
        guard !ink.isEmpty else { return nil }
        let strongest = ink.sorted { $0.0 > $1.0 }.prefix(max(1, ink.count / 10)).map { C149.contrast($0.1, g) }.sorted()
        return strongest[strongest.count / 2]
    }

    /// Pixels that differ (sum of channels > 24) from the top-left pixel, the ground.
    static func ink(_ png: Data?) -> Int {
        guard let png, let p = GoldenRender.pixels(png) else { return 0 }
        let g = (Int(p.rgba[0]), Int(p.rgba[1]), Int(p.rgba[2]))
        return PixelScan.count(p.rgba) { r, gg, b, _ in
            abs(Int(r) - g.0) + abs(Int(gg) - g.1) + abs(Int(b) - g.2) > 24
        }
    }

    /// The four screens (and the trip before boarding) as the hosts draw them.
    static func screens() -> [(String, AnyView)] {
        let f05 = LabData.model(.f05, now: now), platforms = LabData.model(.f05, now: now, tab: .platforms)
        var out: [(String, AnyView)] = [
            ("board", LineProbe.boardScreen(f05)), ("find", LineProbe.findScreen(LabData.find(now: now, .results))),
            ("trip-onBoard", LineProbe.tripScreen(LineProbe.trip(.onBoard))), ("trip-atStop", LineProbe.tripScreen(LineProbe.trip(.atStop))),
        ]
        if let p = LineProbe.platformScreen(platforms) { out.append(("platform", p)) }
        return out
    }
}

/// Convoy's colour keys as the test knows them (raw values fixed here).
enum ConvoyKeys {
    static let action = ThemeColorKey("convoy.action")
    static let actionInk = ThemeColorKey("convoy.actionInk")
    static let route = ThemeColorKey("convoy.route")
    static let doors = ["convoy.doorMint", "convoy.doorLilac", "convoy.doorSky", "convoy.doorPink"].map { ThemeColorKey($0) }
}

@Suite("Change 155: Convoy is registered and selectable by id (ADR-025, F10)")
@MainActor
struct ConvoyRegistryTests {
    @Test func convoyIsRegisteredAfterWayfinderAndIsTheFallback() {
        // Grid (P3, Change 156) follows Convoy; this test pins only what comes first.
        #expect(Array(ThemeRegistry.ids.map(\.rawValue).prefix(2)) == ["wayfinder", "convoy"])
        #expect(TestThemes.theme("convoy").id.rawValue == "convoy")
        #expect(ThemeRegistry.defaultTheme.id.rawValue == "convoy", "JB, 10 Dec")
        #expect(ThemeRegistry.theme("Grid").id == ThemeRegistry.defaultTheme.id, "ids are exact")
    }

    /// `-theme convoy` (DEBUG) starts in Convoy; `-themeSafeMode` still wins.
    @Test func theLaunchArgumentSelectsConvoy() {
        #expect(ThemeRegistry.launch(DebugLaunch(arguments: ["app", "-theme", "convoy"])).id.rawValue == "convoy")
        #expect(ThemeRegistry.launch(DebugLaunch(arguments: ["app", "-theme", "grid", "-themeSafeMode"])).id == ThemeRegistry.defaultTheme.id)
    }

    /// A rider who never passes `-theme` gets the saved pair, resolved to a built one (Change 217 added the reader of
    /// `labs.look.v1`'s `theme`): nothing, or Line alone → the default theme, Convoy (JB, 10 Dec); Line × Wayfinder → Wayfinder;
    /// Convoy on Traveler, where it isn't built here (R327) → Traveler's first theme. The entries are pinned here.
    @Test func ridersWithoutTheLaunchArgumentGetTheSavedBuiltPair() throws {
        let suite = "convoy-155-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let entries = [ThemeEntry(TestThemes.theme("wayfinder"), builtFor: [.line, .traveler]),
                       ThemeEntry(ConvoyProbe.theme, builtFor: [.line])]
        let cases: [([String: String]?, String)] = [(nil, "convoy"), (["template": "line"], "convoy"), (["template": "line", "theme": "wayfinder"], "wayfinder"),
                                                     (["template": "line", "theme": "convoy"], "convoy"), (["theme": "convoy"], "convoy"),
                                                     (["template": "traveler", "theme": "convoy"], "wayfinder")]
        for (stored, expected) in cases {
            if let stored { defaults.set(stored, forKey: LabsLook.key) } else { defaults.removeObject(forKey: LabsLook.key) }
            let look = AppLook.make(args: DebugLaunch(arguments: ["app"]), store: LabsLook(defaults: defaults), glyphStore: GlyphColourStore(defaults: defaults), shop: nil, entries: entries)
            #expect(look.theme.id.rawValue == expected, "\(stored ?? [:])")
        }
    }

    @Test func convoyIsALightThemeWithItsOwnTokens() {
        let t = ConvoyProbe.theme
        // KD-2 (JB 21 Oct): Convoy has a Night form; Day stays its own (previews, the Look swatch).
        #expect(t.supports == .both && t.primary == .light && t.tokens(for: .light) == t.tokens && t.tokens(for: .dark) != t.tokens)
        #expect(t.tokens != TestThemes.theme("wayfinder").tokens)
        #expect(t.maxDynamicType == .xxxLarge, "Change 248: JB's text size")
    }
}

@Suite("Change 155: every Convoy text colour reads on every ground it is drawn on (>= 4.5:1)")
@MainActor
struct ConvoyContrastTests {
    @Test func everyDeclaredTextAndGroundPairIsAtLeast4_5To1() {
        let pairs = ConvoyProbe.textPairs(ConvoyProbe.theme.tokens)
        #expect(pairs.count == 45)
        for (name, text, ground) in pairs {
            let r = ConvoyProbe.contrast(text, ground)
            #expect(r >= 4.5, "\(name): \(String(format: "%.2f", r)):1")
        }
    }

    /// The design kit's colours are kept where they are decorative: the ground, the card, the ink, the yellow action
    /// plate and the four door colours are the kit's exact values; Route blue (3.8:1 on white) is kept as a fill.
    @Test func theKitsColoursAreKept() {
        let c = ConvoyProbe.theme.tokens.colors
        func hex(_ col: Color) -> String {
            let (r, g, b) = ConvoyProbe.rgb(col)
            return String(format: "#%02X%02X%02X", Int(r.rounded()), Int(g.rounded()), Int(b.rounded()))
        }
        #expect(hex(c.background) == "#F4F1EA" && hex(c.surface) == "#FFFFFF" && hex(c.textPrimary) == "#0E2A47")
        #expect(hex(c.textSecondary) == "#4A6280" && hex(c.surfaceRaised) == "#FFD23F")
        #expect(hex(c.extra(ConvoyKeys.action, or: .clear)) == "#FFD23F" && hex(c.extra(ConvoyKeys.actionInk, or: .clear)) == "#0E2A47")
        #expect(hex(c.extra(ConvoyKeys.route, or: .clear)) == "#3D7BFF")
        #expect(ConvoyKeys.doors.map { hex(c.extra($0, or: .clear)) } == ["#7FE0C3", "#C9B8FF", "#8FB8FF", "#FFB3C7"])
        #expect(ConvoyProbe.contrast(c.extra(ConvoyKeys.route, or: .clear), c.surface) < 4.5, "why Route blue is a fill, not the text accent")
    }

    /// High Contrast resolves Convoy to the solid pair, door colours included (fills to the background, ink to the
    /// foreground), keeps the sticker outline in the foreground and drops the shadow.
    @Test func highContrastResolvesEveryConvoyColour() {
        let hc = ConvoyProbe.theme.tokens.resolved(ThemeLabExport.solid)
        #expect(hc.material == .solid && hc.shape.offsetShadow == nil)
        #expect(hc.shape.outline == ShapeOutline(width: 2.5, color: .black))
        for key in ConvoyKeys.doors + [ConvoyKeys.action, ConvoyKeys.route] { #expect(hc.colors.extra[key]?.color == .white, "\(key.rawValue)") }
        #expect(hc.colors.extra[ConvoyKeys.actionInk]?.color == .black)
        // The skins-only roles (Change 219): fills become the solid background, ink and marks the solid foreground.
        for key in [ThemeColorKey.plateFill, .actionFill, .selectedFill] { #expect(hc.colors.extra[key]?.color == .white, "\(key.rawValue) is a fill") }
        for key in [ThemeColorKey.boardRule, .heroFill, .markFill] { #expect(hc.colors.extra[key]?.color == .white, "\(key.rawValue) is a fill") }
        for key in [ThemeColorKey.boardSecondary, .boardStatus, .noticeMark, .heroText, .heroAlert] {
            #expect(hc.colors.extra[key]?.color == .black, "\(key.rawValue) is ink")
        }
        for key in [ThemeColorKey.plateText, .plateSecondary, .plateAccent, .actionText, .boardAccent, .selectedText] {
            #expect(hc.colors.extra[key]?.color == .black, "\(key.rawValue) is ink")
        }
    }
}

@Suite("Change 155: Convoy's fonts register, and a missing one falls back (brief failure row 13)")
@MainActor
struct ConvoyFontTests {
    /// The two OFL families are in the bundle, byte for byte the downloaded files (SHA256SUMS, checked here).
    @Test func theBundledFilesMatchTheirChecksums() throws {
        let sums = try #require(ThemeConvoyBundle.url("SHA256SUMS"))
        let lines = try String(contentsOf: sums, encoding: .utf8).split(separator: "\n").map { $0.split(separator: " ", omittingEmptySubsequences: true) }
        #expect(lines.map { String($0[1]) }.sorted() == ConvoyProbe.files.sorted())
        for line in lines {
            let url = try #require(ThemeConvoyBundle.url(String(line[1])), "\(line[1]) is bundled")
            let digest = SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined()
            #expect(digest == String(line[0]), "\(line[1])")
        }
    }

    @Test func everyRoleNamesADeclaredFaceThatRegisters() {
        let t = ConvoyProbe.theme
        #expect(Set(t.fonts.map(\.postScriptName)) == Set(ConvoyProbe.faces))
        #expect(t.fonts.allSatisfy { $0.url != nil })
        let roles = [t.tokens.type.display, t.tokens.type.title, t.tokens.type.body, t.tokens.type.caption, t.tokens.type.numerals, t.tokens.type.board]
        let named = roles.compactMap { if case let .custom(n, _) = $0.family { n } else { nil } }
        #expect(named.count == 6, "every role is Baloo 2 or Nunito")
        #expect(P0bFontContract.problems(t).isEmpty, "\(P0bFontContract.problems(t))")
        let outcomes = FontRegistry.shared.register(t.fonts)
        for face in ConvoyProbe.faces {
            #expect(outcomes[face] == .registered || outcomes[face] == .alreadyAvailable, "\(face): \(String(describing: outcomes[face]))")
            #expect(FontRegistry.shared.isAvailable(face), "\(face) is drawn in its own face")
        }
        // Heavy display and numerals, bold title and caption, regular body, semibold board.
        #expect(t.tokens.type.display.weight == .heavy && t.tokens.type.numerals.weight == .heavy && t.tokens.type.title.weight == .bold)
        #expect(t.tokens.type.body.weight == .regular && t.tokens.type.caption.weight == .bold && t.tokens.type.board.weight == .semibold)
        #expect(t.tokens.type.board.uppercase && t.tokens.type.caption.uppercase)
    }

    /// With no face available (file missing, registration refused), each Convoy role is the system font of its
    /// style and weight, rounded: never a crash; the miss is logged once per face however often it is asked.
    @Test func aMissingFaceIsTheRoundedSystemFontOfTheSameRoleLoggedOnce() {
        let r = FontRegistry(register: { _ in .init(ok: false, alreadyRegistered: false) }, lookup: { _ in false })
        let missing = ConvoyProbe.faces.map { ThemeFont($0, url: nil) }
        #expect(r.register(missing).values.allSatisfy { $0 == .missingFile })
        let t = ConvoyProbe.theme.tokens.type
        for role in [t.display, t.title, t.body, t.caption, t.numerals, t.board] {
            for _ in 0..<3 { #expect(role.font(registry: r) == Font.system(role.style, design: .rounded, weight: role.weight)) }
        }
        #expect(ConvoyProbe.faces.allSatisfy { r.loggedFallbacks[$0] == 1 })
    }

    /// A Convoy whose font files are all missing still draws every screen (the fallback, not a blank or a trap).
    @Test func aConvoyWithoutItsFontFilesStillDrawsEveryScreen() {
        let base = ConvoyProbe.theme
        var tokens = base.tokens
        tokens.type = tokens.type.mapRoles { r in
            var r = r
            if case let .custom(name, fallback) = r.family { r.family = .custom("C155Missing-\(name)", fallback: fallback) }
            return r
        }
        let gone = Theme(id: base.id, tokens: tokens, skins: base.skins, maxDynamicType: base.maxDynamicType,
                         fonts: ConvoyProbe.faces.map { ThemeFont("C155Missing-\($0)", url: nil) })
        for template in [Template.skinsOnly, TemplateLine.template] {
            for (name, view) in ConvoyProbe.screens() {
                let d = LineProbe.draw(view, theme: gone, template: template)
                #expect(ConvoyProbe.ink(d.png) > 5_000, "\(template.id) \(name)")
            }
        }
    }
}

@Suite("Change 155: Line and skins-only screens draw in Convoy (normal, F16 High Contrast, F17 largest text)")
@MainActor
struct ConvoyRenderTests {
    struct Case: CustomTestStringConvertible, Sendable {
        let template: String, variant: GoldenVariant
        var testDescription: String { "\(template)-\(variant == .normal ? "normal" : variant.rawValue)" }
        static let all: [Case] = ["line", "skins-only"].flatMap { t in GoldenVariant.allCases.map { Case(template: t, variant: $0) } }
    }

    @Test(arguments: Case.all)
    func everyScreenDrawsWithItsSlots(_ c: Case) {
        let template = TemplateRegistry.orSkinsOnly(c.template)
        for (name, view) in ConvoyProbe.screens() {
            let d = LineProbe.draw(view, theme: ConvoyProbe.theme, template: template, variant: c.variant)
            #expect(ConvoyProbe.ink(d.png) > 5_000, "\(c.testDescription) \(name): \(ConvoyProbe.ink(d.png)) ink pixels")
            // The Chassis accessible layout (skins-only at F17) builds no slots; everything else reports what it drew.
            if c.template == "line" || c.variant != .largestText {
                #expect(!d.slots.isEmpty, "\(c.testDescription) \(name) reported no slots")
            }
        }
    }

    /// Convoy is not Wayfinder recoloured: a Line board in Convoy differs from the same board in Wayfinder.
    @Test func convoyDrawsDifferentlyFromWayfinder() {
        let board = LineProbe.boardScreen(LabData.model(.f05, now: ConvoyProbe.now))
        #expect(LineProbe.draw(board, theme: ConvoyProbe.theme).png != LineProbe.draw(board, theme: TestThemes.theme("wayfinder")).png)
    }

    /// In light mode (Convoy's only appearance, and what it draws in dark mode too) every band of text in the Line and
    /// skins-only screens, as the phone hosts them, reads at 4.5:1 or better on the ground under it. A band's ground is
    /// the colour most of its pixels have (a white card's fill, not the light-blue screen beside it: C149's
    /// screen-edge ground reads a whole white card as "ink"); its contrast is the median of its strongest 10% of ink.
    @Test(arguments: ["board", "platform", "find", "trip-onBoard", "trip-atStop", "trip-offline"].map { "line/\($0)" }
        + ["board", "platform", "find", "trip-onBoard", "trip-atStop", "trip-offline"].map { "skins-only/\($0)" })
    func everyBandReadsInLight(_ path: String) throws {
        let parts = path.split(separator: "/").map(String.init)
        let look = Look(theme: ConvoyProbe.theme, template: TemplateRegistry.orSkinsOnly(parts[0]))
        let img = try C149.hosted(C149.screen(parts[1], look: look), appearance: .aqua, name: "c155-convoy-\(parts[0])-\(parts[1])-light")
        // Change 265: the thin rule between two board rows (a hairline in the separator role) is a divider, not text; only
        // bands tall enough to hold a line of text are read. (A rule's own contrast is the theme's separator, tested with the tokens.)
        let bands = C149.bands(img).filter { $0.bottom - $0.top >= 8 }
        #expect(bands.count >= 3)
        let weak = bands.compactMap { b -> String? in
            guard let r = ConvoyProbe.localContrast(img, rows: b.top...b.bottom), r < 4.5 else { return nil }
            return "\(b.top)-\(b.bottom): \(String(format: "%.2f", r)):1"
        }
        #expect(weak.isEmpty, "\(path): \(weak)")
    }
}

@Suite("Change 155: Theme Lab completeness is 100% for Convoy (F4), in skins-only and in Line")
@MainActor
struct ConvoyThemeLabTests {
    @Test func convoyIsCompleteInEveryTemplate() throws {
        // Convoy's slice of the shared all-themes export (same clock as ConvoyProbe.now; each theme renders on its own, so the
        // slice is what a Convoy-only export held). Complete = every counted slot and screen drew, none missing.
        #expect(ConvoyProbe.now == GoldenRender.now)
        let shared = try SharedThemeLabExport.skinsLineAndTraveler()
        let dir = shared.dir, root = shared.root
        #expect(root.results["convoy"] != nil && root.tripResults["convoy"] != nil)
        let board = SharedThemeLabExport.totals(root.results["convoy"]), trip = SharedThemeLabExport.totals(root.tripResults["convoy"])
        #expect(board.required > 0 && board.drawn == board.required && trip.required > 0 && trip.drawn == trip.required,
                "skins-only board \(board.drawn)/\(board.required) trip \(trip.drawn)/\(trip.required)")
        let r = try #require(root.results["convoy"])
        for variant in ["F05", "F05-F16", "F05-F17-themeMax", "F05-dark"] {
            let f05 = try #require(r[variant], "\(variant)")
            for slot in ["boardHeader", "boardTabs", "boardFilters", "board", "board-platforms", "callingPoints", "boardMessages",
                         "boardFooter", "platformHero", "screenTitle", "search", "stationList", "screen-board", "screen-platform", "screen-find"] {
                #expect(f05[slot] == "drawn", "convoy \(variant) \(slot): \(f05[slot] ?? "no entry")")
            }
        }
        for f in ["F06", "F07", "F08"] { #expect(r[f]?["states"] == "drawn", "convoy \(f) states") }
        let line = try JSONDecoder().decode(ThemeLabExport.Report.self, from: Data(contentsOf: dir.appendingPathComponent("template-line/completeness.json")))
        var lineMissing: [String] = []
        for results in [line.results, line.tripResults] {
            for (theme, fixtures) in results where theme == "convoy" {
                for (key, entries) in fixtures {
                    for (slot, status) in entries where !status.hasPrefix("drawn") && status != "not shown in this state"
                        && status != ThemeLabExport.themeSkinLabel {
                        lineMissing.append("\(theme)/\(key)/\(slot): \(status)")
                    }
                }
            }
        }
        lineMissing.sort()
        let lineBoard = SharedThemeLabExport.totals(line.results["convoy"]), lineTrip = SharedThemeLabExport.totals(line.tripResults["convoy"])
        #expect(lineBoard.required > 0 && lineBoard.drawn == lineBoard.required && lineTrip.required > 0 && lineTrip.drawn == lineTrip.required,
                "line board \(lineBoard.drawn)/\(lineBoard.required) trip \(lineTrip.drawn)/\(lineTrip.required): \(lineMissing)")
        #expect(line.results["convoy"]?["F05-F17"]?["screen-board"] == "drawn", "Line draws itself at the largest size in Convoy")
    }
}

/// The ThemeConvoy target's bundle, found from the test bundle's neighbours (SwiftPM puts every target's resource
/// bundle next to the test bundle), so the test reads the files the app ships.
enum ThemeConvoyBundle {
    static func url(_ file: String) -> URL? {
        let dir = Bundle.module.bundleURL.deletingLastPathComponent()
        let candidates = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        guard let bundle = candidates.first(where: { $0.lastPathComponent.hasSuffix("ThemeConvoy.bundle") }).flatMap(Bundle.init(url:)) else { return nil }
        return bundle.url(forResource: file, withExtension: nil, subdirectory: "Fonts")
    }
}

/// Renders of Line x Convoy (and skins-only x Convoy) for JB to look at. Written only when the folder exists
/// (`CONVOY_RENDER_DIR`, else /tmp/claude-503/p2-renders), so an ordinary `swift test` writes nothing.
@Suite("Change 155: renders for review")
@MainActor
struct ConvoyRenderExportTests {
    static let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CONVOY_RENDER_DIR"] ?? "/tmp/claude-503/p2-renders")

    @Test func writeRenders() throws {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: Self.folder.path, isDirectory: &isDir), isDir.boolValue else { return }
        let now = ConvoyProbe.now
        let f05 = LabData.model(.f05, now: now), platforms = LabData.model(.f05, now: now, tab: .platforms)
        var shots: [(String, AnyView)] = [
            ("board-f05", LineProbe.boardScreen(f05)), ("board-busstop-M", LineProbe.boardScreen(LineProbe.busStop(now: now))),
            ("board-f07-failed", LineProbe.boardScreen(LabData.model(.f07, now: now))),
            ("find-results", LineProbe.findScreen(LabData.find(now: now, .results))),
            ("trip-onboard", LineProbe.tripScreen(LineProbe.trip(.onBoard))), ("trip-atstop", LineProbe.tripScreen(LineProbe.trip(.atStop))),
            ("trip-end-prompt", LineProbe.tripScreen(LineProbe.trip(.closeConfirm))),
        ]
        if let p = LineProbe.platformScreen(platforms) { shots.append(("platform-f05", p)) }
        for template in [TemplateLine.template, Template.skinsOnly] {
            for (suffix, variant) in [("", GoldenVariant.normal), ("-F16", .highContrast), ("-F17", .largestText)] {
                for (name, view) in shots {
                    let png = try #require(LineProbe.draw(view, theme: ConvoyProbe.theme, template: template, variant: variant).png, "\(name)")
                    try png.write(to: Self.folder.appendingPathComponent("\(template.id.rawValue)-convoy-\(name)\(suffix).png"))
                }
            }
        }
    }
}
