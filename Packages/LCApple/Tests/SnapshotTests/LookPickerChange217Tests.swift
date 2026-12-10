@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import CommuterThemes
import Foundation
import os
import SwiftUI
import Testing
import ThemeConvoy
import ThemeGrid
import ThemeWayfinder
import ThemeWireframe

// Change 217: Settings › Look, a Template picker and a Theme picker read from the registries (JB, 16 Oct: "A PICKER FOR
// TEMPLATES AND A PICKER FOR THEMES" and "DESIGN SHOULD ALLOW FOR EASY UPDATES FOR FUTURE 'TEMPLATES' AND 'THEMES'").
// Failure modes R326-R330; each test failed first against the stub run quoted in the PR.

@MainActor
private func fresh() throws -> UserDefaults {
    let name = "c217-look-\(UUID().uuidString)"
    let d = try #require(UserDefaults(suiteName: name))
    d.removePersistentDomain(forName: name)
    return d
}

private func args(_ a: String...) -> DebugLaunch { DebugLaunch(arguments: ["app"] + a) }

@Suite("Look pickers (Change 217)")
@MainActor
struct LookPickerChange217Tests {
    private var all: LookCatalogue { LookCatalogue(includeQA: true) }
    /// R326-R329 run on pairs pinned HERE, so building Commuter × Convoy (P5) or × Grid (P6) changes no test.
    private static let pinnedEntries = [ThemeEntry(ThemeWayfinder.theme, builtFor: [.commuter, .line]),
                                        ThemeEntry(ThemeWireframe.theme, builtFor: [.commuter, .line], qaOnly: true),
                                        ThemeEntry(ThemeConvoy.theme, builtFor: [.line]),
                                        ThemeEntry(ThemeGrid.theme, builtFor: [.line])]
    private var pinned: LookCatalogue { LookCatalogue(entries: Self.pinnedEntries, includeQA: true) }
    private func launch(_ d: UserDefaults, _ a: DebugLaunch = args()) -> Look {
        AppLook.make(args: a, store: LabsLook(defaults: d), glyphStore: GlyphColourStore(defaults: d), entries: Self.pinnedEntries)
    }

    private func model(_ stored: Any?, catalogue: LookCatalogue? = nil, launch: DebugLaunch = args()) throws -> (LookPickerModel, UserDefaults) {
        let d = try fresh()
        if let stored { d.set(stored, forKey: LabsLook.key) }
        return (LookPickerModel(catalogue: catalogue ?? pinned, store: LabsLook(defaults: d), glyphStore: GlyphColourStore(defaults: d), args: launch), d)
    }

    // MARK: R330 — a registered template or theme is always in the pickers (registry entry only, no picker change)

    @Test func r330EveryRegisteredTemplateIsInTheTemplatePicker() throws {
        #expect(Set(TemplateRegistry.all.map(\.id)).count == TemplateRegistry.all.count, "duplicate template id")
        #expect(Set(ThemeRegistry.entries.map(\.theme.id)).count == ThemeRegistry.entries.count, "duplicate theme id")
        for includeQA in [true, false] {
            let live = LookCatalogue(includeQA: includeQA)
            let (m, _) = try model(nil, catalogue: live)
            for t in TemplateRegistry.all {
                #expect(m.templateOptions.contains { $0.id == t.id }, "registered template \(t.id) missing (QA \(includeQA))")
                #expect(!live.themes(for: t.id).isEmpty, "registered template \(t.id) has no theme built for it (QA \(includeQA))")
            }
        }
    }

    @Test func r330EveryRegisteredThemeIsUnderEachTemplateItIsBuiltForAndNoOther() throws {
        #expect(ThemeRegistry.all.map(\.id) == ThemeRegistry.entries.map(\.theme.id), "`all` is the entries' themes, in order")
        let registered = Set(TemplateRegistry.all.map(\.id))
        for entry in ThemeRegistry.entries {
            #expect(!entry.builtFor.isEmpty, "\(entry.theme.id) is registered for no template")
            #expect(Set(entry.builtFor).isSubset(of: registered), "\(entry.theme.id) names an unregistered template")
        }
        for includeQA in [true, false] {
            for t in TemplateRegistry.all {
                let (m, _) = try model(["template": t.id.rawValue], catalogue: LookCatalogue(includeQA: includeQA))
                #expect(m.template.id == t.id)
                let expected = ThemeRegistry.entries.filter { $0.builtFor.contains(t.id) && (includeQA || !$0.qaOnly) }.map(\.theme.id)
                #expect(m.themeOptions.map(\.id) == expected, "Theme picker under \(t.id) (QA \(includeQA))")
            }
        }
    }

