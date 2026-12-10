@testable import Presentation
@testable import Application
@testable import Domain
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import CommuterThemes
import CoreText
import Foundation
import SwiftUI
import Testing
import Device
import ThemeWayfinder
import ThemeWireframe

// P0b independent review (Change 144, "approve with changes"): each MUST/SHOULD has a test that failed first.

/// A value a probe view writes while it is drawn.
final class P0bBox<T>: @unchecked Sendable {
    var value: T
    init(_ value: T) { self.value = value }
}

/// Records the smallest scale its text gets.
struct ScaleProbe: View {
    let box: P0bBox<CGFloat>
    @Environment(\.minimumScaleFactor) private var scale
    var body: some View {
        box.value = scale
        return Text(verbatim: "Platform 12")
    }
}

/// Records the colour scheme it is drawn in.
struct SchemeProbe: View {
    let box: P0bBox<ColorScheme?>
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        box.value = scheme
        return Text(verbatim: "08:47 Charlton").font(.largeTitle.bold())
    }
}

@MainActor
enum P0bReview {
    static func scale(_ role: TypeRole, outer: CGFloat?) -> CGFloat {
        let box = P0bBox<CGFloat>(-1)
        let probe = ScaleProbe(box: box).role(role)
        _ = outer.map { GoldenRender.png(probe.minimumScaleFactor($0)) } ?? GoldenRender.png(probe)
        return box.value
    }

    /// WCAG relative luminance of an sRGB pixel.
    static func luminance(_ r: UInt8, _ g: UInt8, _ b: UInt8) -> Double {
        func lin(_ c: UInt8) -> Double {
            let v = Double(c) / 255
            return v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
    }

    /// The contrast between the background (top-left pixel) and the pixel that differs from it most.
    static func strongestContrast(_ png: Data?) -> Double {
        guard let png, let p = GoldenRender.pixels(png), p.rgba.count >= 4 else { return 0 }
        let bg = luminance(p.rgba[0], p.rgba[1], p.rgba[2])
        var best = 1.0
        for i in stride(from: 0, to: p.rgba.count, by: 4) {
            let l = luminance(p.rgba[i], p.rgba[i + 1], p.rgba[i + 2])
            best = max(best, (max(l, bg) + 0.05) / (min(l, bg) + 0.05))
        }
        return best
    }

    /// A probe text on the theme's ground, through the one injection point, in `scheme`.
    static func drawn(_ theme: Theme, in scheme: ColorScheme) -> (png: Data?, scheme: ColorScheme?) {
        let box = P0bBox<ColorScheme?>(nil)
        let ground = theme.tokens(for: Appearance(scheme)).colors.background
        let png = GoldenRender.png(SchemeProbe(box: box).padding(24).background(ground).look(Look(theme: theme))
            .environment(\.colorScheme, scheme))
        return (png, box.value)
    }
}

@Suite("P0b review MUST 1: a role's smallest scale never overrides the caller's")
@MainActor
struct RoleScaleTests {
    @Test func aRoleWithAnEffectStillShrinksInsideAnOuterScale() {
        let effect = TypeRole(.system, .heavy, .title3, effect: TextEffect(outline: TextOutline(width: 1, color: .white)))
        #expect(P0bReview.scale(effect, outer: 0.6) == 0.6, "Line's outer .minimumScaleFactor(0.6) still applies")
        #expect(P0bReview.scale(TypeRole(.system, .heavy, .title3), outer: 0.6) == 0.6)
    }

