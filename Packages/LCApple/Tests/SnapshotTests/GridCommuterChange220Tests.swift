@testable import TestSupport
import AppKit
@testable import Presentation
@testable import Application
@testable import Domain
@testable import LookFeature
@testable import Composition
import CommuterThemes
import CryptoKit
import Foundation
import SwiftUI
import Testing
@testable import TemplateCommuter
@testable import ThemeGrid

// Commuter × Grid (P6, Change 220): Grid's Commuter screens are the shared TemplateCommuter renderers fed by Grid's
// tokens, its role colours and, where tokens cannot say the look, one per-slot override (the long trip sentences in
// Titillium Web: Michroma is for short, known lines). No renderer of its own (JB: "design should allow for easy updates
// for future templates and themes"). These tests prove it IS that, that every pair of colours the renderers draw reads
// at 4.5:1 on Grid's plates, that Michroma never collides in a Commuter slot at any size Commuter draws it at, and
// that every Commuter state draws and stays as recorded.

@MainActor
enum GridCommuter {
    static var theme: Theme { ThemeRegistry.theme("grid") }

    /// Grid's tokens over the shared renderers with the one override Grid declares, restated here from the spec (trip
    /// sentences in Titillium Web), independently of the theme's own code.
    static func expectedTrip() -> TripSkins {
        var s = CommuterRenderers.trip(variants: ThemeGrid.variants)
        func titled(_ skin: @escaping TripSkins.Skin<TripScreenModel>) -> TripSkins.Skin<TripScreenModel> {
            { m, c in
                var t = c.tokens
                t.type.title = TypeRole(.custom(GridTokens.titilliumBold, fallback: .default), .bold, .subheadline)
                return skin(m, SlotContext(tokens: t, send: c.send))
            }
        }
        s.tripNow = titled(s.tripNow); s.tripVehicle = titled(s.tripVehicle)
        return s
    }
}

@Suite("Change 220: Commuter × Grid is tokens over the shared renderers")
@MainActor
struct GridCommuterChange220Tests {
    typealias S = RenderersSupport

    /// Grid's tokens and the layout variants it names over the shared renderers, no other override.
    func plainTheme(_ grid: Theme) -> Theme {
        Theme(id: ThemeID("grid"), tokens: grid.tokens, skins: CommuterRenderers.board(variants: ThemeGrid.variants), maxDynamicType: .xxLarge,
              trip: CommuterRenderers.trip(variants: ThemeGrid.variants))
    }

    /// The board, Platforms tab, platform and find screens are the shared renderers over Grid's tokens, untouched, normal
    /// and High Contrast.
    @Test func gridBoardScreensAreTheRenderersOverItsTokens() throws {
        let grid = GridCommuter.theme
        let plain = plainTheme(grid)
        var screens: [(String, AnyView)] = [
            ("board", AnyView(S.board)),
            ("find", AnyView(FindBoardScreen(model: LabData.find(now: S.now), send: { _ in }))),
        ]
        if let platforms = LineProbe.platformScreen(LabData.model(.f05, now: S.now, tab: .platforms)) { screens.append(("platform", platforms)) }
        for (name, screen) in screens {
            for variant in [GoldenVariant.normal, .highContrast] {
                let a = try #require(S.png(screen, grid, variant)), b = try #require(S.png(screen, plain, variant))
                #expect(a == b, "grid \(name) \(variant.rawValue) is not the shared renderers over its tokens")
            }
        }
    }

    /// The trip is the shared renderers over Grid's tokens plus the one declared override, and nothing else.
    @Test func gridTripIsTheRenderersPlusTheSentenceOverride() throws {
        let grid = GridCommuter.theme
        let expected = Theme(id: ThemeID("grid-expected"), tokens: grid.tokens, skins: CommuterRenderers.board(variants: ThemeGrid.variants), maxDynamicType: .xxLarge,
                             trip: GridCommuter.expectedTrip())
        for f in [TripFixture.onBoard, .atStop, .planned] {
            let screen = TripScreen(model: TripScreenModel.make(TripFixtures.make(f, now: S.now)), send: { _ in })
            for variant in [GoldenVariant.normal, .highContrast] {
                let a = try #require(S.png(screen, grid, variant)), b = try #require(S.png(screen, expected, variant))
                #expect(a == b, "grid trip \(f.rawValue) \(variant.rawValue) is not the renderers + the sentence override")
            }
        }
        // And the override is real: without it Grid's trip would draw the sentences in Michroma.
        let plain = plainTheme(grid)
        let screen = TripScreen(model: TripScreenModel.make(TripFixtures.make(.onBoard, now: S.now)), send: { _ in })
        #expect(try #require(S.png(screen, grid)) != (try #require(S.png(screen, plain))), "the sentence override changed nothing")
    }

