import Foundation
import Testing
import SourceTreeSupport  // R-INT: v4 read ../LondonCommuter/X by path; LC Next finds X by name
@testable import Domain

// KS (J22 retest #2 on 2eba97af, 22 Oct): colour-role fixes on the Settings pages. Failure modes, each with a test:
//   H-1 the hub drew Night's white row titles on the SYSTEM's light grouped ground (a Night page on a light phone);
//   L-1 the Appearance preview caption took the system's secondary, dark grey on Night's black page (drawn test in
//       SkinsOnlySnapshotTests/AppearanceCaptionKSTests);
//   L-2 the saved-route detail's two buttons took the palette accent, Monochrome's pale grey on Day (1.4:1), and Night left light
//       strips at the page edges;
//   6   `-qaColorScheme light|dark` forces the system scheme at launch (QA only).

@Suite("KS L-2: an accent-coloured control reads on its page")
struct ReadableAccentKSTests {
    @Test func monochromeAccentOnDayIsReplacedByTheInk() throws {
        let hex = ReadableAccent.hex(accent: "#C9C9C1", surface: "#EDF1F4", ink: "#14171C")
        #expect(hex == "#14171C")
        #expect(try #require(SwitchTint.contrast(hex, "#EDF1F4")) >= ReadableAccent.minContrast)
    }

    @Test func aStrongAccentIsKept() {
        #expect(ReadableAccent.hex(accent: "#1B6B3A", surface: "#EDF1F4", ink: "#14171C") == "#1B6B3A")
        #expect(ReadableAccent.hex(accent: "#FF9A4D", surface: "#000000", ink: "#FFFFFF") == "#FF9A4D")
    }

    @Test func monochromeOnNightIsKept() {
        #expect(ReadableAccent.hex(accent: "#C9C9C1", surface: "#1C1C1E", ink: "#F5F1E8") == "#C9C9C1")
    }

    @Test func classicOrangeOnDayIsReplacedWhenItIsUnderTheMinimum() throws {
        // #FF6A00 on #EDF1F4 is about 2.6:1: under 4.5, so the ink.
        let hex = ReadableAccent.hex(accent: "#FF6A00", surface: "#EDF1F4", ink: "#14171C")
        #expect(hex == "#14171C")
    }

    @Test func aBadHexNeverReturnsAColourThatMayBeInvisible() {
        #expect(ReadableAccent.hex(accent: "grey", surface: "#EDF1F4", ink: "#14171C") == "#14171C")
        #expect(ReadableAccent.hex(accent: "#C9C9C1", surface: "page", ink: "#14171C") == "#14171C")
        #expect(ReadableAccent.hex(accent: "", surface: "", ink: "#14171C") == "#14171C")
    }
}

@Suite("KS item 6: -qaColorScheme forces the system scheme")
struct DebugLaunchQAColorSchemeKSTests {
    private func launch(_ value: String) -> DebugLaunch { DebugLaunch(arguments: ["app", "-qaColorScheme", value]) }

    @Test func theNameIsInTheCatalogue() {
        #expect(DebugLaunch.Name(rawValue: "qaColorScheme") == .qaColorScheme)
    }

    @Test func lightAndDarkParse() {
        #expect(launch("light").qaColorScheme == .light)
        #expect(launch("dark").qaColorScheme == .dark)
    }

    @Test func valuesAreReadWithoutCaseAndTrimmed() {
        #expect(launch("DARK").qaColorScheme == .dark)
        #expect(launch(" Light ").qaColorScheme == .light)
    }

    @Test func anInvalidOrMissingValueIsIgnored() {
        #expect(launch("auto").qaColorScheme == nil)
        #expect(launch("").qaColorScheme == nil)
        #expect(DebugLaunch(arguments: ["app", "-qaColorScheme"]).qaColorScheme == nil)
        #expect(DebugLaunch(arguments: ["app"]).qaColorScheme == nil)
    }

    @Test func itIsAQASessionSoItsWritesGoToScratch() {
        #expect(launch("dark").isQASession)
    }
}

@Suite("KS: the Settings hub, Appearance caption and saved-route detail take the page's colour roles (source)")
struct SettingsNightRolesWiringKSTests {
    private func source(_ name: String) throws -> String {
        return try SourceTree.read(name)  // finds a v4 file the port split, too
    }

    private func count(_ needle: String, in s: String) -> Int { s.components(separatedBy: needle).count - 1 }

    // H-1: hub, Night forced, system light.
    @Test func theHubPaintsThePageGroundAndRowsInTheChosenLook() throws {
        let s = try source("SettingsHubView.swift")
        #expect(s.contains(".scrollContentBackground(.hidden)"), "the system's grouped ground is not shown behind Night's ink")
        #expect(s.contains(".background(tokens.background.ignoresSafeArea())"), "the page's own ground")
        #expect(count(".listRowBackground(tokens.surface)", in: s) >= 5, "every section's rows sit on the page's surface")
    }

