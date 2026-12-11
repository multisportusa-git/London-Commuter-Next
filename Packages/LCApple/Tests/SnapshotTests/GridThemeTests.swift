import ThemeConvoy
import AppKit
@testable import Presentation
@testable import Application
@testable import Domain
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import CommuterThemes
import CryptoKit
import Foundation
import ImageIO
import SwiftUI
import Testing
@testable import TemplateLine
@testable import ThemeGrid
import UniformTypeIdentifiers

// P3 Line x Grid (theme J, Change 156). Grid is the F1 pit-wall look: charcoal panel wall, light seams, Michroma
// neon-outline headings and numerals, Titillium Web body, F1 red for state. Dark only. The Volume 3 render of it had
// Michroma (very wide) colliding with its neighbours ("08:47" over "Home", door labels run together); these tests hold
// the build to "nothing overlaps or clips at any text size Line draws it at".

// MARK: fonts

@Suite("Grid: the fonts (P0b font contract, ADR-026)")
@MainActor
struct GridFontTests {
    static let faces: [(ps: String, file: String, sha: String)] = [
        ("Michroma-Regular", "Michroma-Regular.ttf", "b62301163788bc5b7f8fcac0b74b184e34e1827e577b499ecb724da065098f87"),
        ("TitilliumWeb-Regular", "TitilliumWeb-Regular.ttf", "7b6b4452c65cc8b8522e92e7d4d4c2e6d7675341ceafd041bb6bd30297517ea5"),
        ("TitilliumWeb-SemiBold", "TitilliumWeb-SemiBold.ttf", "7c92f15302d7ac1836015cb9cf4068796406667b304a061b75df8e11f1648c81"),
        ("TitilliumWeb-Bold", "TitilliumWeb-Bold.ttf", "e2e8e1812041e2c5868f1d03ac24994312052c5381cca2e80748f08cb7e13093"),
    ]

    static var roles: [(String, TypeRole)] {
        let t = ThemeGrid.theme.tokens.type
        return [("display", t.display), ("title", t.title), ("body", t.body), ("caption", t.caption), ("numerals", t.numerals), ("board", t.board)]
    }

    @Test func theThemeListsEachFaceByItsPostScriptNameAndTheFilesAreTheDownloadedOnes() throws {
        #expect(ThemeGrid.theme.fonts.map(\.postScriptName) == Self.faces.map(\.ps))
        for (face, font) in zip(Self.faces, ThemeGrid.theme.fonts) {
            let url = try #require(font.url, "\(face.ps): file missing from the bundle")
            #expect(url.lastPathComponent == face.file)
            let sha = SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined()
            #expect(sha == face.sha, "\(face.file) is not the file JB approved")
            // The licences travel with the fonts (SIL OFL 1.1).
            let files = try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)
            #expect(Set(["Michroma-OFL.txt", "TitilliumWeb-OFL.txt"]).isSubset(of: files), "\(files)")
        }
    }

    @Test func everyFaceRegistersAndResolves() {
        let outcomes = ThemeRegistry.registerFonts([ThemeGrid.theme])
        for face in Self.faces {
            #expect(outcomes[face.ps] == .registered || outcomes[face.ps] == .alreadyAvailable, "\(face.ps): \(String(describing: outcomes[face.ps]))")
            #expect(FontRegistry.shared.isAvailable(face.ps), "\(face.ps) does not resolve in CoreText")
        }
        #expect(TestThemes.all.first { $0.id == .grid } != nil)
    }

    @Test func everyCustomRoleNamesAListedFace() {
        let listed = Set(ThemeGrid.theme.fonts.map(\.postScriptName))
        var named = Set<String>()
        for (role, r) in Self.roles {
            guard case let .custom(name, _) = r.family else { Issue.record("\(role) is not a custom face"); continue }
            #expect(listed.contains(name), "\(role) names \(name), which the theme does not ship")
            named.insert(name)
        }
        #expect(named.contains("Michroma-Regular") && named.contains("TitilliumWeb-Regular"))
    }
}

// MARK: tokens

@Suite("Grid: tokens")
@MainActor
struct GridTokenTests {
    static let solid = SolidContrast(foreground: .white, background: .black)

    @Test func gridIsRegisteredAndSelectableByIdAndLaunchArgument() {
        #expect(ThemeRegistry.ids.contains(.grid) && ThemeID.grid.rawValue == "grid")
        #expect(ThemeRegistry.ids.map(\.rawValue) == ["wayfinder", "convoy", "grid"], "JB, 10 Dec: Wayfinder, Convoy, Grid")
        #expect(TestThemes.theme("grid").id == .grid)
        #expect(ThemeRegistry.launch(DebugLaunch(arguments: ["app", "-theme", "grid"])).id == .grid)
        #expect(ThemeRegistry.defaultTheme.id == .convoy, "JB, 10 Dec; Grid is not the default")
    }

