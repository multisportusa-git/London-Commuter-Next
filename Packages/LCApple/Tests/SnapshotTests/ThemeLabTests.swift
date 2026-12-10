@testable import Domain
@testable import Presentation
@testable import Application
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import CommuterThemes
import Foundation
import Testing

@Suite("Theme Lab")
@MainActor
struct ThemeLabTests {
    // F4 on the Mac: the same export the phone runs must report 100%.
    @Test func exportDrawsEveryRequiredSlot() throws {
        // Commuter's own export (the P0 numbers), read from the shared export's root; Line's is checked in LineThemeLabTests.
        let shared = try SharedThemeLabExport.commuterLineAndTraveler()
        let folder = shared.dir, report = shared.root
        let missing = report.results.flatMap { theme, fixtures in
            fixtures.flatMap { fixture, slots in slots.filter { $0.value == "missing" }.map { "\(theme)/\(fixture)/\($0.key)" } }
        }
        #expect(missing.isEmpty, "missing: \(missing.sorted())")
        #expect(report.complete && report.percent == 100 && report.required > 100)
        // The board's totals keep their meaning (board rows only); the trip screen has its own.
        let boardStatuses = report.results.values.flatMap { $0.values.flatMap(\.values) }
        #expect(report.required == boardStatuses.filter { $0.hasPrefix("drawn") || $0 == "missing" }.count)
        #expect(report.drawn == boardStatuses.filter { $0.hasPrefix("drawn") }.count)
        let tripStatuses = report.tripResults.values.flatMap { $0.values.flatMap(\.values) }
        #expect(report.tripRequired == tripStatuses.filter { $0.hasPrefix("drawn") || $0 == "missing" }.count)
        #expect(report.tripDrawn == tripStatuses.filter { $0.hasPrefix("drawn") }.count)
        #expect(report.tripComplete && report.tripPercent == 100 && report.tripRequired > 800)

        // What must be drawn is fixed here, not decided by the code under
        // test: a slot that vanishes from a fixture fails, it does not turn
        // into "not shown".
        for theme in ["wayfinder", "wireframe", "convoy", "grid", "obsidian", "hallows"] {
            let r = try #require(report.results[theme])
            for variant in ["F05", "F05-F16", "F05-F17-themeMax"] {
                let f05 = try #require(r[variant])
                for slot in ["boardHeader", "boardTabs", "boardFilters", "board", "board-platforms", "callingPoints", "boardMessages",
                             "boardFooter", "platformHero", "screenTitle", "search", "stationList", "search-results",
                             "stationList-results", "search-noMatch", "search-failed", "screen-board", "screen-arrivals",
                             "screen-platforms", "screen-platform", "screen-find", "screen-find-results", "screen-find-noMatch",
                             "screen-find-failed"] {
                    #expect(f05[slot] == "drawn", "\(theme) \(variant) \(slot): \(f05[slot] ?? "no entry")")
                }
            }
            for f in ["F06", "F07", "F08"] { #expect(r[f]?["states"] == "drawn", "\(theme) \(f) states") }
            #expect(r["F20"]?["screen-arrivals"] == "not shown in this state") // no arrivalsBoard capability
            #expect(r["F07"]?["platformHero"] == "not shown in this state")
            #expect(r["F05-F17"]?["screen-board"] == "drawn (one-column layout)")
            // Every key has a status: no slot is silently absent.
            for (_, slots) in r { #expect(!slots.values.contains("")) }
        }
        #expect(Set(report.results.keys) == ["wayfinder", "wireframe", "convoy", "grid", "obsidian", "hallows"])
        #expect(report.results["wayfinder"]?.keys.count == LabFixture.allCases.count * LabVariant.allCases.count)
        // Commuter's PNGs only: the other templates' are in template-<id>/ folders of the shared export.
        let pngs = FileManager.default.enumerator(atPath: folder.path)?.compactMap { $0 as? String }
            .filter { $0.hasSuffix(".png") && !$0.hasPrefix("template-") } ?? []
        // Trip rows (PR-B) are in `tripResults`; their PNGs are in the same folder.
        let drawnFiles = (Array(report.results.values) + Array(report.tripResults.values)).flatMap { $0.values.flatMap(\.values) }.filter { $0.hasPrefix("drawn") }.count
        // The screen x state pairs (Change 170) are PNGs too: one per theme x pair, counted by their own totals.
        #expect(pngs.count == drawnFiles + report.stateDrawn)
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("completeness.json").path))
    }
}