    @Test func aRoleScaleIsTheSmallerOfTheTwo() {
        #expect(P0bReview.scale(TypeRole(.system, .bold, .body, minimumScale: 0.8), outer: 0.6) == 0.6)
        #expect(P0bReview.scale(TypeRole(.system, .bold, .body, minimumScale: 0.5), outer: 0.6) == 0.5)
        #expect(P0bReview.scale(TypeRole(.system, .bold, .body, minimumScale: 0.7), outer: nil) == 0.7)
        #expect(P0bReview.scale(TypeRole(.system, .bold, .body), outer: nil) == 1)
    }
}

/// The font contract every registered theme must meet (review MUST 2): each declared file is in the theme's bundle and
/// registers, and every custom face a role names is one of the theme's files.
@MainActor
enum P0bFontContract {
    static func problems(_ theme: Theme, registry: FontRegistry = FontRegistry()) -> [String] {
        var out: [String] = []
        let declared = Set(theme.fonts.map(\.postScriptName))
        for appearance in Appearance.allCases {
            let t = theme.tokens(for: appearance).type
            for role in [t.display, t.title, t.body, t.caption, t.numerals, t.board] {
                if case let .custom(name, _) = role.family, !declared.contains(name) {
                    out.append("\(theme.id): role font \(name) is not in theme.fonts")
                }
            }
        }
        for font in theme.fonts {
            if font.url == nil { out.append("\(theme.id): \(font.postScriptName) has no file in the bundle") }
        }
        for (name, outcome) in registry.register(theme.fonts) where outcome != .registered && outcome != .alreadyAvailable {
            out.append("\(theme.id): \(name) \(outcome)")
        }
        return Array(Set(out)).sorted()
    }
}

@Suite("P0b review MUST 2: theme fonts are found in the target's Fonts folder and meet the contract")
@MainActor
struct ThemeFontContractTests {
    /// `.copy("Fonts")` puts the files in a Fonts subfolder of the bundle: the default subdirectory looks there.
    @Test func aFileIsLookedUpInItsSubdirectory() {
        #expect(ThemeFont("P0bGolden", file: "wayfinder-board", extension: "png", subdirectory: "Goldens", in: .module).url != nil)
        #expect(ThemeFont("P0bGolden", file: "wayfinder-board", extension: "png", in: .module).url == nil,
                "the default subdirectory is Fonts, which this bundle has no such file in")
    }

    @Test func everyRegisteredThemeMeetsTheFontContract() {
        for theme in ThemeRegistry.all {
            #expect(P0bFontContract.problems(theme).isEmpty, "\(P0bFontContract.problems(theme))")
        }
    }

    @Test func theContractCatchesWhatItClaims() {
        var tokens = ThemeWireframe.theme.tokens
        tokens.type.display = TypeRole(.custom("P0bUndeclared-Bold"), .bold, .title)
        let undeclared = P0bProbe.theme(light: tokens)
        #expect(P0bFontContract.problems(undeclared).contains { $0.contains("not in theme.fonts") })
        let missing = P0bProbe.theme(light: tokens, fonts: [ThemeFont("P0bUndeclared-Bold", url: nil)])
        let found = P0bFontContract.problems(missing)
        #expect(found.contains { $0.contains("no file") } && found.contains { $0.contains("missingFile") })
        #expect(!found.contains { $0.contains("not in theme.fonts") })
    }
}

@Suite("P0b review MUST 3: a one-appearance theme pins the colour scheme")
@MainActor
struct AppearancePinTests {
    /// A light-only theme (Wayfinder's day form alone; Wayfinder itself has a Night form since KD): in system dark mode its
    /// default text is still dark on its cream ground (R74 class).
    @Test func wayfinderInSystemDarkDrawsDarkDefaultTextOnItsGround() {
        let dayOnly = Theme(id: .p0bProbe, tokens: ThemeWayfinder.theme.tokens, skins: ThemeWayfinder.theme.skins,
                            maxDynamicType: .xxxLarge, appearance: .light)
        let d = P0bReview.drawn(dayOnly, in: .dark)
        #expect(d.scheme == .light, "below the look the scheme is the theme's own")
        #expect(P0bReview.strongestContrast(d.png) >= 4.5, "default text on the cream ground: \(P0bReview.strongestContrast(d.png))")
    }

