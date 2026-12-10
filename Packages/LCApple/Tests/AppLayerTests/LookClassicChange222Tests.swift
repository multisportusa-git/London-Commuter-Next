@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import TestSupport
@testable import CommuterThemes
import Foundation
import Testing
@testable import ThemeConvoy
@testable import ThemeGrid
@testable import ThemeWayfinder
@testable import ThemeWireframe

// Change 222 (JB, 17 Oct ~10:3x): "on the next build, put the legacy screen in the picker as an option thereby keeping it
// on the phone for now but not front and center, the default screen will be commuter x wayfinder for now."
// Classic is the last Template option (the `classic` field of `labs.look.v1`; the saved pair is kept). With no explicit
// Labs choice, a built new-layer journey in `LabsFlag.defaultOn` (New Board) is on unless Classic is chosen; an explicit
// Labs on or off always wins. Failure modes R341-R345; each test failed first (red run quoted in the PR).

@MainActor
private func fresh() throws -> UserDefaults {
    let name = "c222-classic-\(UUID().uuidString)"
    let d = try #require(UserDefaults(suiteName: name))
    d.removePersistentDomain(forName: name)
    return d
}

private func args(_ a: String...) -> DebugLaunch { DebugLaunch(arguments: ["app"] + a) }

@Suite("Classic in the Look picker (Change 222)")
@MainActor
struct LookClassicChange222Tests {
    private static let pinnedEntries = [ThemeEntry(ThemeWayfinder.theme, builtFor: [.commuter, .line]),
                                        ThemeEntry(ThemeWireframe.theme, builtFor: [.commuter, .line], qaOnly: true),
                                        ThemeEntry(ThemeConvoy.theme, builtFor: [.line]),
                                        ThemeEntry(ThemeGrid.theme, builtFor: [.line])]
    private var pinned: LookCatalogue { LookCatalogue(entries: Self.pinnedEntries, includeQA: true) }
    private let classic = LookCatalogue.classicID
    /// Stands for JB's Home/Work: the diff covers every key, so any stray write fails the test.
    private static let homeKey = "homeWork.stand-in"

    private func launch(_ d: UserDefaults, _ a: DebugLaunch = args()) -> Look {
        AppLook.make(args: a, store: LabsLook(defaults: d), glyphStore: GlyphColourStore(defaults: d), entries: Self.pinnedEntries)
    }

    private func model(_ d: UserDefaults, catalogue: LookCatalogue? = nil) -> LookPickerModel {
        LookPickerModel(catalogue: catalogue ?? pinned, store: LabsLook(defaults: d), glyphStore: GlyphColourStore(defaults: d), args: args())
    }

    private func flags(_ d: UserDefaults, _ a: DebugLaunch = args()) -> LabsFlags { LabsFlags(defaults: d, launch: a) }

    // MARK: R341 — first launch, absent or corrupt prefs: Commuter × Wayfinder with the built new journeys on