@Suite("Theme Lab: trip rows")
@MainActor
struct ThemeLabTripTests {
    // The trip screen's rows: every TripFixture (and no trip) x variant x theme, slot by slot and the whole screen.
    @Test func exportCoversTheTripScreen() throws {
        // Commuter's trip rows, from the shared export's root: the same `runTrips` call (every theme, Commuter, this clock) once.
        let now = TripFixtures.referenceNow
        #expect(now == GoldenRender.now, "the shared export is drawn at this test's clock")
        let root = try SharedThemeLabExport.commuterLineAndTraveler().root
        let required = root.tripRequired, drawn = root.tripDrawn
        let tripResults = root.tripResults
        let rows = (1 + TripFixture.allCases.count) * LabVariant.allCases.count
        #expect(Set(tripResults.keys) == ["wayfinder", "wireframe", "convoy", "grid", "obsidian", "hallows"])
        for theme in ["wayfinder", "wireframe", "convoy", "grid", "obsidian", "hallows"] { #expect(tripResults[theme]?.count == rows, "\(theme)") }

        let wireframe = try #require(tripResults["wireframe"])
        for fixture in [nil] + TripFixture.allCases.map({ Optional($0) }) {
            let model = TripScreenModel.make(fixture.map { TripFixtures.make($0, now: now) })
            for variant in LabVariant.allCases {
                let base = "trip-" + (fixture?.rawValue ?? "none")
                let key = variant == .normal ? base : "\(base)-\(variant.rawValue)"
                let slots = try #require(wireframe[key])
                #expect(slots["screen-trip"]?.hasPrefix("drawn") == true, "wireframe \(key) screen")
                for slot in SlotID.allCases where slot.isTrip {
                    let expected = variant == .largestText ? nil : (model.slots.contains(slot) ? "drawn" : "not shown in this state")
                    if variant != .largestText { #expect(slots[slot.rawValue] == expected, "wireframe \(key) \(slot.rawValue): \(slots[slot.rawValue] ?? "no entry")") }
                }
            }
        }
        // Wayfinder draws the trip with its own skins (P4); above its largest size the one-column layout, still in its skins (Change 248).
        let wayfinder = try #require(tripResults["wayfinder"])
        #expect(wayfinder["trip-onBoard"]?["tripNow"] == "drawn")
        #expect(wayfinder["trip-onBoard"]?["screen-trip"] == "drawn")
        #expect(wayfinder["trip-onBoard-F17"]?["screen-trip"] == "drawn (one-column layout)")
        // Convoy draws the trip with the shared Commuter renderers since P5 (Change 219); Grid (until P6) has none.
        let convoy = try #require(tripResults["convoy"])
        #expect(convoy["trip-onBoard"]?["tripNow"] == "drawn")
        #expect(convoy["trip-onBoard"]?["screen-trip"] == "drawn")
        #expect(wireframe["trip-none"]?["tripNow"] == "drawn" && wireframe["trip-none"]?["tripHeader"] == "not shown in this state"
                && wireframe["trip-none"]?["tripFooter"] == "not shown in this state")
        #expect(required > 800 && drawn == required, "every required trip slot and screen is drawn: \(drawn)/\(required)")
        for (_, rows) in tripResults { for (_, slots) in rows { #expect(!slots.values.contains("missing")) } }
    }
}

/// `THEME_LAB_OUT=<folder> swift test --filter keepExport` keeps a Mac
/// export to look at (not part of the normal run).
@Suite("Theme Lab (manual)")
@MainActor
struct ThemeLabManual {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["THEME_LAB_OUT"] != nil))
    func keepExport() throws {
        let out = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["THEME_LAB_OUT"]))
        try ThemeLabExport.run(into: out)
    }
}
