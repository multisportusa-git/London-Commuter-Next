@testable import Domain
@testable import Presentation
@testable import Application
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import CommuterThemes
import Foundation
import SwiftUI
import Testing
@testable import TemplateLine

// Group B themes drawn (see CommuterAppLayerTests/GroupBThemeTests for the table): every Line screen draws with every slot
// Wayfinder draws, Commuter and Traveler draw every screen, High Contrast is black and white, and the Theme Lab is complete.
// Goldens for the three templates are recorded last (GoldenRenderTests, TravelerGoldenTests).

@Suite("Group B: Line, Commuter and Traveler draw every screen")
@MainActor
struct GroupBRenderTests {
    /// Every Group B theme built so far (literal: `@Test(arguments:)` reads it outside the main actor; the table
    /// `GroupBRow.all` in CommuterAppLayerTests is the other copy, and GroupBThemeTests checks the registry against it).
    nonisolated static let ids = ["obsidian", "hallows"]

    @Test(arguments: GroupBRenderTests.ids)
    func everyLineScreenDrawsWithEverySlotWayfinderDraws(_ id: String) {
        let theme = ThemeRegistry.theme(id)
        for (name, view) in LineProbe.allScreens() {
            let d = LineProbe.draw(view, theme: theme)
            #expect(!LineProbe.isBlank(d.png), "\(id) \(name): blank")
            let wayfinder = LineProbe.draw(view, theme: ThemeRegistry.theme("wayfinder"))
            #expect(d.png != wayfinder.png, "\(id) \(name): draws like Wayfinder")
            #expect(d.slots == wayfinder.slots && d.fields == wayfinder.fields, "\(id) \(name): drops slots or fields")
        }
    }

    @Test(arguments: GroupBRenderTests.ids)
    func commuterAndTravelerDrawEveryScreen(_ id: String) {
        let theme = ThemeRegistry.theme(id)
        for (name, view) in LineProbe.allScreens() {
            let c = LineProbe.draw(view, theme: theme, template: .commuter)
            #expect(!LineProbe.isBlank(c.png), "\(id) \(name): blank in Commuter")
            let t = TravelerProbe.draw(view, theme: theme)
            #expect(!LineProbe.isBlank(t.png), "\(id) \(name): blank in Traveler")
        }
    }

    @Test(arguments: GroupBRenderTests.ids)
    func highContrastDrawsBlackAndWhiteInEveryTemplate(_ id: String) throws {
        let theme = ThemeRegistry.theme(id)
        for (name, view) in LineProbe.allScreens() {
            let line = try #require(LineProbe.draw(view, theme: theme, variant: .highContrast).png)
            #expect(LineProbe.colouredPixels(line) == 0, "\(id) \(name): Line High Contrast has colour")
            let traveler = try #require(TravelerProbe.draw(view, theme: theme, variant: .highContrast).png)
            #expect(LineProbe.colouredPixels(traveler) == 0, "\(id) \(name): Traveler High Contrast has colour")
        }
    }

    @Test(arguments: GroupBRenderTests.ids)
    func theLineThemeLabIs100PercentForTheTheme(_ id: String) throws {
        let dir = try SharedThemeLabExport.commuterLineAndTraveler().dir
        let line = try JSONDecoder().decode(ThemeLabExport.Report.self, from: Data(contentsOf: dir.appendingPathComponent("template-line/completeness.json")))
        #expect(line.complete && line.percent == 100 && line.tripComplete && line.tripPercent == 100)
        let r = try #require(line.results[id], "\(id) is not in the Theme Lab")
        for variant in ["F05", "F05-F16", "F05-F17"] {
            #expect(r[variant]?["screen-board"]?.hasPrefix("drawn") == true, "\(id) \(variant)")
        }
    }
}

// MARK: the proof manifests (one per Group B theme, like Grid's)

@Suite("Group B: Commuter proof manifests")
@MainActor
struct GroupBCommuterProofTests {
    @Test(arguments: GroupBRenderTests.ids)
    func everyCommuterStateMatchesTheRecordedRender(_ id: String) throws {
        let manifestName = "\(id)-commuter-proof.json"
        let entries = CommuterProof.entries(theme: id)
        let now = CommuterProof.digests(entries)
        #expect(now.count == entries.count, "\(id): every state rendered (\(now.count) of \(entries.count))")
        let stored = GoldenRender.bundledFolder
            .flatMap { try? Data(contentsOf: $0.appendingPathComponent(manifestName)) }
            .flatMap { try? JSONDecoder().decode([String: String].self, from: $0) }
        guard let stored else {
            let target = GoldenRender.sourceFolder.appendingPathComponent(manifestName)
            try FileManager.default.createDirectory(at: GoldenRender.sourceFolder, withIntermediateDirectories: true)
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try enc.encode(now)
            try data.write(to: target)
            GoldenRender.keepRecorded(data, as: manifestName)
            Issue.record("no \(id) proof manifest yet; recorded \(now.count) states in \(target.path). Review, then run swift test again.")
            return
        }
        let missing = Set(stored.keys).subtracting(now.keys).sorted()
        let added = Set(now.keys).subtracting(stored.keys).sorted()
        let changed = now.filter { stored[$0.key] != nil && stored[$0.key] != $0.value }.keys.sorted()
        #expect(changed.isEmpty, "\(id)'s Commuter render moved in: \(changed)")
        #expect(missing.isEmpty && added.isEmpty, "\(id): states not rendered now: \(missing); new states with no record: \(added)")
        #expect(Set(stored.values).count > stored.count / 2, "\(id): the recorded states are not all the same")
    }
}