    // Grid was dark only until KD-4 (JB 21 Oct: Grid on Auto, FIX NOW): its two forms are checked by
    // NightDayFormsKDWiringTests.gridWearsItsDayFormByDayAndItsNightFormByNight.

    @Test func displayAndNumeralsHaveTheNeonOutlineAndGlowAndEveryWideRoleMayShrink() throws {
        let t = ThemeGrid.theme.tokens
        #expect(t.type.display.effect?.outline != nil && t.type.numerals.effect?.outline != nil)
        #expect(t.motion.glowAllowed && t.type.display.effect?.glow != nil)
        for (name, role) in [("display", t.type.display), ("title", t.type.title), ("numerals", t.type.numerals)] {
            let m = try #require(role.minimumScale, "\(name) has no minimum scale")
            #expect(m > 0.4 && m < 1, "\(name): \(m)")
        }
    }

    @Test func highContrastAndReduceMotionDropTheGlow() {
        let g = ThemeGrid.theme
        let hc = g.drawnTokens(.dark, solid: Self.solid, reduceMotion: false)
        let all = [hc.type.display, hc.type.title, hc.type.body, hc.type.caption, hc.type.numerals, hc.type.board]
        #expect(all.allSatisfy { $0.effect == nil }, "High Contrast draws no outline or glow")
        #expect(hc.colors.glow == nil && hc.material == .solid && hc.colors.background == .black)
        let rm = g.drawnTokens(.dark, solid: nil, reduceMotion: true)
        #expect(rm.type.display.effect?.glow == nil && rm.type.numerals.effect?.glow == nil && rm.colors.glow == nil, "Reduce Motion drops the glow")
        #expect(rm.type.display.effect?.outline != nil, "the static outline stays")
        #expect(rm.motion.vehicleMotion == .step)
    }

    /// Every pair the theme declares, computed: >= 4.5:1, and the declared list covers each text colour on each ground.
    @Test func declaredContrastPairsAreComputedAndMeetFourPointFive() throws {
        let pairs = GridTokens.contrastPairs
        #expect(pairs.count >= 24)
        for p in pairs { #expect(GridContrast.ratio(p.fg, p.bg) >= 4.5, "\(p.name): \(GridContrast.ratio(p.fg, p.bg))") }
        let c = ThemeGrid.theme.tokens.colors
        for fg in [c.textPrimary, c.textSecondary, c.accent, c.live, c.warning, c.danger, c.info] {
            for bg in [c.background, c.surface, c.surfaceRaised] {
                #expect(GridContrast.ratio(fg, bg) >= 4.5, "a text colour on a ground")
                #expect(pairs.contains { $0.fg == fg && $0.bg == bg }, "undeclared pair")
            }
        }
        #expect(GridContrast.ratio(c.textOnAccent, c.accent) >= 4.5)
        #expect(GridContrast.ratio(c.boardText, c.boardBackground) >= 4.5)
        // The seam round a plate or a chip is a UI boundary (WCAG 1.4.11): 3:1 on the ground and on the plate.
        #expect(GridContrast.ratio(c.separator, c.background) >= 3 && GridContrast.ratio(c.separator, c.surface) >= 3)
    }

    @Test func f1RedAndTheNeonPaletteAreThere() throws {
        let c = ThemeGrid.theme.tokens.colors
        #expect(c.extra[.f1Red]?.color == Color(hex: "#E10600"))
        #expect(c.extra[.neonFill]?.color == Color(hex: "#2B3FB8") && c.extra[.neonEdge]?.color == Color(hex: "#E6EEFF"))
        #expect(c.extra[.lightSeam]?.color == Color(hex: "#D6E2FF"))
        #expect(c.background != c.surface)
    }

    @Test func linesTextLimitIsCappedByGridAndNothingElseIsCapped() throws {
        let g = ThemeGrid.theme, line = TemplateLine.template
        let cap = try #require(g.maxDynamicTypeInTemplates, "Michroma is too wide for the largest sizes: Grid must cap Line")
        #expect(cap < .accessibility5, "the cap must be below the largest size")
        #expect(line.textLimit(line.board, theme: g) == cap && line.textLimit(line.trip, theme: g) == cap)
        #expect(Template.skinsOnly.textLimit(Template.skinsOnly.board, theme: g) == g.maxDynamicType)
    }
}

// MARK: Line draws in Grid

@Suite("Grid: Line draws every screen with every slot")
@MainActor
struct GridLineTests {
    @Test func everyLineScreenDrawsInGrid() {
        for (name, view) in LineProbe.allScreens() {
            let d = LineProbe.draw(view, theme: ThemeGrid.theme)
            #expect(!LineProbe.isBlank(d.png), "\(name): blank")
            #expect(!d.slots.isEmpty && !d.fields.isEmpty, "\(name): reported no slots/fields")
            let wayfinder = LineProbe.draw(view, theme: TestThemes.theme("wayfinder"))
            #expect(d.png != wayfinder.png, "\(name): Grid draws like Wayfinder")
            #expect(d.slots == wayfinder.slots && d.fields == wayfinder.fields, "\(name): Grid drops slots or fields Line draws in Wayfinder")
        }
    }