    @Test func theHubTakesTheBarAndSystemColoursFromThePageScheme() throws {
        let s = try source("SettingsHubView.swift")
        #expect(s.contains(".settingsNavBar("), "the bar follows the ground the hub paints")
        #expect(s.contains("ThemeManager.chromeScheme("), "the scheme comes from the live look (Classic: Core's rule)")
        #expect(s.contains(".environment(\\.colorScheme, pageScheme)"), "chevrons, toggles and headers follow it too")
    }

    @Test func theHubSectionHeadersUseThePageSecondaryText() throws {
        let s = try source("SettingsHubView.swift")
        #expect(count(".foregroundColor(tokens.muted)", in: s) >= 4, "section headers are the page's secondary role, not the system's")
    }

    // L-1
    @Test func theAppearancePageHandsThePreviewItsSecondaryTextRole() throws {
        let s = try source("SettingsPages.swift")
        // R-INT (10 Dec): v4's singleton read became the composition-set AppAmbient value (T6); same intent, new wiring.
        #expect(s.contains("AppearanceLookPreview(look: AppAmbient.liveLook.look, captionColor: tokens.muted)"))
        #expect(try source("LondonCommuterScene.swift").contains("AppAmbient.liveLook = LiveLook.shared"))
    }

    // L-2
    @Test func theSavedRouteDetailUsesAReadableAccentAndPaintsTheWholePage() throws {
        let s = try source("SavedRoutesListView.swift")
        let detail = try #require(s.range(of: "struct SavedRouteDetailView"))
        let body = String(s[detail.lowerBound...])
        #expect(body.contains("ReadableAccent.hex("), "the two buttons never take a pale accent")
        #expect(!body.contains(".foregroundColor(style.tokens.accent)"), "no raw accent on the buttons")
        #expect(body.contains("ZStack"), "the ground is its own full-size layer, not the scroll view's background")
        #expect(body.contains(".frame(maxWidth: .infinity"), "the content fills the width")
    }

    // Item 6
    @Test func theAppRootAppliesTheForcedSchemeInDebugOnly() throws {
        let s = try source("LondonCommuterApp.swift")
        let at = try #require(s.range(of: "qaColorScheme"))
        let before = String(s[..<at.lowerBound])
        let lastIf = try #require(before.range(of: "#if DEBUG", options: .backwards))
        #expect(!before[lastIf.lowerBound...].contains("#endif"), "inside #if DEBUG")
        #expect(s.contains(".preferredColorScheme("))
    }
}

// KL7c (Change 295 review P2-2): the app target draws through `LiveLook`, never a look copied at build time. A stored look
// in a view (`@State var look = LiveLook.shared.look` + `.look(look)`) would compile and bring back the J26 D1 defect
// (a Look change that waits for the next launch), so the wiring is pinned in source.
@Suite("KL7c: the app target draws the live look (source)")
struct LiveLookWiringKL7cTests {
    private func source(_ name: String) throws -> String {
        return try SourceTree.read(name)  // finds a v4 file the port split, too
    }

    private func count(_ needle: String, in s: String) -> Int { s.components(separatedBy: needle).count - 1 }

    @Test func theTabHostsAndTheOverlayDrawThroughTheLiveLook() throws {
        // R-INT (10 Dec): v4's `.liveLook()` read LiveLook.shared itself; LC Next hands it in (`.liveLook(AppAmbient.liveLook)`),
        // and the composition root sets AppAmbient.liveLook to the same LiveLook.shared the overlay's trip root draws in.
        #expect(count(".liveLook(AppAmbient.liveLook)", in: try source("ContentView.swift")) == 8,
                "board tab, Find sheet, Near me, Planner, Settings, custom legs, smart start and weather")
        #expect(count(".liveLook(AppAmbient.liveLook)", in: try source("CommuteTab.swift")) == 1, "the Commute tab")
        let app = try source("LondonCommuterApp.swift")
        #expect(app.contains("TripRoot.wired(services: AppServices.app, live: .shared, launch:"))
        #expect(app.contains("AppAmbient.liveLook = LiveLook.shared"))
    }

    @Test func noAppViewHoldsACopyOfTheLook() throws {
        for name in ["ContentView.swift", "CommuteTab.swift", "LondonCommuterApp.swift", "SettingsPages.swift", "SettingsHubView.swift"] {
            let s = try source(name)
            #expect(!s.contains("AppLook.launch"), "\(name): the launch-time look is gone")
            #expect(!s.contains("@State private var look = LiveLook"), "\(name): a stored look would not redraw")
            #expect(!s.contains("= LiveLook.shared.look\n"), "\(name): read the live look in the body, do not keep a copy")
        }
    }
}
