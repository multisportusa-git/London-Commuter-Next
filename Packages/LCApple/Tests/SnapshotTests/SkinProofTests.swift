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

// The skins-only proof (P5 refactor, Change 218): every skins-only screen state Wayfinder draws, as a SHA-256 of its
// render, kept in `Goldens/wayfinder-commuter-proof.json`. The four P0 goldens and P4's trip goldens cover one state
// each; Wayfinder's shared skin renderers have many more branches (cancelled and changed rows, the Platforms tab, calling
// points, every board state, every trip fixture, High Contrast, dark mode). The manifest was recorded from the code
// BEFORE the skins became token-driven renderers any theme can feed, so a later change to those shared renderers (P5
// Convoy, P6 Grid, any theme after them) that moves one pixel of Wayfinder fails here. The renders are the goldens'
// (fixed clock, 390 pt, @2x, Core Graphics), so the same rules apply: tied to the Mac's macOS and Xcode version;
// regenerate with review after an Xcode update (delete the manifest, run `swift test` twice), never to pass a change.

@MainActor
enum SkinProof {
    static let now = GoldenRender.now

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

    static func manifest(_ theme: String) -> String { "\(theme)-commuter-proof.json" }
    static func stored(_ theme: String = "wayfinder") -> [String: String]? {
        GoldenRender.bundledFolder
            .flatMap { try? Data(contentsOf: $0.appendingPathComponent(manifest(theme))) }
            .flatMap { try? JSONDecoder().decode([String: String].self, from: $0) }
    }

    /// The states that draw a system symbol another macOS draws differently: a digest cannot say how far apart two renders are, so these
    /// also have their picture, in `Goldens/proofs`. The star (find) differs by edge rounding (`GoldenRender.sameDrawing`). The offline
    /// board's `wifi.slash` is Apple's own drawing and differs by up to 27 of 255 on 24 pixels between macOS 27.0 (GitHub's machine)
    /// and 27.2: no allowance covers that, so it has a second picture, `@macOS27.0`, taken there, and only a Mac on 27.0 reads it.
    static let pictured = ["board-F06", "board-F06-F16", "board-F06-F17", "find-idle", "find-idle-F16", "find-idle-dark"]

    /// Every state of `theme` draws what its manifest records. A state with a picture may differ from its digest by edge rounding only.
    static func expectEveryStateAsRecorded(_ theme: String, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let entries = entries(theme: theme), now = digests(entries), name = manifest(theme)
        #expect(now.count == entries.count, "every state rendered (\(now.count) of \(entries.count))", sourceLocation: sourceLocation)
        func record(_ data: Data, _ file: String) throws {
            let target = GoldenRender.sourceFolder.appendingPathComponent(file)
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: target)
            GoldenRender.keepRecorded(data, as: target.lastPathComponent)
            Issue.record("no record yet; wrote \(target.path). Review, then run swift test again.", sourceLocation: sourceLocation)
        }
        guard let stored = stored(theme) else {
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            return try record(enc.encode(now), name)
        }
        func digest(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }
        var changed: [String] = []
        for e in entries where stored[e.name] != nil {
            let picture = "proofs/\(theme)-\(e.name).png"
            let kept = GoldenRender.bundledFolder.flatMap { try? Data(contentsOf: $0.appendingPathComponent(picture)) }
            if pictured.contains(e.name) {
                guard let kept else { if let png = GoldenRender.png(e.view, variant: e.variant, scheme: e.scheme) { try record(png, picture) }; continue }
                #expect(digest(kept) == stored[e.name], "\(picture) is not the picture the manifest records", sourceLocation: sourceLocation)
            }
            guard now[e.name] != stored[e.name] else { continue }
            let png = GoldenRender.png(e.view, variant: e.variant, scheme: e.scheme)
            let os = ProcessInfo.processInfo.operatingSystemVersion
            let there = GoldenRender.bundledFolder.flatMap { try? Data(contentsOf: $0.appendingPathComponent("proofs/\(theme)-\(e.name)@macOS\(os.majorVersion).\(os.minorVersion).png")) }
            if let a = png.flatMap(GoldenRender.pixels), [kept, there].contains(where: { $0.flatMap(GoldenRender.pixels).map { GoldenRender.sameDrawing(a, $0) } ?? false }) { continue }
            changed.append(e.name)
            if let png { GoldenRender.keepRecorded(png, as: "\(theme)-\(e.name).png") }
        }
        let missing = Set(stored.keys).subtracting(now.keys).sorted(), added = Set(now.keys).subtracting(stored.keys).sorted()
        #expect(changed.isEmpty, "\(theme)'s skins-only render moved in: \(changed)", sourceLocation: sourceLocation)
        #expect(missing.isEmpty && added.isEmpty, "states not rendered now: \(missing); new states with no record: \(added)", sourceLocation: sourceLocation)
        #expect(Set(stored.values).count > stored.count / 2, "the recorded states are not all the same", sourceLocation: sourceLocation)
    }
}

@Suite("skins-only proof: Wayfinder's skins-only screens, every state, byte for byte (Change 218)")
@MainActor
struct SkinProofTests {
    @Test func everyWayfinderSkinsOnlyStateMatchesTheRecordedRender() throws { try SkinProof.expectEveryStateAsRecorded("wayfinder") }

    /// The proof is only worth anything if its states actually differ: a manifest of identical digests would pass on a
    /// blank render.
    @Test func theRecordedStatesAreNotAllTheSame() throws {
        let stored = try #require(SkinProof.stored())
        #expect(Set(stored.values).count > stored.count / 2, "\(Set(stored.values).count) distinct renders in \(stored.count) states")
    }
}
