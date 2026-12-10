import CoreGraphics
import Foundation
import SwiftUI
import Testing
import TestSupport
@testable import TemplateTraveler

// K83C (JB's phone QA M0-P9 of Traveler x Grid, build 54). Each failure mode has a test; each failed before its fix.
//  - S-1 (M0-P9-S-1): Settings > Boards > Board style does nothing on the new Board (the look owns it): the control is greyed
//    with its reason, like the Palette on a theme that keeps its own colours, never a live-looking choice that changes nothing.
//  - T-1 (M0-P9-T-1): on the collapsed Traveler trip sheet the End trip button sat half visible at the screen's bottom edge, in the
//    home-indicator zone, where taps do not arrive: scrolled to its end the sheet now keeps the zone clear below its last control
//    (the rider scrolls the cut-off button up, whole and tappable).
//  - S-3 (M0-P9-S-3): a QA launch that reorders the tab bar wrote the rider's real prefs: the three readers of `tabbar.order`
//    take the QA scratch store (`AppDefaults.current`) like every other setting.

@Suite("K83C S-1: Board style is greyed, with its reason, where the look draws the board")
struct K83CBoardStyleLockTests {
    private func source(_ name: String) throws -> String {
        try SourceTree.read(name)
    }

    @Test func theSectionTakesALockedNoteAndIsDisabledDimmedAndExplained() throws {
        let sections = try source("SettingsSections.swift")
        let at = try #require(sections.range(of: "struct SettingsBoardStyleSection"))
        let end = try #require(sections.range(of: "struct SettingsAppBoardOnlyNote"))
        let body = String(sections[at.lowerBound..<end.lowerBound])
        #expect(body.contains("var lockedNote: String?"), "the page passes the reason")
        #expect(body.contains(".disabled(lockedNote != nil)") && body.contains(".opacity("), "not tappable and visibly dimmed")
        #expect(body.contains("tokens.muted") && body.contains("Text(lockedNote)"), "the reason, in the secondary text role")
        #expect(body.contains(".accessibilityHint("), "VoiceOver says why")
    }

    @Test func theBoardsPageLocksItWhereTheNewBoardIsOn() throws {
        let pages = try source("SettingsPages.swift")
        // R-INT (10 Dec): v4's singleton read became the composition-set AppAmbient value (T6); same intent, new wiring.
        #expect(try SourceTree.read("LondonCommuterScene.swift").contains("AppAmbient.labs = LabsFlags.shared"))
        #expect(pages.contains("SettingsBoardStyleSection(tokens: tokens, lockedNote: AppAmbient.labs.isOn(.newBoard) ?"),
                "locked exactly while the new Board is the one drawn (Classic keeps its four styles)")
    }
}

@Suite("K83C T-1: the Traveler sheet's end clears the home-indicator zone")
struct K83CTravelerSheetLayoutTests {
    @Test func theSheetEndsAboveTheHomeIndicatorZone() {
        #expect(TravelerSheetHost.bottomClearance >= 34, "the home indicator's inset: controls at the end of the scroll are tappable")
    }

    @Test func theHostUsesBoth() throws {
        let s = try SourceTree.read("TemplateTraveler/TravelerSheetHost.swift")
        #expect(s.contains("TravelerSheetHost.bottomClearance"), "the sheet pads its end with the clearance")
    }
}

@Suite("K83C S-3: the tab bar's order is a QA-scratch pref, not the rider's")
struct K83CTabBarOrderStoreTests {
    @Test func everyReaderOfTheOrderUsesTheScratchStore() throws {
        // R-INT (10 Dec): v4's three `@AppStorage(TabBarItem.storageKey, store: AppDefaults.current)` became one shared
        // AppPrefs (T6), which keeps the order in its `app` store; the composition root hands it AppDefaults.current.
        var uses = 0
        for name in ["ContentView.swift", "LandingPage.swift"] {
            let s = try SourceTree.read(name)
            #expect(!s.contains("@AppStorage(TabBarItem.storageKey"), "\(name) reads the order itself")
            uses += s.split(separator: "\n").filter { $0.contains("prefs.tabOrder") }.count   // one line per reader (get/set on one line)
        }
        #expect(uses == 3, "ContentView, the landing tab bar and Button bar order are the readers")
        let prefs = try SourceTree.read("AppPrefs.swift")
        #expect(prefs.contains("didSet { app.set(tabOrder, forKey: TabBarItem.storageKey) }") && prefs.contains("app.string(forKey: TabBarItem.storageKey)"),
                "the order is read and written on the app store only")
        #expect(try SourceTree.read("LondonCommuterScene.swift").contains("prefs = AppPrefs(app: AppDefaults.current, standard: standard)"),
                "the app store is the QA scratch copy in a QA run")
    }
}