    @Test func theSkinsOnlyTemplateDrawsEveryScreenInGridToo() {
        for (name, view) in LineProbe.allScreens() {
            let d = LineProbe.draw(view, theme: ThemeGrid.theme, template: .skinsOnly)
            #expect(!LineProbe.isBlank(d.png), "\(name): blank in skins-only x Grid")
        }
        #expect(ThemeGrid.theme.drawn.isSuperset(of: [.boardHeader, .boardTabs, .board, .boardFooter, .states, .platformHero, .screenTitle, .search, .stationList]))
    }

    @Test func gridOpensTheLineThemeLabAt100Percent() throws {
        let dir = try SharedThemeLabExport.skinsLineAndTraveler().dir
        let line = try JSONDecoder().decode(ThemeLabExport.Report.self, from: Data(contentsOf: dir.appendingPathComponent("template-line/completeness.json")))
        #expect(line.complete && line.percent == 100 && line.tripComplete && line.tripPercent == 100)
        let grid = try #require(line.results["grid"])
        for variant in ["F05", "F05-F16", "F05-F17"] {
            #expect(grid[variant]?["screen-board"]?.hasPrefix("drawn") == true, "\(variant)")
        }
        // Above Grid's cap the one-column layout draws, in Grid's skins (Change 248; Line's limit is lowered by the theme).
        #expect(grid["F05-F17"]?["screen-board"] == "drawn (one-column layout)")
        let tripF17 = try #require(line.tripResults["grid"]?["trip-onBoard-F17"]?["screen-trip"])
        #expect(tripF17 == "drawn (one-column layout)")
    }

    @Test func highContrastDrawsGridSolidWithoutTheNeon() throws {
        for (name, view) in LineProbe.allScreens() {
            let hc = LineProbe.draw(view, theme: ThemeGrid.theme, variant: .highContrast)
            let png = try #require(hc.png)
            #expect(LineProbe.colouredPixels(png) == 0, "\(name): High Contrast draws only black and white")
        }
    }
}

// MARK: skins-only x Grid shows a row's words as Wayfinder does

@Suite("Grid: a skins-only board row shows every word Wayfinder shows")
@MainActor
struct GridSkinsOnlyRowWordsTests {
    /// The words of a board row (the row fields; a screen's other slots report their own).
    static let rowFields: Set<SlotField> = [.scheduled, .destination, .direction, .platform, .status, .countdown, .via, .origin,
                                            .terminus, .replacementBus, .coaches, .uncertainty, .reason, .position]

    /// What Wayfinder's row draws for `r` (ThemeWayfinder's board row and its detail line), as fields.
    static func wayfinderFields(_ r: BoardRowModel) -> Set<SlotField> {
        var f: Set<SlotField> = [.scheduled, .destination, .platform]
        if r.direction != nil { f.insert(.direction) }
        f.insert(r.isCancelled || r.status != nil ? .status : .countdown)
        if !r.vias.isEmpty { f.insert(.via) }
        if r.origin != nil { f.insert(.origin) }
        if r.terminus != nil { f.insert(.terminus) }
        if r.replacementBus != nil { f.insert(.replacementBus) }
        if r.coaches != nil { f.insert(.coaches) }
        if r.uncertainty != nil { f.insert(.uncertainty) }
        if r.reason != nil { f.insert(.reason) }
        if r.currentLocation != nil { f.insert(.position) }
        return f
    }

    /// Grid draws a skins-only row with the shared renderers, so it reports exactly the fields and slots Wayfinder's row does
    /// (the words are fixed in every theme), over fixtures that carry every kind of word (a change, via, reason, replacement
    /// bus, coaches...) so the comparison is not vacuous.
    @Test func everyFixtureRowDrawsWayfindersWords() {
        var covered: Set<SlotField> = []
        for fixture in LabFixture.allCases {
            let m = LabData.model(fixture, now: LineProbe.now)
            covered.formUnion(m.rows.reduce(into: Set<SlotField>()) { $0.formUnion(Self.wayfinderFields($1)) })
            let grid = LineProbe.draw(LineProbe.boardScreen(m), theme: ThemeGrid.theme, template: .skinsOnly)
            let wayfinder = LineProbe.draw(LineProbe.boardScreen(m), theme: TestThemes.theme("wayfinder"), template: .skinsOnly)
            #expect(grid.fields == wayfinder.fields && grid.slots == wayfinder.slots, "\(fixture.rawValue)")
            #expect(!LineProbe.isBlank(grid.png) && grid.png != wayfinder.png, "\(fixture.rawValue): blank or not Grid's own look")
        }
        #expect(covered.isSuperset(of: [.via, .reason, .replacementBus, .coaches]), "\(covered)")
    }

