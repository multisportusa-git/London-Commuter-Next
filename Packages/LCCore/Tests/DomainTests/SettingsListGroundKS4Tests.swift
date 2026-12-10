import Foundation
import Testing
import SourceTreeSupport  // R-INT: v4 read ../LondonCommuter/X by path; LC Next finds X by name
@testable import Domain

// KS4 (J24 phone retest on 4e7f3a5b, 22 Oct): two Settings screens still took the SYSTEM scheme, not the Appearance setting.
// Failure modes, each with a test:
//   F2 the Look page (a Form) painted the system's grouped ground and colours: white/lavender in Night on a light phone, black
//      in Day on a dark phone;
//   F1 the My saved routes List painted the system's row ground under the look's ink: dark rows with dark text in Day on a
//      dark phone, white rows with near-invisible light text in Night on a light phone;
//   sweep: the Stations tab's saved-stations List (MyStationsView) had the same leak and gets the same fix.
// The scheme rule itself (Core) is pinned too; the wiring is checked in the source, as for KS (the pages are app-target views).

@Suite("KS4: the page's scheme comes from Appearance, not the phone")
struct SettingsListSchemeKS4Tests {
    @Test func dayOnADarkPhoneIsLight() {
        #expect(SettingsChromeScheme.resolve(themeRaw: "day", systemIsDark: true) == .light)
    }

    @Test func nightOnALightPhoneIsDark() {
        #expect(SettingsChromeScheme.resolve(themeRaw: "night", systemIsDark: false) == .dark)
        #expect(SettingsChromeScheme.resolve(themeRaw: "highContrast", systemIsDark: false) == .dark)
    }

    @Test func autoFollowsThePhone() {
        #expect(SettingsChromeScheme.resolve(themeRaw: "auto", systemIsDark: true) == .dark)
        #expect(SettingsChromeScheme.resolve(themeRaw: "auto", systemIsDark: false) == .light)
        #expect(SettingsChromeScheme.resolve(themeRaw: nil, systemIsDark: true) == .dark)
    }
}

@Suite("KS4: the Look page, the saved-routes list and the saved-stations list paint the look's ground (source)")
struct SettingsListGroundWiringKS4Tests {
    private func source(_ name: String) throws -> String {
        return try SourceTree.read(name)  // finds a v4 file the port split, too
    }

    // The one modifier every list page uses.
    @Test func theSharedModifierHidesTheSystemGroundAndTakesThePageScheme() throws {
        // It lives beside the hub, not in SettingsPages.swift, whose title/bar pairing is counted (KR7 N6).
        let s = try source("SettingsHubView.swift")
        let at = try #require(s.range(of: "func settingsListGround("), "one shared modifier")
        let body = String(s[at.lowerBound...])
        #expect(body.contains(".scrollContentBackground(.hidden)"), "the system's list ground is not shown")
        #expect(body.contains("ThemeManager.chromeScheme("), "the scheme comes from the live look (Classic: Core's rule)")
        #expect(body.contains(".environment(\\.colorScheme,"), "the system's own colours inside the list take the page scheme")
        #expect(body.contains(".settingsNavBar("), "the bar follows the ground")
    }

    // F2
    @Test func theLookPageIsWrappedInTheSharedModifier() throws {
        let s = try source("SettingsHubView.swift")
        let lines = s.components(separatedBy: "\n")
        let at = try #require(lines.firstIndex { $0.contains("LookSettingsPage(") })
        // R-INT (10 Dec): the port wraps the call's arguments over more lines; the modifier still closes the same call.
        let call = lines[at...].prefix(4).joined(separator: "\n")
        #expect(call.contains(".settingsListGround("), "the Look page paints the look's ground and scheme")
    }

    // F1
    @Test func theSavedRoutesListPaintsItsRowsAndGroundInTheLook() throws {
        let s = try source("SavedRoutesListView.swift")
        let end = try #require(s.range(of: "struct SavedRouteDetailView"))
        let list = String(s[..<end.lowerBound])
        #expect(list.contains(".settingsListGround("), "ground, separators and scheme from the shared modifier")
        #expect(list.contains(".listRowBackground(style.tokens.surface)"), "rows sit on the look's surface")
    }

    // Sweep
    @Test func theSavedStationsListPaintsItsRowsAndGroundInTheLook() throws {
        let s = try source("StationSearchView.swift")
        let at = try #require(s.range(of: "struct MyStationsView"))
        let body = String(s[at.lowerBound...])
        #expect(body.contains(".settingsListGround("), "ground, separators and scheme from the shared modifier")
        #expect(body.contains(".listRowBackground(tokens.surface)"), "rows sit on the look's surface")
    }
}