    /// A theme and a template that exist only as registry entries reach the pickers, named from their ids.
    @Test func r330ANewTemplateAndThemeNeedOnlyARegistryEntry() throws {
        let probeTheme = Theme(id: ThemeID("p217-probe"), tokens: ThemeWayfinder.theme.tokens, skins: ThemeWayfinder.theme.skins,
                               maxDynamicType: .xxLarge, appearance: .dark)
        let probeTemplate = Template(id: TemplateID("p217-probe-template"))
        let catalogue = LookCatalogue(templates: TemplateRegistry.all + [probeTemplate],
                                      entries: ThemeRegistry.entries + [ThemeEntry(probeTheme, builtFor: [.line, probeTemplate.id])],
                                      includeQA: true)
        let (m, d) = try model(["template": "line"], catalogue: catalogue)
        #expect(m.themeOptions.last?.id == probeTheme.id && m.themeOptions.last?.name == "P217 Probe")
        #expect(m.themeOptions.last?.appearance == "Dark only")
        m.choose(template: probeTemplate.id)
        #expect(m.templateOptions.dropLast().last?.name == "P217 Probe Template" && m.template.id == probeTemplate.id,
                "Classic (Change 222) stays last, after the registry's templates")
        #expect(m.themeOptions.map(\.id) == [probeTheme.id] && m.theme.id == probeTheme.id)
        #expect(d.dictionary(forKey: LabsLook.key) as? [String: String] == ["template": "p217-probe-template", "theme": "p217-probe"])
        // A template no theme is built for is not offered (never an empty Theme picker).
        let orphan = LookCatalogue(templates: TemplateRegistry.all + [Template(id: TemplateID("orphan"))], includeQA: true)
        #expect(!orphan.templates.contains { $0.id.rawValue == "orphan" })
    }

    @Test func qaSkinOnlyInDebugBuilds() {
        #expect(!LookCatalogue(includeQA: false).entries.contains { $0.theme.id == .wireframe })
        #expect(LookCatalogue(includeQA: true).entries.contains { $0.theme.id == .wireframe })
        // In a release build, a stored Wireframe is not offered: the template's first theme draws, saying so.
        let release = LookCatalogue(includeQA: false).resolve(template: "line", theme: "wireframe")
        #expect(release.theme.id == .wayfinder && release.fallback == .savedUnavailable)
    }

    // MARK: Launch reads the saved theme (it was ignored before Change 217)

    @Test func launchDrawsTheSavedPair() throws {
        let d = try fresh()
        d.set(["template": "line", "theme": "convoy"], forKey: LabsLook.key)
        let look = launch(d)
        #expect(look.template.id == .line && look.theme.id == .convoy)
        // DEBUG arguments still replace their half as given (QA may draw an unbuilt pair).
        #if DEBUG
        let qa = launch(d, args("-theme", "grid", "-template", "commuter"))
        #expect(qa.template.id == .commuter && qa.theme.id == .grid)
        #endif
        // Safe mode: Wireframe on Commuter, whatever is saved.
        let safe = launch(d, args("-themeSafeMode"))
        #expect(safe.template.id == .commuter && safe.theme.id == .wireframe)
        let (m, _) = try model(["template": "line", "theme": "convoy"], launch: args("-themeSafeMode"))
        #expect(m.safeMode && m.template.id == .line && m.theme.id == .convoy, "the page shows the saved pair and says safe mode is on")
    }

    // MARK: R326 — unknown or removed stored theme

    @Test func r326UnknownStoredThemeFallsBackAndSaysSo() throws {
        for bad in ["nope", "", " ", "WAYFINDER", "convoy ", "💥", String(repeating: "x", count: 10_000)] {
            let (m, d) = try model(["template": "line", "theme": bad])
            #expect(m.template.id == .line && m.theme.id == .wayfinder, "theme \(bad.prefix(12))")
            #expect(m.fallback == .savedUnavailable && m.fallbackLine?.contains("Line · Wayfinder") == true)
            let look = launch(d)
            #expect(look.template.id == .line && look.theme.id == .wayfinder)
            #expect(d.dictionary(forKey: LabsLook.key) as? [String: String] == ["template": "line", "theme": bad], "reading never rewrites")
        }
    }

    @Test func r326ThemeRemovedFromTheRegistry() throws {
        let withoutConvoy = LookCatalogue(entries: Self.pinnedEntries.filter { $0.theme.id != .convoy }, includeQA: true)
        let (m, d) = try model(["template": "line", "theme": "convoy"], catalogue: withoutConvoy)
        #expect(m.theme.id == .wayfinder && m.fallback == .savedUnavailable)
        #expect(!m.themeOptions.contains { $0.id == .convoy })
        let look = AppLook.make(args: args(), store: LabsLook(defaults: d), glyphStore: GlyphColourStore(defaults: d), entries: withoutConvoy.entries)
        #expect(look.theme.id == .wayfinder)
    }

    // MARK: R327 — a stored pair that isn't built

    @Test func r327UnbuiltStoredPairDrawsTheTemplatesFirstTheme() throws {
        let (m, d) = try model(["template": "commuter", "theme": "grid"])
        #expect(m.template.id == .commuter && m.theme.id == .wayfinder)
        #expect(m.fallback == .notBuilt(theme: .grid, template: .commuter, chosen: .wayfinder))
        #expect(m.fallbackLine == "Grid isn't ready for Commuter yet, so Wayfinder is chosen.")
        #expect(!m.themeOptions.contains { $0.id == .grid })
        let look = launch(d)
        #expect(look.template.id == .commuter && look.theme.id == .wayfinder)
        // A theme-only value (no template) is checked against Commuter.
        let (alone, _) = try model(["theme": "convoy"])
        #expect(alone.template.id == .commuter && alone.theme.id == .wayfinder && alone.fallback != nil)
    }

    // MARK: R328 — corrupt or absent prefs, first launch

    @Test func r328FirstLaunchAndCorruptPrefs() throws {
        let (first, firstStore) = try model(nil)
        #expect(first.template.id == .commuter && first.theme.id == .wayfinder && first.fallback == nil)
        #expect(firstStore.object(forKey: LabsLook.key) == nil, "opening the page writes nothing")
        let corrupt: [Any] = ["line", 42, Data([0xFF, 0x00]), ["line"], ["template": 7], ["theme": ["convoy"]], true,
                              ["template": "line", "theme": 3]]
        for value in corrupt {
            let (m, d) = try model(value)
            #expect(m.template.id == .commuter && m.theme.id == .wayfinder && m.fallback == .savedUnavailable, "\(value)")
            #expect(d.object(forKey: LabsLook.key) != nil, "reading never removes what is stored")
            let look = launch(d)
            #expect(look.template.id == .commuter && look.theme.id == .wayfinder)
            // Picking over a corrupt value starts afresh with a whole pair.
            m.choose(template: .line)
            #expect(d.dictionary(forKey: LabsLook.key) as? [String: String] == ["template": "line", "theme": "wayfinder"])
        }
    }

    // MARK: R329 — a template change forces a theme fallback; never an unbuilt pair saved

    @Test func r329TemplateChangeMovesAnUnbuiltThemeAndSaysSo() throws {
        let (m, d) = try model(["template": "line", "theme": "grid", "density": "tight"])
        #expect(m.template.id == .line && m.theme.id == .grid && m.fallback == nil)
        m.choose(template: .commuter)
        #expect(m.template.id == .commuter && m.theme.id == .wayfinder)
        #expect(m.fallback == .notBuilt(theme: .grid, template: .commuter, chosen: .wayfinder))
        #expect(d.dictionary(forKey: LabsLook.key) as? [String: String] == ["template": "commuter", "theme": "wayfinder", "density": "tight"],
                "a whole pair is saved, and a later build's field kept")
        // An unbuilt or unknown theme can't be picked; an unknown template is ignored.
        m.choose(theme: .grid)
        m.choose(theme: ThemeID("nope"))
        m.choose(template: TemplateID("traveler"))
        #expect(m.template.id == .commuter && m.theme.id == .wayfinder)
        // A built theme clears the fallback line; keeping a built theme across a template change says nothing.
        m.choose(template: .line)
        #expect(m.theme.id == .wayfinder && m.fallback == nil)
        m.choose(theme: .convoy)
        #expect(m.theme.id == .convoy && m.fallback == nil && m.summary == "Line · Convoy")
        #expect(LookPickerModel.savedSummary(catalogue: pinned, store: LabsLook(defaults: d)) == "Line · Convoy")
        #expect(m.spokenSummary == "Line, Convoy")
        let relaunch = launch(d)
        #expect(relaunch.template.id == .line && relaunch.theme.id == .convoy, "applies at the next launch")
    }

    // MARK: Words, appearance, preview

    @Test func namesAppearanceAndVoiceOver() throws {
        #expect(LookPickerModel.name(of: ThemeID("the-local")) == "The Local", "a theme with no Copy name yet is never blank")
        #expect(LookPickerModel.name(of: ThemeID.convoy) == "Convoy" && LookPickerModel.name(of: TemplateID.line) == "Line")
        let (m, _) = try model(["template": "line"])
        let byID = Dictionary(uniqueKeysWithValues: m.themeOptions.map { ($0.id, $0) })
        #expect(byID[.wayfinder]?.appearance == "Light and dark" && byID[.convoy]?.appearance == "Light and dark", "KD-1, KD-2: Day and Night forms")
        #expect(byID[.grid]?.appearance == "Light and dark", "KD-4: Grid's Day form")
        #expect(byID[.grid]?.spoken == "Grid, theme, light and dark")
        #expect(m.templateOptions.first { $0.id == .line }?.spoken == "Line, template")
        #expect(byID[.wireframe]?.spoken == "Wireframe, test look, theme, light only", "spoken names use the spoken wording")
        #expect(m.templateOptions.filter(\.isSelected).map(\.id) == [.line] && m.themeOptions.filter(\.isSelected).map(\.id) == [.wayfinder])
    }

    @Test func previewSampleIsThreeRowsAndNeverLive() throws {
        let now = Date(timeIntervalSince1970: 1_792_000_000)
        let board = try #require(LookPreviewSample.board(now: now))
        #expect(board.rows.count == 3)
        let sample = try #require(LookPreviewSample.model(now: now))
        #expect(sample.rows.count == 3)
        // No freshness, so no theme can say "Live", give an age, or a stale/offline line over made-up rows.
        #expect(sample.freshness == .none)
        for later in [now, now.addingTimeInterval(30), now.addingTimeInterval(3_600)] {
            #expect(sample.sourceLine(now: later) == nil && sample.updated(now: later) == nil && sample.stateLine(now: later) == nil)
        }
        // A real loaded board of the same rows does say Live: the sample is what removes it.
        let data = BoardData(board: board, source: .liveNationalRail, fetchedAt: now, platformChanges: [:])
        let real = BoardModel.make(stationName: "London Bridge", isNationalRail: true, state: .loaded(data), capabilities: .baseline,
                                   tab: .departures, filter: .all, expandedRowID: nil)
        #expect(real.sourceLine(now: now) != nil && real.asSample().sourceLine(now: now) == nil && real.asSample().rows == real.rows)
        // Drawn in every offered pair without trapping.
        for t in all.templates {
            for theme in all.themes(for: t.id) {
                let png = GoldenRender.png(BoardScreen(model: sample, send: { _ in }, refresh: {})
                    .look(Look(theme: theme, template: t)).environment(\.chassisClock, .fixed(now))
                    .environment(\.chassisStaticLayout, true).frame(width: 390, height: 320))
                #expect(png != nil, "\(t.id) × \(theme.id)")
            }
        }
    }

    // MARK: The lock rule: while locked a pick does nothing and saves nothing

    @Test func lockedPicksAreNoOps() throws {
        let (m, d) = try model(["template": "line", "theme": "grid"])
        m.choose(template: .commuter, locked: true)
        m.choose(theme: .convoy, locked: true)
        #expect(m.template.id == .line && m.theme.id == .grid && m.fallback == nil)
        #expect(d.dictionary(forKey: LabsLook.key) as? [String: String] == ["template": "line", "theme": "grid"])
        m.choose(theme: .convoy, locked: false)
        #expect(m.theme.id == .convoy, "unlocked, the same pick works")
    }

    // MARK: Each offered theme's name can show in its own face before it is picked

    @Test func theCatalogueRegistersTheOfferedThemesFonts() {
        let seen = OSAllocatedUnfairLock(initialState: Set<String>())
        let registry = FontRegistry(register: { url in
            seen.withLock { _ = $0.insert(url.lastPathComponent) }
            return FontRegistry.Registration(ok: true, alreadyRegistered: false)
        }, lookup: { _ in false })
        _ = LookCatalogue(entries: Self.pinnedEntries, includeQA: true, fonts: registry)
        let expected = Set(Self.pinnedEntries.flatMap { $0.theme.fonts.compactMap { $0.url?.lastPathComponent } })
        #expect(!expected.isEmpty && seen.withLock { $0 } == expected)
    }
}