    @Test func aDarkOnlyThemeInSystemLightIsDark() {
        let night = Theme(id: .p0bProbe, tokens: P0bProbe.darkTokens, skins: ThemeWireframe.theme.skins, maxDynamicType: .xxLarge,
                          appearance: .dark)
        #expect(P0bReview.drawn(night, in: .light).scheme == .dark)
    }

    @Test func aTwoAppearanceThemeFollowsTheSystem() {
        let both = P0bProbe.theme(dark: P0bProbe.darkTokens)
        #expect(P0bReview.drawn(both, in: .dark).scheme == .dark && P0bReview.drawn(both, in: .light).scheme == .light)
        #expect(P0bReview.drawn(ThemeWayfinder.theme, in: .light).scheme == .light)
        #expect(P0bReview.drawn(ThemeWayfinder.theme, in: .dark).scheme == .dark, "KD: Wayfinder's Night form")
    }
}

@Suite("P0b review SHOULD 6, nit: fonts registered up front; CoreText's duplicate is not a failure")
struct FontRegistrationReviewTests {
    @MainActor @Test func theRegistryRegistersEveryThemesFonts() throws {
        let url = FontFallbackTests.file("reg.ttf")
        try Data("x".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let calls = CallCounter()
        let r = FontRegistry(register: { _ in calls.hit(); return .init(ok: true, alreadyRegistered: false) }, lookup: { _ in true })
        let a = P0bProbe.theme(fonts: [ThemeFont("P0bRegA", url: url)])
        let b = P0bProbe.theme(fonts: [ThemeFont("P0bRegB", url: nil)])
        let out = ThemeRegistry.registerFonts([a, b], registry: r)
        #expect(out == ["P0bRegA": .registered, "P0bRegB": .missingFile])
        #expect(calls.count == 1)
    }

    /// A lookup before registration (an early body) must not spend the one log line a real miss needs.
    @Test func anEarlyMissDoesNotSpendTheLogLine() throws {
        let url = FontFallbackTests.file("early.ttf")
        try Data("x".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let names = NameBox()
        let r = FontRegistry(register: { _ in names.add("P0bEarly"); return .init(ok: true, alreadyRegistered: false) },
                             lookup: { names.has($0) })
        #expect(!r.isAvailable("P0bEarly"))
        r.register([ThemeFont("P0bEarly", url: url)])
        #expect(r.isAvailable("P0bEarly"))
        #expect(r.loggedFallbacks["P0bEarly"] == nil, "the early miss was forgiven once the face registered")
    }

    @Test func coreTextsAlreadyRegisteredAndDuplicateNameAreAlreadyThere() {
        #expect(FontRegistry.alreadyThere(errorCode: CTFontManagerError.alreadyRegistered.rawValue))
        #expect(FontRegistry.alreadyThere(errorCode: CTFontManagerError.duplicatedName.rawValue))
        #expect(!FontRegistry.alreadyThere(errorCode: CTFontManagerError.invalidFontData.rawValue))
    }
}

@Suite("P0b review SHOULD 7: Theme Lab exports a dark variant")
@MainActor
struct ThemeLabDarkVariantTests {
    @Test func theDarkVariantDrawsATwoAppearanceThemeInItsDarkTokens() throws {
        let dark = try #require(LabVariant(rawValue: "dark"))
        let theme = P0bProbe.theme(dark: P0bProbe.darkTokens)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("p0b-lab-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func green(_ v: LabVariant) throws -> Int {
            let url = folder.appendingPathComponent("\(v.rawValue).png")
            let view = AnyView(BoardScreen(model: LabData.model(.f05, now: GoldenRender.now), send: { _ in }, refresh: {}))
            #expect(try ThemeLabExport.write(view, theme: theme, variant: v, typeSize: .large, now: GoldenRender.now, to: url))
            return P0bProbe.count((0, 255, 0), in: try Data(contentsOf: url))
        }
        #expect(try green(dark) > 10_000 && green(.normal) == 0)
    }
}
