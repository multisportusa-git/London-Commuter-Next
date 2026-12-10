@testable import Presentation
@testable import Application
@testable import Domain
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import CryptoKit
import Foundation
import SwiftUI
import Testing

// The Commuter proof (P5 refactor, Change 218): every Commuter screen state Wayfinder draws, as a SHA-256 of its
// render, kept in `Goldens/wayfinder-commuter-proof.json`. The four P0 goldens and P4's trip goldens cover one state
// each; Wayfinder's Commuter skins have many more branches (cancelled and changed rows, the Platforms tab, calling
// points, every board state, every trip fixture, High Contrast, dark mode). The manifest was recorded from the code
// BEFORE the skins became token-driven renderers any theme can feed, so a later change to those shared renderers (P5
// Convoy, P6 Grid, any theme after them) that moves one pixel of Wayfinder fails here. The renders are the goldens'
// (fixed clock, 390 pt, @2x, Core Graphics), so the same rules apply: tied to the Mac's macOS and Xcode version;
// regenerate with review after an Xcode update (delete the manifest, run `swift test` twice), never to pass a change.

@MainActor
enum CommuterProof {
    static let now = GoldenRender.now
    static let manifestName = "wayfinder-commuter-proof.json"

    struct Entry {
        let name: String
        let view: AnyView
        let variant: GoldenVariant
        let scheme: ColorScheme
    }

    /// Every state: boards (every fixture, three variants; tabs and expanded calling points), platform boards (every
    /// platform group), find (every kind), trips (every fixture, normal and High Contrast), and the dark ground.
    static func entries(theme id: String = "wayfinder") -> [Entry] {
        let theme = GoldenRender.theme(id)
        var out: [Entry] = []
        func add(_ name: String, _ view: some View, _ variant: GoldenVariant = .normal, _ scheme: ColorScheme? = nil) {
            out.append(Entry(name: variant == .normal ? name : "\(name)-\(variant.rawValue)", view: AnyView(view.environment(\.theme, theme)),
                             variant: variant, scheme: scheme ?? GoldenRender.scheme(for: theme)))
        }
        let variants: [GoldenVariant] = [.normal, .highContrast, .largestText]
        for f in LabFixture.allCases {
            for v in variants { add("board-\(f.rawValue)", BoardScreen(model: LabData.model(f, now: now), send: { _ in }, refresh: {}), v) }
        }
        for tab in [BoardTab.arrivals, .platforms] {
            let model = LabData.model(.f05, now: now, tab: tab)
            for v in [GoldenVariant.normal, .highContrast] { add("board-F05-\(tab)", BoardScreen(model: model, send: { _ in }, refresh: {}), v) }
        }
        for v in [GoldenVariant.normal, .highContrast] {
            add("board-F05-expanded", BoardScreen(model: LabData.model(.f05, now: now, expanded: true), send: { _ in }, refresh: {}), v)
        }
        add("board-F05-dark", BoardScreen(model: LabData.model(.f05, now: now), send: { _ in }, refresh: {}), .normal, .dark)
        let platforms = LabData.model(.f05, now: now, tab: .platforms)
        for g in platforms.platformGroups {
            guard let p = platforms.platformView(g.platform.value) else { continue }
            for v in [GoldenVariant.normal, .highContrast] {
                add("platform-\(g.platform.value)", PlatformScreen(model: p, board: platforms, send: { _ in }, refresh: {}), v)
            }
        }
        for kind in FindKind.allCases {
            for v in [GoldenVariant.normal, .highContrast] { add("find-\(kind.rawValue)", FindBoardScreen(model: LabData.find(now: now, kind), send: { _ in }), v) }
        }
        add("find-idle-dark", FindBoardScreen(model: LabData.find(now: now), send: { _ in }), .normal, .dark)
        for f in TripFixture.allCases {
            let model = TripScreenModel.make(TripFixtures.make(f, now: now))
            for v in [GoldenVariant.normal, .highContrast] { add("trip-\(f.rawValue)", TripScreen(model: model, send: { _ in }), v) }
        }
        add("trip-onBoard-dark", TripScreen(model: TripScreenModel.make(TripFixtures.make(.onBoard, now: now)), send: { _ in }), .normal, .dark)
        add("trip-onBoard-F17", TripScreen(model: TripScreenModel.make(TripFixtures.make(.onBoard, now: now)), send: { _ in }), .largestText)
        return out
    }

    static func digests(_ entries: [Entry]) -> [String: String] {
        var d: [String: String] = [:]
        for e in entries {
            guard let png = GoldenRender.png(e.view, variant: e.variant, scheme: e.scheme) else { continue }
            d[e.name] = SHA256.hash(data: png).map { String(format: "%02x", $0) }.joined()
        }
        return d
    }

    static var stored: [String: String]? {
        GoldenRender.bundledFolder
            .flatMap { try? Data(contentsOf: $0.appendingPathComponent(manifestName)) }
            .flatMap { try? JSONDecoder().decode([String: String].self, from: $0) }
    }
}

@Suite("Commuter proof: Wayfinder's Commuter screens, every state, byte for byte (Change 218)")
@MainActor
struct CommuterProofTests {
    @Test func everyWayfinderCommuterStateMatchesTheRecordedRender() throws {
        let entries = CommuterProof.entries()
        let now = CommuterProof.digests(entries)
        #expect(now.count == entries.count, "every state rendered (\(now.count) of \(entries.count))")
        guard let stored = CommuterProof.stored else {
            let target = GoldenRender.sourceFolder.appendingPathComponent(CommuterProof.manifestName)
            try FileManager.default.createDirectory(at: GoldenRender.sourceFolder, withIntermediateDirectories: true)
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try enc.encode(now)
            try data.write(to: target)
            GoldenRender.keepRecorded(data, as: CommuterProof.manifestName)
            Issue.record("no proof manifest yet; recorded \(now.count) states in \(target.path). Review, then run swift test again.")
            return
        }
        let missing = Set(stored.keys).subtracting(now.keys).sorted()
        let added = Set(now.keys).subtracting(stored.keys).sorted()
        let changed = now.filter { stored[$0.key] != nil && stored[$0.key] != $0.value }.keys.sorted()
        #expect(changed.isEmpty, "Wayfinder's Commuter render moved in: \(changed)")
        #expect(missing.isEmpty && added.isEmpty, "states not rendered now: \(missing); new states with no record: \(added)")
    }

    /// The proof is only worth anything if its states actually differ: a manifest of identical digests would pass on a
    /// blank render.
    @Test func theRecordedStatesAreNotAllTheSame() throws {
        let stored = try #require(CommuterProof.stored)
        #expect(Set(stored.values).count > stored.count / 2, "\(Set(stored.values).count) distinct renders in \(stored.count) states")
    }
}
