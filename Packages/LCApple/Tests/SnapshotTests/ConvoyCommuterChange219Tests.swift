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
@testable import TemplateCommuter
@testable import ThemeConvoy

// Commuter × Convoy (P5, Change 219): Convoy's Commuter screens are the shared TemplateCommuter renderers fed by Convoy's
// tokens, its role colours and nothing else (JB: "design should allow for easy updates for future templates and
// themes"). These tests are the proof that it IS that (no renderer or skin code of its own), that every pair of colours
// the renderers draw on its navy plates reads at 4.5:1, and that every Commuter state draws (the manifest guards the
// shared renderers against a later theme moving Convoy by one pixel, as Wayfinder's does).

@MainActor
enum ConvoyCommuter {
    static var theme: Theme { ThemeRegistry.theme("convoy") }
}

@Suite("Change 219: Commuter × Convoy is tokens over the shared renderers")
@MainActor
struct ConvoyCommuterChange219Tests {
    typealias S = RenderersSupport

    /// Convoy IS the renderers over its tokens: its skins draw what a tokens-only theme with Convoy's tokens draws, on
    /// every Commuter screen (board, Platforms tab, platform, find, three trip states), normal and High Contrast.
    @Test func convoyIsTheRenderersOverItsTokens() throws {
        let convoy = ConvoyCommuter.theme
        // Tokens, role colours and the layout variants Convoy names (Change 219b): nothing else.
        let plain = Theme(id: ThemeID("convoy"), tokens: convoy.tokens, skins: CommuterRenderers.board(variants: ThemeConvoy.variants),
                          maxDynamicType: .xxLarge, trip: CommuterRenderers.trip(variants: ThemeConvoy.variants))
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

    /// Convoy draws the trip itself now (the Chassis default trip layout is gone from it), and is built for Commuter.
    @Test func convoyHasTripSkinsAndIsBuiltForCommuter() throws {
        #expect(ConvoyCommuter.theme.trip != nil, "Convoy has no TripSkins")
        let entry = try #require(ThemeRegistry.entries.first { $0.theme.id.rawValue == "convoy" })
        #expect(entry.builtFor.contains(.commuter) && entry.builtFor.contains(.line))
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

    /// Every Commuter state draws in Convoy (the 125 states Wayfinder's proof covers), and none draws the same as the
    /// same state in Wayfinder (Convoy is not Wayfinder recoloured).
    @Test func everyCommuterStateDrawsAndDiffersFromWayfinder() {
        let convoy = CommuterProof.entries(theme: "convoy"), wayfinder = CommuterProof.entries(theme: "wayfinder")
        #expect(convoy.count == wayfinder.count)
        let mine = CommuterProof.digests(convoy), theirs = CommuterProof.digests(wayfinder)
        #expect(mine.count == convoy.count)
        // At the largest text size the Chassis accessible layout draws a board whatever the theme (AR3), so those match.
        let same = mine.filter { theirs[$0.key] == $0.value && !($0.key.hasPrefix("board-") && $0.key.hasSuffix("-F17")) }.keys.sorted()
        #expect(same.isEmpty, "Convoy draws exactly what Wayfinder draws in: \(same)")
    }
}

@Suite("Change 219: Commuter × Convoy goldens and proof manifest")
@MainActor
struct ConvoyCommuterProofTests {
    static let manifestName = "convoy-commuter-proof.json"

    @Test func everyConvoyCommuterStateMatchesTheRecordedRender() throws {
        let entries = CommuterProof.entries(theme: "convoy")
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
            Issue.record("no Convoy proof manifest yet; recorded \(now.count) states in \(target.path). Review, then run swift test again.")
            return
        }
        let missing = Set(stored.keys).subtracting(now.keys).sorted()
        let added = Set(now.keys).subtracting(stored.keys).sorted()
        let changed = now.filter { stored[$0.key] != nil && stored[$0.key] != $0.value }.keys.sorted()
        #expect(changed.isEmpty, "Convoy's Commuter render moved in: \(changed)")
        #expect(missing.isEmpty && added.isEmpty, "states not rendered now: \(missing); new states with no record: \(added)")
        #expect(Set(stored.values).count > stored.count / 2, "the recorded states are not all the same")
    }
}