    // The order of a row's other words is the shared renderer's (Change 220: Grid draws no row of its own); Wayfinder's
    // proof manifest and `SkinRenderersTests` guard it.
}

// MARK: contrast of Line x Grid, in both system appearances

@Suite("Grid: every band of text reads, Day in system light and Night in system dark")
@MainActor
struct GridContrastTests {
    struct Case: CustomTestStringConvertible, Sendable {
        let template: String, screen: String, largest: Bool
        var name: String { "grid-\(template)-\(screen)\(largest ? "-largest" : "")" }
        var testDescription: String { name }
        static let all: [Case] = ["line", "skins-only"].flatMap { t in
            C149.Case.screens.flatMap { s in [false, true].map { Case(template: t, screen: s, largest: $0) } }
        }
    }

    @Test(arguments: Case.all)
    func everyBandReadsAtFourPointFiveInBothAppearances(_ c: Case) throws {
        let look = Look(theme: ThemeGrid.theme, template: TemplateRegistry.orSkinsOnly(c.template))
        let size: DynamicTypeSize = c.largest ? .accessibility5 : .large
        for (appearance, tag, form) in [(NSAppearance.Name.darkAqua, "dark", Appearance.dark), (.aqua, "light", .light)] {
            // A text field with no style of its own is drawn `.plain`, which is what `.automatic` is on the iPhone (on the Mac
            // it is a black bezel with a grey rim the phone never draws, and a row band measures that rim, not the words).
            let screen = C149.screen(c.screen, look: look).textFieldStyle(.plain)
            let img = try C149.hosted(screen, appearance: appearance, typeSize: size, name: "\(c.name)-\(tag)")
            // The panel fills and seams are not text: a charcoal plate on the darker ground is deliberately quiet (it is
            // measured by the declared pairs and the seam's own 3:1 below), so pixels of those colours are not ink.
            // Each form is measured on its own colours (KD-4: Night in system dark, Day in system light).
            let tokens = ThemeGrid.theme.tokens(for: form), t = tokens.colors
            // Day's panel seam is its own blue neon (`dayNeonSeam`), not the separator: a UI boundary too, so not ink.
            let seam = tokens.shape.outline?.color ?? t.separator
            // The Chassis accessible layout's bordered buttons are a faint plate of the control tint (`accentText`) over
            // the ground: skipped by that colour at low strength only, so words in the tint itself are still measured. The same for the 1 pt seam
            // round a skins-only panel or button (a UI boundary held to 3:1 by GridSkinsOnlyContrastTests, not text).
            // skins-only only: the F1 Red fill of the primary action and selected tab is a fill, not text (its white label is the
            // declared pair `white on F1 Red`, 4.97:1), and the 1 pt seam on a plate is a UI boundary held to 3:1 by
            // GridSkinsOnlyContrastTests. Line's cases keep the stricter measure.
            // Change 248: at the largest size Line gives way (Grid caps it at accessibility1) to Grid's own shared skin renderers in
            // one column, so the skins-only measure applies there too.
            let red = GridTokens.f1Red
            let commuter = c.template == "skins-only" || c.largest
            // Day only: each panel sits in a soft neon-blue glow (a blurred offsetShadow of the neon fill at 35%, stacked panels a
            // little more); its fade over the ground is decorative light, not ink, so the glow's colour is a plate up to 50%.
            // The same glow falls on a panel round a button (the "I'm on" plate): panel to neon is an edge too (KD8, 1.12:1 band
            // at the at-stop trip's red button).
            let glow = form == .light ? [GridTokens.neonFill] : []
            let glowEdges: [(from: Color, to: Color)] = form == .light ? [t.surface, t.surfaceRaised, t.background].map { (from: $0, to: GridTokens.neonFill) } : []
            let bands = GridBands.bands(img, ignoring: [t.surface, t.surfaceRaised, t.separator, seam] + (commuter ? [red] : []),
                                        plates: [t.accentText] + glow + (commuter ? [t.separator, seam] : []), plateStrength: form == .light ? 0.5 : 0.35,
                                        edges: commuter ? [(from: t.surface, to: t.separator), (from: t.surfaceRaised, to: t.separator),
                                                           (from: t.surface, to: seam), (from: t.surfaceRaised, to: seam),
                                                           (from: t.surface, to: red), (from: t.background, to: red),
                                                           (from: t.separator, to: red), (from: seam, to: red),
                                                           // Day's white label on the red primary action (white on F1 Red, a declared pair): its anti-aliased rim.
                                                           (from: t.surfaceRaised, to: red)] + glowEdges : glowEdges)
            #expect(bands.count >= 3, "\(c.name) \(tag): \(bands.count) bands")
            // Not text: a hairline or a rounded corner (under 13 px tall at @2x: a line of text is taller). No contrast
            // floor: faint words (a system placeholder can measure ~1.3:1) are exactly what this must catch.
            // Every band reads at 4.5:1, the find field's placeholder included (Change 164: the theme's readable secondary).
            let weak = bands.filter { $0.contrast < 4.5 && $0.bottom - $0.top >= 12 }
            #expect(weak.isEmpty, "\(c.name) \(tag): unreadable bands \(weak)")
        }
    }
}

// MARK: text fit

/// The point size of each Dynamic Type style at each size (Apple's type table; the Mac does not scale text, so the fit tests
/// use stand-in sizes, as LineLargeTextTests does).
enum GridType {
    static let sizes: [DynamicTypeSize] = [.large, .xLarge, .xxLarge, .xxxLarge, .accessibility1, .accessibility2, .accessibility3,
                                           .accessibility4, .accessibility5]