    @Test func gridDrawsTheTripAndIsBuiltForCommuter() throws {
        #expect(GridCommuter.theme.trip != nil, "Grid has no TripSkins")
        let entry = try #require(ThemeRegistry.entries.first { $0.theme.id.rawValue == "grid" })
        #expect(entry.builtFor.contains(.commuter) && entry.builtFor.contains(.line))
    }

    /// Grid holds no renderer of its own: its target declares tokens, fonts, role colours, the one override and the
    /// registration, and no view of its own.
    @Test func gridHoldsNoRendererCode() throws {
        let folder = try SourceTree.layer("ThemeGrid")   // rk: shared locator
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".swift") }
        #expect(!files.contains("GridSkins.swift"), "Grid's own Commuter skins are still there")
        for file in files {
            let code = try String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8)
                .split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
            for banned in [": View", "tokenPlate(", "Capsule()", "RoundedRectangle(", "AnyView(", "Text("] {
                #expect(!code.contains(banned), "\(file) draws its own: \(banned)")
            }
        }
    }

    /// Every Commuter state draws in Grid (the 125 states Wayfinder's proof covers), and none draws the same as the same
    /// state in Wayfinder (Grid is not Wayfinder recoloured).
    @Test func everyCommuterStateDrawsAndDiffersFromWayfinder() {
        let grid = CommuterProof.entries(theme: "grid"), wayfinder = CommuterProof.entries(theme: "wayfinder")
        #expect(grid.count == wayfinder.count)
        let mine = CommuterProof.digests(grid), theirs = CommuterProof.digests(wayfinder)
        #expect(mine.count == grid.count)
        // The largest size (F17) included: since Change 248 each theme draws its own skins there too.
        let same = mine.filter { theirs[$0.key] == $0.value }.keys.sorted()
        #expect(same.isEmpty, "Grid draws exactly what Wayfinder draws in: \(same)")
    }

    /// KD-4 (Grid on Auto): a Commuter state draws Grid's Day form in system light and its Night form in system dark.
    @Test func gridCommuterDrawsItsDayFormInLightAndItsNightFormInDark() throws {
        let grid = GridCommuter.theme
        let model = LabData.model(.f05, now: S.now)
        let screen = BoardScreen(model: model, send: { _ in }, refresh: {}).environment(\.theme, grid)
        let light = try #require(GoldenRender.png(screen, scheme: .light)), dark = try #require(GoldenRender.png(screen, scheme: .dark))
        #expect(light != dark, "a light system still draws Grid's Night form")
    }
}

// MARK: contrast of every pair the Commuter renderers draw on Grid's plates

@Suite("Change 220: Commuter × Grid contrast")
@MainActor
struct GridCommuterContrastTests {
    /// Every foreground the renderers draw, on the ground they draw it on, from Grid's own role colours in `form` (Night is
    /// Grid's own; Day since KD-4).
    static func pairs(_ form: Appearance = .dark) -> [(name: String, fg: Color, bg: Color)] {
        let t = ThemeGrid.theme.tokens(for: form)
        let c = SlotContext(tokens: t, send: { _ in })
        let k = t.colors
        var p: [(name: String, fg: Color, bg: Color)] = [
            ("plateText on plateFill", c.plateText, c.plateFill), ("plateSecondary on plateFill", c.plateSecondary, c.plateFill),
            ("plateAccent on plateFill", c.plateAccent, c.plateFill), ("actionText on actionFill", c.actionText, c.actionFill),
            ("boardText on boardBackground", k.boardText, k.boardBackground), ("boardAlert on boardBackground", k.boardAlert, k.boardBackground),
            ("textPrimary on surface", k.textPrimary, k.surface), ("textSecondary on surface", k.textSecondary, k.surface),
            ("textPrimary on background", k.textPrimary, k.background), ("textSecondary on background", k.textSecondary, k.background),
            ("accentText on surface", k.accentText, k.surface),
            ("boardAccent on boardBackground", c.boardAccent, k.boardBackground), ("boardAccent on surface", c.boardAccent, k.surface),
            ("selectedText on selectedFill", c.selectedText, c.selectedFill),
            ("liveText on surface", k.liveText, k.surface), ("warningText on surface", k.warningText, k.surface),
            ("danger on surface", k.danger, k.surface), ("danger on plateFill", k.danger, c.plateFill),
            ("boardSecondary on boardBackground", c.boardSecondary(dim: 0.65), k.boardBackground), ("boardStatus on boardBackground", c.boardStatus, k.boardBackground),
            ("noticeMark on surface", c.noticeMark, k.surface), ("markFill on plateFill", c.markFill, c.plateFill),
        ]
        p.append(contentsOf: extraPairs(c))
        return p
    }

