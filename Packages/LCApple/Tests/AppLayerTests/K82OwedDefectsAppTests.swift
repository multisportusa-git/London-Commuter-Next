@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// K82A (device, build 53, Commuter x Obsidian). App-target wiring is checked on the source (the repo's #filePath rule).
//  - D1 the Route legs sheet (opened from Settings' route card and from the Commute direction dialog) drew its nav title black
//    on black: a sheet is its own presentation and needs the live look like the Planner and Find sheets.
//  - D2 the Weather cover overprinted "Done" on the temperature: Done sits in its own bar above the page, in the look.
//  - D3 Settings (hub, Maps, About & Data, Button bar order) drew a light page on a dark look: they take the live look's colours.
//  - D5 the legacy Commute hero said "Too tight" for a bus the rider was already on: while riding it says so instead.
//  - D6 Near Me labels name only the modes left on.
//  - D7 the Ansight enrolment row exists only in DEBUG builds (Release archives carry none of it).

private func app(_ file: String) throws -> String {
    try SourceTree.read(file)
}

@Suite("K82A: owed defects")
@MainActor
struct OwedDefectsK82Tests {
    @Test("D1: every sheet that hosts the Route legs editor is drawn in the live look")
    func legsSheetsAreLive() throws {
        for (file, anchor) in [("SettingsComponents.swift", "CommuteRouteEditor(trip: nil,"), ("ContentView.swift", "private var customLegsSheet")] {
            let src = try app(file)
            let tail = src.components(separatedBy: anchor)[1]
            let block = file == "SettingsComponents.swift" ? tail.components(separatedBy: "private var card")[0] : tail.components(separatedBy: "private var weatherCover")[0]
            #expect(block.contains("liveLookUnlessClassic()"), "\(file): the legs sheet is not in the live look")
        }
    }

    @Test("D2: Done is in its own bar, not stacked over the page")
    func weatherDone() throws {
        let src = try app("ContentView.swift")
        let cover = src.components(separatedBy: "private var weatherCover")[1].components(separatedBy: "/// Q5")[0]
        #expect(!cover.contains("ZStack"), "Done must not overlay the temperature")
        #expect(cover.contains("VStack") && cover.contains("liveLookUnlessClassic()"))
    }

    @Test("D3: the Settings hub and pages take the live look's colours and chrome")
    func settingsFollowLook() throws {
        for file in ["SettingsHubView.swift", "SettingsPages.swift", "SettingsView.swift"] {
            let src = try app(file)
            #expect(!src.contains("ThemeManager.tokens("), "\(file) still draws with the legacy palette")
            #expect(!src.contains("SettingsChromeScheme.resolve(themeRaw: settings"), "\(file) still derives its chrome from the legacy theme")
        }
        let content = try app("ContentView.swift")
        let tab = content.components(separatedBy: "private var settingsTab")[1].components(separatedBy: "/// Gear-icon")[0]
        #expect(tab.contains("liveLookUnlessClassic()"))
        #expect(!(try app("SettingsPages.swift")).contains("settingsNavBar(theme:"))
    }

    @Test("D5: the legacy Commute hero says on board while the rider rides, never 'Too tight' for a bus they are on")
    func heroWhileRiding() throws {
        let src = try app("LeaveByBoardView.swift")
        #expect(src.contains("tripRoot?.isRiding == true"))
    }

    @Test("D6: Near Me labels are made from the modes left on")
    func nearMeLabels() throws {
        let src = try SourceTree.read("NearMeModelBuilder.swift")
        #expect(src.contains("ModeSelection.visibleModes("))
    }

    @Test("D5: boarding or ending a ride rebuilds the Commute tab at once, not at the next poll")
    func ridingChangeRebuilds() throws {
        let src = try app("CommuteView.swift")
        #expect(src.contains(".onChange(of: root?.isRiding)") || src.contains(".onChange(of: tripRoot?.isRiding)"), "CommuteView must re-evaluate when isRiding flips")
        var riding = false
        var reads = 0
        let inputs = CommuteStoreInputs(saved: { CommuteSaved() }, isRiding: { reads += 1; return riding })
        let now = Date()
        let store = CommuteTabStore(provider: CommuteFakeProvider(journey: { _ in .fresh([], asOf: now) }, arrivals: { _ in .fresh([], asOf: now) }),
                                    inputs: inputs, now: { now }, deadlines: GCDDeadlineScheduler(), planDeadline: .seconds(1800), qaPlanFailures: 0)
        let before = reads
        riding = true
        store.inputsChanged()
        #expect(reads > before, "inputsChanged re-reads isRiding when the rider boards")
    }

    @Test("D7: the Ansight enrolment row only exists in DEBUG builds",
          .disabled("J20: Ansight dev SDK and its Settings row (DEBUG) not carried unless JB says (P3 J20, P6 C3)"))
    func ansightDebugOnly() throws {
        let view = try app("SettingsView.swift")
        let def = view.components(separatedBy: "struct DeveloperAnsightSection")[0]
        #expect(def.components(separatedBy: "#if DEBUG").count > def.components(separatedBy: "#endif").count,
                "DeveloperAnsightSection must be defined inside #if DEBUG")
        // every use is inside #if DEBUG too
        for file in ["SettingsView.swift", "SettingsPages.swift"] {
            let lines = try app(file).components(separatedBy: "\n")
            var depth = 0
            for line in lines {
                let t = line.trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("#if DEBUG") { depth += 1 } else if t.hasPrefix("#if") { depth += 1 } else if t.hasPrefix("#endif") { depth -= 1 }
                if t.hasPrefix("DeveloperAnsightSection()") { #expect(depth > 0, "\(file): unguarded DeveloperAnsightSection()") }
            }
        }
    }
}