    /// (large, xxxLarge, accessibility5) points per style.
    private static func anchors(_ s: Font.TextStyle) -> (CGFloat, CGFloat, CGFloat) {
        switch s {
        case .largeTitle: (34, 40, 60)
        case .title: (28, 34, 56)
        case .title2: (22, 28, 54)
        case .title3: (20, 26, 51)
        case .headline: (17, 23, 53)
        case .body: (17, 23, 53)
        case .callout: (16, 22, 51)
        case .subheadline: (15, 21, 49)
        case .footnote: (13, 19, 46)
        case .caption: (12, 18, 44)
        default: (11, 17, 40)
        }
    }

    static func points(_ style: Font.TextStyle, _ size: DynamicTypeSize) -> CGFloat {
        let (l, x, a) = anchors(style)
        guard let i = sizes.firstIndex(of: size) else { return l }
        if i <= 3 { return l * pow(x / l, CGFloat(i) / 3) }
        return x * pow(a / x, CGFloat(i - 3) / 5)
    }

    static func postScript(_ r: TypeRole) -> String? {
        if case let .custom(name, _) = r.family { name } else { nil }
    }

    /// Advance width of `text` in `role` at `size`, in points, by CoreText with the real face.
    static func width(_ text: String, _ role: TypeRole, _ size: DynamicTypeSize) -> CGFloat {
        guard let name = postScript(role), let font = NSFont(name: name, size: points(role.style, size)) else { return .infinity }
        let shown = role.uppercase ? text.uppercased() : text
        return (shown as NSString).size(withAttributes: [.font: font]).width
    }

    /// The stand-in font for a role at a size (Font.custom with the real face at the scaled point size).
    static func font(_ role: TypeRole, _ size: DynamicTypeSize) -> Font {
        guard let name = postScript(role) else { return .system(size: points(role.style, size)) }
        return .custom(name, fixedSize: points(role.style, size))
    }
}

@Suite("Grid: nothing overlaps or clips at any size Line draws it at")
@MainActor
struct GridFitTests {
    /// The faces are registered here: the widths are measured with `NSFont(name:)`, which is nil (every width `inf`) when
    /// this suite runs before the font-contract suite has registered them (train-c full run, 16 Oct).
    init() { _ = ThemeRegistry.registerFonts([ThemeGrid.theme]) }

    /// The words that cannot be broken without cutting a word, from London's stops and the fixtures.
    static let longWords = ["Peninsula", "Southeastern", "Bexleyheath", "Westcombe", "Sevenoaks", "Gravesend", "Woolwich", "Eastbound"]
    static let screenWidth: CGFloat = 390

    private var tokens: ThemeTokens { ThemeGrid.theme.tokens }

    /// The room a place name has: the screen less its padding, the rail and its gap (the narrowest layout, the stacked one).
    private func room(_ size: DynamicTypeSize) -> CGFloat {
        let rail = LineColumn.width(LineMetrics.nodeCap)  // widest the rail ever is
        return Self.screenWidth - 2 * Space.l - rail - Space.s
    }

    /// Where the Chassis hands over: the largest size at which the heading roles still fit the room (every long word, at the
    /// role's smallest scale).
    private func largestFittingSize() -> DynamicTypeSize {
        var best = DynamicTypeSize.large
        for size in GridType.sizes {
            let fits = [tokens.type.display, tokens.type.title].allSatisfy { role in
                Self.longWords.allSatisfy { GridType.width($0, role, size) * (role.minimumScale ?? 1) <= room(size) }
            }
            if fits { best = size } else { break }
        }
        return best
    }