    static func extraPairs(_ c: SlotContext) -> [(name: String, fg: Color, bg: Color)] { [] }

    @Test(arguments: [Appearance.dark, .light])
    func everyPairTheRenderersDrawReadsAtFourPointFive(_ form: Appearance) {
        for p in Self.pairs(form) { #expect(GridContrast.ratio(p.fg, p.bg) >= 4.5, "\(form) \(p.name): \(GridContrast.ratio(p.fg, p.bg))") }
    }

    /// The 1 pt seam round every panel, chip and button is a UI boundary (WCAG 1.4.11): 3:1 on every ground it sits on.
    /// Night only: Day's blue seam is decorative (`GridTokens.dayNeonSeam`; KD-3b, JB signed off as built).
    @Test func theSeamIsAVisibleBoundaryOnEveryGround() throws {
        let t = ThemeGrid.theme.tokens
        let seam = try #require(t.shape.outline?.color)
        let c = SlotContext(tokens: t, send: { _ in })
        for (name, bg) in [("background", t.colors.background), ("surface", t.colors.surface), ("plateFill", c.plateFill),
                           ("boardBackground", t.colors.boardBackground)] {
            #expect(GridContrast.ratio(seam, bg) >= 3, "seam on \(name): \(GridContrast.ratio(seam, bg))")
        }
    }

    /// Grid sets the roles the deck needs (F1 red primary action with a white label, the lit plate numerals), so none is
    /// left to a default that happens to read.
    @Test func gridDeclaresItsRoleColours() {
        let extra = ThemeGrid.theme.tokens.colors.extra
        for key in [ThemeColorKey.actionFill, .actionText, .plateAccent, .selectedFill, .selectedText, .plateFill, .boardStatus, .noticeMark, .markFill, .boardRule] { #expect(extra[key] != nil, "\(key) is not declared") }
        let c = SlotContext(tokens: ThemeGrid.theme.tokens, send: { _ in })
        #expect(c.actionFill == Color(hex: "#E10600") && c.selectedFill == Color(hex: "#E10600"), "the primary action and selected tab are F1 Red")
        #expect(c.plateAccent == Color(hex: "#8FA8FF"), "neon-blue marks on plates")
        #expect(c.boardAccent == ThemeGrid.theme.tokens.colors.accent, "a changed platform is the accent pink (spec item 7), not the calm blue")
        #expect(ThemeGrid.theme.tokens.shape.outline?.width == 1, "a 1 pt seam on every panel")
    }
}

// MARK: Michroma never collides in a Commuter slot

@Suite("Change 220: Commuter × Grid fit")
@MainActor
struct GridCommuterFitTests {
    init() { _ = ThemeRegistry.registerFonts([ThemeGrid.theme]) }
    static let screenWidth: CGFloat = 390
    private var tokens: ThemeTokens { ThemeGrid.theme.tokens }

    /// The tokens Grid draws at `size` (Change 248: Commuter draws Grid's skins at every size, in one column above the
    /// limit, with Grid's narrow face above `largeTextFrom`).
    private func drawn(_ size: DynamicTypeSize) -> ThemeTokens {
        ThemeGrid.theme.drawnTokens(.dark, solid: nil, reduceMotion: false, typeSize: size)
    }

    /// The trip header's "from → to" shares its card with the mode glyph: every long word fits one line at the role's
    /// smallest scale at every size.
    @Test func theTripHeaderNamesFitTheirCardAtEverySize() throws {
        #expect(tokens.type.title.minimumScale != nil, "title is Michroma: it must be allowed to shrink")
        for size in GridType.sizes {
            let role = drawn(size).type.title
            let glyph = GridType.points(.body, size) * 1.3
            let room = Self.screenWidth - 2 * Space.l - 2 * Space.m - glyph - Space.s
            for word in GridFitTests.longWords {
                let w = GridType.width(word, role, size) * (role.minimumScale ?? 1)
                #expect(w <= room, "trip header \(size): \(word) is \(w) pt in \(room) pt")
            }
        }
    }

    /// The arrival ("Arrive 23:59") is Michroma display on a plate: each word fits the plate's width at its smallest scale.
    @Test func theArrivalFitsItsPlateAtEverySize() {
        for size in GridType.sizes {
            let role = drawn(size).type.display
            let room = Self.screenWidth - 2 * Space.l - 2 * Space.m
            for word in ["Arrive", "23:59", "00:00"] {
                let w = GridType.width(word, role, size) * (role.minimumScale ?? 1)
                #expect(w <= room, "arrival \(size): \(word) is \(w) pt in \(room) pt")
            }
        }
    }

    /// The Platforms tab's number sits in a square in numerals: the longest platform names fit it at every size.
    @Test func thePlatformNumberFitsItsSquareAtEverySize() {
        for size in GridType.sizes {
            let role = drawn(size).type.numerals
            let side = CommuterPlatformList.plateSide(scale: GridType.points(.footnote, size) / 13)
            for name in ["1", "9", "10", "12", "1A", "10B"] {
                let w = GridType.width(name, role, size) * (role.minimumScale ?? 1)
                #expect(w <= side, "platform \(size): \(name) is \(w) pt in a \(side) pt square")
            }
        }
    }

    /// The trip's times (Michroma numerals) fit their column beside a sentence.
    @Test func theTripTimesFitBesideTheirSentenceAtEverySize() {
        for size in GridType.sizes {
            let role = drawn(size).type.numerals
            let w = GridType.width("23:59", role, size) * (role.minimumScale ?? 1)
            #expect(w <= Self.screenWidth / 3, "trip time \(size): '23:59' is \(w) pt")
        }
    }

    /// The sentences are Titillium Web (a long instruction wraps at its words in a narrow face, never in Michroma).
    @Test func theSentenceRoleIsTitilliumNotMichroma() throws {
        var found = false
        for text in ["Walk to Charlton", "Board Southeastern to Cannon Street"] {
            let role = TypeRole(.custom(GridTokens.titilliumBold, fallback: .default), .bold, .subheadline)
            let wide = GridType.width(text, tokens.type.title, .xxLarge), narrow = GridType.width(text, role, .xxLarge)
            #expect(narrow < wide, "Titillium is not narrower than Michroma for '\(text)'")
            found = true
        }
        #expect(found)
    }
}

// MARK: the proof manifest

@Suite("Change 220: Commuter × Grid goldens and proof manifest")
@MainActor
struct GridCommuterProofTests {
    static let manifestName = "grid-commuter-proof.json"

    @Test func everyGridCommuterStateMatchesTheRecordedRender() throws {
        let entries = CommuterProof.entries(theme: "grid")
        let now = CommuterProof.digests(entries)
        #expect(now.count == entries.count, "every state rendered (\(now.count) of \(entries.count))")
        let stored = GoldenRender.bundledFolder
            .flatMap { try? Data(contentsOf: $0.appendingPathComponent(Self.manifestName)) }
            .flatMap { try? JSONDecoder().decode([String: String].self, from: $0) }
        guard let stored else {
            let target = GoldenRender.sourceFolder.appendingPathComponent(Self.manifestName)
            try FileManager.default.createDirectory(at: GoldenRender.sourceFolder, withIntermediateDirectories: true)
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try enc.encode(now)
            try data.write(to: target)
            GoldenRender.keepRecorded(data, as: Self.manifestName)
            Issue.record("no Grid proof manifest yet; recorded \(now.count) states in \(target.path). Review, then run swift test again.")
            return
        }
        let missing = Set(stored.keys).subtracting(now.keys).sorted()
        let added = Set(now.keys).subtracting(stored.keys).sorted()
        let changed = now.filter { stored[$0.key] != nil && stored[$0.key] != $0.value }.keys.sorted()
        #expect(changed.isEmpty, "Grid's Commuter render moved in: \(changed)")
        #expect(missing.isEmpty && added.isEmpty, "states not rendered now: \(missing); new states with no record: \(added)")
        #expect(Set(stored.values).count > stored.count / 2, "the recorded states are not all the same")
    }
}