    @Test func r341FirstLaunchIsCommuterWayfinderWithTheNewBoard() throws {
        let d = try fresh()
        let f = flags(d)
        #expect(f.isOn(.newBoard), "the default board is the new one (Commuter × Wayfinder)")
        #expect(f.isOn(.newTrip), "New Trip is on by default: R310 passed its phone check")
        #expect(f.isOn(.newCommute), "Change 237: New Commute is on by default (the Commute tab on the new layers)")
        #expect(f.isOn(.newNearMe), "N9: Near me is the default Stations tab (K13 parity verified)")
        for flag in LabsFlag.allCases where ![.newBoard, .newTrip, .newCommute, .newNearMe].contains(flag) { #expect(!f.isOn(flag), "\(flag)") }
        let look = launch(d)
        #expect(look.template.id == .commuter && look.theme.id == .wayfinder)
        let m = model(d)
        #expect(!m.isClassic && m.templateOptions.filter(\.isSelected).map(\.id) == [.commuter])
        #expect(m.summary == "Commuter · Wayfinder")
        #expect(d.object(forKey: LabsLook.key) == nil, "reading writes nothing")
        #expect(d.object(forKey: "labs.flags") == nil && d.object(forKey: LabsFlags.offKey) == nil)
    }

    @Test func r341CorruptLookPrefsTakeTheDefault() throws {
        let corrupt: [Any] = ["classic", 42, Data([0xFF]), ["classic"], ["classic": "yes"], ["classic": ["x"]],
                              ["template": 7, "classic": true], ["template": "line", "theme": 3], ["classic": 1], ["classic": 0], ["classic": 1.0]]
        for value in corrupt {
            let d = try fresh()
            d.set(value, forKey: LabsLook.key)
            #expect(flags(d).isOn(.newBoard), "corrupt \(value): the default board")
            let m = model(d)
            #expect(!m.isClassic && m.template.id == .commuter && m.theme.id == .wayfinder && m.fallback == .savedUnavailable, "\(value)")
            #expect(d.object(forKey: LabsLook.key) != nil, "reading never removes what is stored")
        }
    }

    @Test func r341CorruptFlagListsAreIgnored() throws {
        for value: Any in ["newBoard", 42, ["x": 1], Data([0x00])] {
            let d = try fresh()
            d.set(value, forKey: "labs.flags")
            d.set(value, forKey: LabsFlags.offKey)
            let f = flags(d)
            #expect(f.isOn(.newBoard) && f.isOn(.newTrip), "corrupt \(value): the defaults")
            f.set(.newTrip, on: false)
            #expect(!flags(d).isOn(.newTrip), "a write over a corrupt list starts afresh")
        }
    }

    // MARK: R342 — an explicit Labs choice always wins over the default; nothing else is written

    @Test func r342ExplicitLabsOffIsKept() throws {
        let d = try fresh()
        flags(d).set(.newBoard, on: false)
        let relaunch = flags(d)
        #expect(!relaunch.isOn(.newBoard), "an explicit off survives the new default")
        #expect(d.stringArray(forKey: LabsFlags.offKey) == ["newBoard"])
        relaunch.set(.newBoard, on: true)
        #expect(flags(d).isOn(.newBoard) && d.stringArray(forKey: LabsFlags.offKey) == [])
        #expect(d.stringArray(forKey: "labs.flags") == ["newBoard"])
        // On, then off again, is off.
        flags(d).set(.newBoard, on: false)
        #expect(!flags(d).isOn(.newBoard) && d.stringArray(forKey: "labs.flags") == [])
    }

    @Test func r342ExplicitLabsOnIsKeptAndOnlyLabsKeysAreWritten() throws {
        let d = try fresh()
        d.set(["lat": 51.5, "lon": -0.1], forKey: Self.homeKey)
        flags(d).set(.newTrip, on: false)
        let before = d.dictionaryRepresentation()
        let m = model(d)
        m.choose(template: classic)
        m.choose(template: .line)
        m.choose(template: classic)
        m.choose(template: .commuter)
        #expect(!flags(d).isOn(.newTrip), "an explicit off survives a Classic round trip")
        let after = d.dictionaryRepresentation()
        let changed = Set(after.keys).filter { (after[$0] as? NSObject) != (before[$0] as? NSObject) }
        #expect(changed == [LabsLook.key], "the picker writes only labs.look.v1; changed: \(changed)")
        #expect((after[Self.homeKey] as? NSObject) == (before[Self.homeKey] as? NSObject), "Home/Work never touched")
        flags(d).set(.newBoard, on: false)
        let afterLabs = d.dictionaryRepresentation()
        let labsChanged = Set(afterLabs.keys).filter { (afterLabs[$0] as? NSObject) != (after[$0] as? NSObject) }
        #expect(labsChanged.contains(LabsFlags.offKey) && labsChanged.isSubset(of: ["labs.flags", LabsFlags.offKey]),
                "a Labs toggle writes only the Labs lists; changed: \(labsChanged)")
    }

    @Test func r342ABuild30OnListLeavesTheOtherFlagsOnTheirDefault() throws {
        // Build 30 saved only the flags turned on: an older "off" can't be told from never chosen, so it takes the default.
        let d = try fresh()
        d.set(["newTrip"], forKey: "labs.flags")
        let f = flags(d)
        #expect(f.isOn(.newTrip) && f.isOn(.newBoard))
        d.set(["newBoard"], forKey: "labs.flags")
        #expect(flags(d).isOn(.newBoard) && flags(d).isOn(.newTrip), "JB's build-30 list: Trip takes its default")
    }

    // MARK: R343 — Classic round trip: exactly build 30's screens; the saved pair kept for the way back