    @Test func theCapIsTheLargestSizeTheHeadingsFitAt() throws {
        let cap = try #require(ThemeGrid.theme.maxDynamicTypeInTemplates)
        #expect(cap <= largestFittingSize(), "Grid's cap \(cap) is above the largest size where every heading word fits: \(largestFittingSize())")
        #expect(cap >= .xxxLarge, "Grid keeps Line through the large (non-accessibility) sizes at least")
    }

    @Test func everyLongWordFitsItsRoomAtEverySizeUpToTheCap() throws {
        let cap = try #require(ThemeGrid.theme.maxDynamicTypeInTemplates)
        for size in GridType.sizes where size <= cap {
            for (name, role) in [("display", tokens.type.display), ("title", tokens.type.title)] {
                for word in Self.longWords {
                    let w = GridType.width(word, role, size) * (role.minimumScale ?? 1)
                    #expect(w <= room(size), "\(name) \(size): \(word) is \(w) pt in \(room(size)) pt")
                }
            }
        }
    }

    /// skins-only x Grid's board header: the station name (Michroma `title`, two lines at most) shares its row with the
    /// mode glyph and the 44 pt search button inside a padded panel. Up to skins-only's cap (`maxDynamicType`; above it the
    /// Chassis accessible layout draws), every long word fits that room at the role's smallest scale, so it never breaks.
    @Test func theSkinsOnlyHeaderNameFitsBesideTheGlyphAndSearchUpToTheCap() throws {
        let cap = try #require(ThemeGrid.theme.maxDynamicType)
        let role = tokens.type.title
        for size in GridType.sizes where size <= cap {
            let glyph = GridType.points(.body, size) * 1.3
            let room = Self.screenWidth - 2 * Space.l - 2 * Space.m - glyph - 44 - 2 * Space.m
            for word in Self.longWords {
                let w = GridType.width(word, role, size) * (role.minimumScale ?? 1)
                #expect(w <= room, "header \(size): \(word) is \(w) pt in \(room) pt")
            }
        }
    }

    // MARK: the rail row, measured

    private func measure(_ size: DynamicTypeSize, time: String, place: String) -> RowFrames {
        let frames = RowFrames()
        let ctx = SlotContext(tokens: tokens, send: { _ in })
        let palette = LinePalette(ctx)
        let numerals = tokens.type.numerals, title = tokens.type.title
        let row = LineRailRow(node: .next, above: .ahead, below: .ahead, palette: palette, time: {
            Text(time).font(GridType.font(numerals, size)).monospacedDigit().fixedSize().reportsGridFrame("time")
        }, content: {
            Text(place).font(GridType.font(title, size)).fixedSize(horizontal: false, vertical: true).reportsGridFrame("content")
        })
        .padding(.horizontal, Space.l)
        .frame(width: Self.screenWidth)
        .coordinateSpace(name: "row")
        .environment(\.dynamicTypeSize, size)
        .onPreferenceChange(GridFrameKey.self) { f in
            frames.time = f["time"] ?? .zero
            frames.content = f["content"] ?? .zero
        }
        let host = NSHostingView(rootView: row)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: Self.screenWidth, height: 1200), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        for _ in 0..<4 {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        return frames
    }

    @Test func theTimeNeverCrossesTheRailOrThePlaceAtAnySize() throws {
        let cap = try #require(ThemeGrid.theme.maxDynamicTypeInTemplates)
        for size in GridType.sizes where size <= cap {
            for time in ["08:47", "23:59", "00:00"] {
                for place in ["Home", "Cannon Street", "Greenwich Peninsula North"] {
                    let f = measure(size, time: time, place: place)
                    let label = "\(size) \(time) / \(place): time \(f.time) place \(f.content)"
                    #expect(f.time.width > 0 && f.content.width > 0, "row not laid out: \(label)")
                    #expect(f.content.maxX <= Self.screenWidth - Space.l + 0.5, "the place leaves the screen: \(label)")
                    if size.isAccessibilitySize {
                        #expect(f.time.minX >= Space.l - 0.5, "the time leaves the screen: \(label)")
                        #expect(f.time.maxY <= f.content.minY + 0.5, "the time overlaps the place: \(label)")
                    } else {
                        // The column is 62 pt scaled with body text on the phone (a Mac render does not scale it): the time
                        // fits it, so it never spills left of the row.
                        let column = 62 * GridType.points(.body, size) / 17
                        #expect(f.time.width <= column, "the time is wider than its column (\(column) pt): \(label)")
                        // Beside: the node's column (never narrower than the node) sits between the time and the place.
                        #expect(f.content.minX - f.time.maxX >= LineColumn.width(18), "the time runs into the rail: \(label)")
                    }
                }
            }
        }
    }

