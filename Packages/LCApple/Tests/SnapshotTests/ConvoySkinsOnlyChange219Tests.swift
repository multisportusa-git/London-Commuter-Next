@testable import Presentation
@testable import Application
@testable import Domain
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import CommuterThemes
import CryptoKit
import Foundation
import SwiftUI
import Testing
@testable import TokenSkins
@testable import ThemeConvoy

// skins-only × Convoy (P5, Change 219): Convoy's skins-only screens are the shared TokenSkins renderers fed by Convoy's
// tokens, its role colours and nothing else (JB: "design should allow for easy updates for future templates and
// themes"). These tests are the proof that it IS that (no renderer or skin code of its own), that every pair of colours
// the renderers draw on its navy plates reads at 4.5:1, and that every skins-only state draws (the manifest guards the
// shared renderers against a later theme moving Convoy by one pixel, as Wayfinder's does).

@MainActor
enum ConvoySkinsOnly {
    static var theme: Theme { ThemeRegistry.theme("convoy") }
}

@Suite("Change 219: skins-only × Convoy is tokens over the shared renderers")
@MainActor
struct ConvoySkinsOnlyChange219Tests {
    typealias S = RenderersSupport

    /// Convoy IS the renderers over its tokens: its skins draw what a tokens-only theme with Convoy's tokens draws, on
    /// every skins-only screen (board, Platforms tab, platform, find, three trip states), normal and High Contrast.
    @Test func convoyIsTheRenderersOverItsTokens() throws {
        let convoy = ConvoySkinsOnly.theme
        // Tokens, role colours and the layout variants Convoy names (Change 219b): nothing else.
        let plain = Theme(id: ThemeID("convoy"), tokens: convoy.tokens, skins: TokenSkins.board(variants: ThemeConvoy.variants),
                          maxDynamicType: .xxLarge, trip: TokenSkins.trip(variants: ThemeConvoy.variants))
        let board = S.board
        let platforms = try #require(LineProbe.platformScreen(LabData.model(.f05, now: S.now, tab: .platforms)), "no platform screen")
        let screens: [(String, AnyView)] = [
            ("board", AnyView(board)),
            ("find", AnyView(FindBoardScreen(model: LabData.find(now: S.now), send: { _ in }))),
            ("trip-onBoard", AnyView(S.trip)),
            ("trip-atStop", AnyView(TripScreen(model: TripScreenModel.make(TripFixtures.make(.atStop, now: S.now)), send: { _ in }))),
            ("trip-planned", AnyView(TripScreen(model: TripScreenModel.make(TripFixtures.make(.planned, now: S.now)), send: { _ in }))),
            ("platform", platforms),
        ]
        for (name, screen) in screens {
            for variant in [GoldenVariant.normal, .highContrast] {
                let a = try #require(S.png(screen, convoy, variant)), b = try #require(S.png(screen, plain, variant))
                #expect(a == b, "convoy \(name) \(variant.rawValue) is not the shared renderers over its tokens")
            }
        }
    }

    /// Convoy draws the trip itself now (the Chassis default trip layout is gone from it), and is built for skins-only.
    @Test func convoyHasTripSkinsAndIsBuiltForSkinsOnly() throws {
        #expect(ConvoySkinsOnly.theme.trip != nil, "Convoy has no TripSkins")
        let entry = try #require(ThemeRegistry.entries.first { $0.theme.id.rawValue == "convoy" })
        #expect(entry.builtFor.contains(.line) && entry.builtFor.contains(.traveler))
    }

    /// Convoy holds no renderer of its own: its target declares tokens, fonts and the registration, and no view.
    @Test func convoyHoldsNoRendererCode() throws {
        let folder = try SourceTree.layer("ThemeConvoy")   // rk: shared locator
        for file in try FileManager.default.contentsOfDirectory(atPath: folder.path) where file.hasSuffix(".swift") {
            let code = try String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8)
                .split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
            for banned in [": View", "tokenPlate(", "Capsule()", "RoundedRectangle(", "AnyView("] {
                #expect(!code.contains(banned), "\(file) draws its own: \(banned)")
            }
        }
    }

    /// Every skins-only state draws in Convoy (the 125 states Wayfinder's proof covers), and none draws the same as the
    /// same state in Wayfinder (Convoy is not Wayfinder recoloured).
    @Test func everySkinsOnlyStateDrawsAndDiffersFromWayfinder() {
        let convoy = SkinProof.entries(theme: "convoy"), wayfinder = SkinProof.entries(theme: "wayfinder")
        #expect(convoy.count == wayfinder.count)
        let mine = SkinProof.digests(convoy), theirs = SkinProof.digests(wayfinder)
        #expect(mine.count == convoy.count)
        // At the largest text size the Chassis accessible layout draws a board whatever the theme (AR3), so those match.
        let same = mine.filter { theirs[$0.key] == $0.value && !($0.key.hasPrefix("board-") && $0.key.hasSuffix("-F17")) }.keys.sorted()
        #expect(same.isEmpty, "Convoy draws exactly what Wayfinder draws in: \(same)")
    }
}

@Suite("Change 219: skins-only × Convoy goldens and proof manifest")
@MainActor
struct ConvoySkinProofTests {
    @Test func everyConvoySkinsOnlyStateMatchesTheRecordedRender() throws { try SkinProof.expectEveryStateAsRecorded("convoy") }
}