    @Test func r343ClassicRoundTrip() throws {
        let d = try fresh()
        d.set(["template": "line", "theme": "convoy", "density": "tight"], forKey: LabsLook.key)
        let m = model(d)
        m.choose(template: classic)
        #expect(m.isClassic && m.templateOptions.filter(\.isSelected).map(\.id) == [classic])
        #expect(m.themeOptions.isEmpty, "the theme list is hidden under Classic")
        #expect(m.summary == "Classic" && m.spokenSummary == "Classic" && m.fallbackLine == nil)
        let stored = try #require(d.dictionary(forKey: LabsLook.key))
        #expect(stored["classic"] as? Bool == true && stored["template"] as? String == "line" && stored["theme"] as? String == "convoy")
        #expect(stored["density"] as? String == "tight", "a later build's field is kept")
        #expect(LookPickerModel.savedSummary(catalogue: pinned, store: LabsLook(defaults: d)) == "Classic")
        // Next launch: the original screens everywhere; the pair still resolves for any new screen Labs turns on.
        let f = flags(d)
        for flag in LabsFlag.allCases { #expect(!f.isOn(flag), "Classic: \(flag) off") }
        #expect(launch(d).template.id == .line && launch(d).theme.id == .convoy)
        let reopened = model(d)
        #expect(reopened.isClassic && reopened.templateOptions.last?.isSelected == true)
        // A theme pick under Classic does nothing (the list is hidden).
        reopened.choose(theme: .wayfinder)
        #expect(reopened.isClassic && reopened.theme.id == .convoy)
        // Back to Line: the saved pair returns, `classic` is removed, the new board is the default again.
        reopened.choose(template: .line)
        #expect(!reopened.isClassic && reopened.theme.id == .convoy && reopened.summary == "Line · Convoy")
        #expect(d.dictionary(forKey: LabsLook.key) as? [String: String] == ["template": "line", "theme": "convoy", "density": "tight"])
        #expect(flags(d).isOn(.newBoard))
    }

    @Test func r343ClassicOverridesSavedFlagsAndLeavesThemStored() throws {
        // JB's phone: build 30 saved labs.flags = ["newBoard"]. Classic must show the original Board anyway (Opus review M1).
        let lists: [[String]] = [[], ["newBoard"], ["newTrip"], ["newBoard", "newTrip"]]
        for list in lists {
            let d = try fresh()
            d.set(["classic": true], forKey: LabsLook.key)
            d.set(list, forKey: "labs.flags")
            let f = flags(d)
            #expect(f.isClassicRun)
            for flag in LabsFlag.allCases { #expect(!f.isOn(flag), "Classic with saved \(list): \(flag) off") }
            #expect(d.stringArray(forKey: "labs.flags") == list, "the saved list is kept, not rewritten")
            // Only this run's -labs turns one on (QA), without writing anything.
            #expect(flags(d, args("-labs", "newTrip")).isOn(.newTrip) == true)
            // Leaving Classic brings the saved choices back.
            d.set(["template": "commuter", "theme": "wayfinder"], forKey: LabsLook.key)
            let back = flags(d)
            for flag in LabsFlag.allCases {
                #expect(back.isOn(flag) == (list.contains(flag.rawValue) || LabsFlag.defaultOn.contains(flag)), "back from Classic: \(flag)")
            }
        }
    }

    @Test func r343ClassicBoardForJBsPrefsAndTheFooter() throws {
        let d = try fresh()
        d.set(["newBoard"], forKey: "labs.flags")
        #expect(flags(d).isOn(.newBoard), "not Classic: his saved on stands")
        let m = model(d)
        m.choose(template: classic)
        #expect(!flags(d).isOn(.newBoard), "Classic: the original Board on the next launch")
        #expect(m.screensLine(flags: flags(d)) == "Classic uses the original look.")
        m.choose(template: .commuter)
        #expect(flags(d).isOn(.newBoard))
        let untouched = flags(try fresh())
        #expect(flags(d).isChosenOn(.newBoard) && untouched.isOn(.newBoard) && !untouched.isChosenOn(.newBoard),
                "isChosenOn tells a saved or -labs on from the default")
    }

    @Test func safeModeBootsTheOriginalScreensUnlessLabsSaysOtherwise() throws {
        let d = try fresh()
        #expect(!flags(d, args("-themeSafeMode")).isOn(.newBoard))
        flags(d).set(.newBoard, on: true)
        #expect(flags(d, args("-themeSafeMode")).isOn(.newBoard), "an explicit on still wins")
    }

    // MARK: R344 — registry-driven: Classic is last, once, never a template; unknown ids are safe

    @Test func r344ClassicIsLastAndOnceInEveryCatalogue() throws {
        #expect(!TemplateRegistry.all.contains { $0.id == classic }, "no registered template may take Classic's id")
        for catalogue in [pinned, LookCatalogue(includeQA: true), LookCatalogue(includeQA: false)] {
            let m = model(try fresh(), catalogue: catalogue)
            #expect(m.templateOptions.last?.id == classic)
            #expect(m.templateOptions.filter { $0.id == classic }.count == 1)
            #expect(m.templateOptions.dropLast().map(\.id) == catalogue.templates.map(\.id), "registry templates first, in order")
        }
        #expect(LabsFlag.defaultOn.isSubset(of: LabsFlag.built), "a journey is on by default only once it is built")
        for flag in LabsFlag.allCases {
            #expect(CopyKey(rawValue: "look.screen.\(flag.rawValue)") != nil, "\(flag) has a screen name for the footer")
        }
    }

    @Test func r344UnknownTemplateIDs() throws {
        for id in ["classic", "nope", ""] {
            let d = try fresh()
            d.set(["template": id], forKey: LabsLook.key)
            let m = model(d)
            #expect(!m.isClassic && m.template.id == .commuter && m.fallback == .savedUnavailable, "template \"\(id)\" is not Classic")
            #expect(flags(d).isOn(.newBoard))
        }
        let d = try fresh()
        let m = model(d)
        m.choose(template: TemplateID("nope"))
        #expect(!m.isClassic && m.template.id == .commuter && d.object(forKey: LabsLook.key) == nil)
    }

    // MARK: R345 — VoiceOver, the footer naming screens not themed yet, and the lock

    @Test func r345ClassicOptionWordsAndVoiceOver() throws {
        let m = model(try fresh())
        let option = try #require(m.templateOptions.last)
        #expect(option.name == "Classic" && option.detail == "The original screens")
        #expect(option.spoken == "Classic, template, the original screens")
        #expect(m.templateOptions.first { $0.id == .commuter }?.detail == nil)
        #expect(m.templateOptions.first { $0.id == .commuter }?.spoken == "Commuter, template")
    }

    @Test func r345FooterNamesTheScreensNotThemedYet() {
        let board: (LabsFlag) -> Bool = { $0 == .newBoard }
        #expect(LookPickerModel.screensLine(classic: false, isOn: board)
                == "Uses this look: Board. Not themed yet: Navigation, Trip, Near Me, Planner, Commute and Settings.")
        #expect(LookPickerModel.screensLine(classic: false, isOn: { $0 == .newBoard || $0 == .newTrip })
                == "Uses this look: Board and Trip. Not themed yet: Navigation, Near Me, Planner, Commute and Settings.")
        #expect(LookPickerModel.screensLine(classic: false, isOn: { $0 == .newPlanner }) == CopyKey.lookNewScreensOnly.text(),
                "a flag with no built journey themes nothing")
        #expect(LookPickerModel.screensLine(classic: true, isOn: { _ in false }) == "Classic uses the original look.")
        #expect(LookPickerModel.screensLine(classic: true, isOn: board) == "Classic uses the original look, except Board, turned on in Labs.")
    }

    @Test func r401PreviewCardDrawsAtANormalTextSize() {
        // Phone, 17 Oct: at JB's text size the Chassis accessible fallback left a blank band above the sample and broke
        // "Brighto/n". The card is a fixed-height sample, so it is drawn at a normal size whatever the rider's setting.
        #expect(!LookPreviewSample.dynamicTypeSize.isAccessibilitySize)
        let source = (try? SourceTree.read("LookSettingsPage.swift")) ?? ""
        #expect(source.contains(".dynamicTypeSize(LookPreviewSample.dynamicTypeSize)"), "the preview card applies it")
    }

    @Test func r345FooterReadsTheNextLaunch() throws {
        let d = try fresh()
        let f = flags(d)
        let m = model(d)
        // Change 237: New Commute is on by default too; N9: and Near Me.
        #expect(m.screensLine(flags: f).hasPrefix("Uses this look: Board, Trip, Near Me and Commute."))
        m.choose(template: classic)
        #expect(m.screensLine(flags: f) == "Classic uses the original look.", "Classic turns the default off at the next launch")
        f.set(.newBoard, on: true)
        #expect(m.screensLine(flags: f) == "Classic uses the original look.", "Classic wins over a saved on")
    }

    @Test func r345LockedClassicPicksAreNoOps() throws {
        let d = try fresh()
        d.set(["template": "line", "theme": "convoy"], forKey: LabsLook.key)
        let m = model(d)
        m.choose(template: classic, locked: true)
        #expect(!m.isClassic && d.dictionary(forKey: LabsLook.key) as? [String: String] == ["template": "line", "theme": "convoy"])
        m.choose(template: classic)
        m.choose(template: .commuter, locked: true)
        #expect(m.isClassic && m.template.id == .line, "locked, leaving Classic does nothing too")
    }
}