    // MARK: Line x Grid's own numerals: the glyph widths of "08:47" at the role's size, in the time column

    @Test func theNumeralsFitTheirColumnBesideThePlace() throws {
        let numerals = tokens.type.numerals
        // The column is 62 pt at the default size and scales with body text (`LineRailRow.timeWidth`), at every size Line
        // draws Grid at (up to the cap).
        let cap = try #require(ThemeGrid.theme.maxDynamicTypeInTemplates)
        for size in GridType.sizes where size <= cap {
            let column = 62 * GridType.points(.body, size) / 17
            let w = GridType.width("00:00", numerals, size)
            #expect(w <= column, "\(size): '00:00' is \(w) pt in a \(column) pt column")
        }
    }
}

private struct GridFrameKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) { value.merge(nextValue()) { $1 } }
}

private extension View {
    func reportsGridFrame(_ name: String) -> some View {
        background(GeometryReader { Color.clear.preference(key: GridFrameKey.self, value: [name: $0.frame(in: .named("row"))]) })
    }
}

// MARK: helpers

enum GridContrast {
    /// A colour the Mac cannot read counts as luminance 0.5 (the ratio then fails a 4.5 check loudly enough).
    static func luminance(_ c: Color) -> Double {
        func lin(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        guard let s = NSColor(c).usingColorSpace(.sRGB) else { return 0.5 }
        return 0.2126 * lin(Double(s.redComponent)) + 0.7152 * lin(Double(s.greenComponent)) + 0.0722 * lin(Double(s.blueComponent))
    }

    static func ratio(_ a: Color, _ b: Color) -> Double {
        let la = luminance(a), lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }
}

/// `C149.bands` (Change 143/149's band measure) with the pixels of some non-text colours (plates, seams) not counted as ink.
@MainActor
enum GridBands {
    /// `ignoring`: plate colours skipped anywhere on the line from the ground to them (fills, seams and their edges).
    /// `plates`: colours drawn as a faint plate over the ground (a bordered button's tint), skipped only up to
    /// `plateStrength` along that line, so text in the colour itself still counts as ink.
    static func bands(_ img: C149.Image, ignoring colours: [Color], plates: [Color] = [], plateStrength: Double = 0.35,
                      edges: [(from: Color, to: Color)] = []) -> [C149.Band] {
        func rgb8(_ c: Color) -> (Int, Int, Int)? {
            guard let s = NSColor(c).usingColorSpace(.sRGB) else { return nil }
            return (Int((s.redComponent * 255).rounded()), Int((s.greenComponent * 255).rounded()), Int((s.blueComponent * 255).rounded()))
        }
        let skip: [(c: (Int, Int, Int), maxT: Double)] = colours.compactMap { rgb8($0).map { (c: $0, maxT: 1) } }
            + plates.compactMap { rgb8($0).map { (c: $0, maxT: plateStrength) } }
        // A seam drawn on a plate (a button's outline inside a card) anti-aliases between the plate and the seam, not between
        // the ground and the seam: those blends are not ink either.
        let segs: [(a: (Int, Int, Int), b: (Int, Int, Int))] = edges.compactMap { e in rgb8(e.from).flatMap { a in rgb8(e.to).map { (a: a, b: $0) } } }
        let xs = 40..<(img.w - 40), gx = img.w - 2
        var out: [C149.Band] = []
        var start: Int?
        var ink: [(delta: Int, at: Int, ground: Int)] = []
        func rgb(_ i: Int) -> (Double, Double, Double) { (Double(img.px[i]), Double(img.px[i + 1]), Double(img.px[i + 2])) }
        func flush(_ end: Int) {
            guard let s = start else { return }
            defer { start = nil; ink = [] }
            guard !ink.isEmpty else { return }
            let sorted = ink.sorted { $0.delta > $1.delta }
            let strongest = sorted.prefix(max(1, ink.count / 10)).map { C149.contrast(rgb($0.at), rgb($0.ground)) }.sorted()
            out.append(C149.Band(top: s, bottom: end, contrast: strongest[strongest.count / 2], ink: ink.count))
        }
        for y in 0..<img.h {
            let g = (y * img.w + gx) * 4
            let g0 = Int(img.px[g]), g1 = Int(img.px[g + 1]), g2 = Int(img.px[g + 2])
            var rowHasInk = false
            for x in xs {
                let i = (y * img.w + x) * 4
                let r = Int(img.px[i]), gg = Int(img.px[i + 1]), b = Int(img.px[i + 2])
                let delta = abs(r - g0) + abs(gg - g1) + abs(b - g2)
                guard delta > 24 else { continue }
                // On the ground-to-plate line (a plate, a seam, and the anti-aliased pixels between them and the ground).
                let onBlend = skip.contains { s in
                    let d = (Double(s.c.0 - g0), Double(s.c.1 - g1), Double(s.c.2 - g2))
                    let len2 = d.0 * d.0 + d.1 * d.1 + d.2 * d.2
                    guard len2 > 0 else { return false }
                    let p = (Double(r - g0), Double(gg - g1), Double(b - g2))
                    let raw = (p.0 * d.0 + p.1 * d.1 + p.2 * d.2) / len2
                    if s.maxT < 1, raw > s.maxT + 0.05 { return false }
                    let t = min(1, max(0, raw))
                    return abs(p.0 - t * d.0) + abs(p.1 - t * d.1) + abs(p.2 - t * d.2) <= 10
                }
                let onEdge = segs.contains { s in
                    let d = (Double(s.b.0 - s.a.0), Double(s.b.1 - s.a.1), Double(s.b.2 - s.a.2))
                    let len2 = d.0 * d.0 + d.1 * d.1 + d.2 * d.2
                    guard len2 > 0 else { return false }
                    let p = (Double(r - s.a.0), Double(gg - s.a.1), Double(b - s.a.2))
                    let t = min(1, max(0, (p.0 * d.0 + p.1 * d.1 + p.2 * d.2) / len2))
                    return abs(p.0 - t * d.0) + abs(p.1 - t * d.1) + abs(p.2 - t * d.2) <= 10
                }
                if onBlend || onEdge { continue }
                rowHasInk = true
                ink.append((delta, i, g))
            }
            if rowHasInk { if start == nil { start = y } } else { flush(y - 1) }
        }
        flush(img.h - 1)
        return out
    }
}

// MARK: renders for review

@Suite("Grid: renders for review")
@MainActor
struct GridRenderExportTests {
    static let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["GRID_RENDER_DIR"] ?? "/tmp/claude-503/p3-renders")

    /// `view` in Line x Grid at `size`. The Mac does not scale text, so a larger size is drawn by a narrower screen
    /// (390 / scale pt wide) scaled up: the same wrapping a phone at that size would give (the layout decisions follow the
    /// Dynamic Type environment as on the phone). Written to `name.png`.
    static func render(_ view: AnyView, scale: CGFloat, size: DynamicTypeSize, name: String) throws {
        let look = Look(theme: ThemeGrid.theme, template: TemplateLine.template)
        let width = (390 / scale).rounded()
        let root = view.look(look)
            .environment(\.dynamicTypeSize, size)
            .frame(width: width)
            .environment(\.chassisClock, .fixed(GoldenRender.now))
            .environment(\.chassisStaticLayout, true)
            .environment(\.locale, Locale(identifier: "en_GB"))
            .environment(\.timeZone, Clock.london)
        let renderer = ImageRenderer(content: root)
        renderer.proposedSize = ProposedViewSize(width: width, height: nil)
        var image: CGImage?
        renderer.render { s, draw in
            let k = 2 * scale
            let w = Int((s.width * k).rounded(.up)), h = Int((s.height * k).rounded(.up))
            guard w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                                     space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            ctx.scaleBy(x: k, y: k)
            draw(ctx)
            image = ctx.makeImage()
        }
        let cg = try #require(image, "\(name) rendered nothing")
        let data = NSMutableData()
        let dest = try #require(CGImageDestinationCreateWithData(data as CFMutableData, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, cg, nil)
        #expect(CGImageDestinationFinalize(dest))
        try (data as Data).write(to: folder.appendingPathComponent("\(name).png"))
    }

    @Test func writeRenders() throws {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: Self.folder.path, isDirectory: &isDir), isDir.boolValue else { return }
        let now = LineProbe.now
        let f05 = LabData.model(.f05, now: now), platforms = LabData.model(.f05, now: now, tab: .platforms)
        let shots: [(String, AnyView?)] = [
            ("trip-onboard", LineProbe.tripScreen(LineProbe.trip(.onBoard))), ("board-f05", LineProbe.boardScreen(f05)),
            ("board-busstop-M", LineProbe.boardScreen(LineProbe.busStop(now: now))), ("platform-f05", LineProbe.platformScreen(platforms)),
            ("find-results", LineProbe.findScreen(LabData.find(now: now, .results))),
        ]
        let cap = try #require(ThemeGrid.theme.maxDynamicTypeInTemplates)
        for (suffix, size) in [("normal", DynamicTypeSize.large), ("cap", cap)] {
            let scale = GridType.points(.body, size) / 17
            for (name, view) in shots {
                try Self.render(try #require(view, "\(name) has no screen"), scale: scale, size: size, name: "\(name)-\(suffix)")
            }
        }
    }
}
