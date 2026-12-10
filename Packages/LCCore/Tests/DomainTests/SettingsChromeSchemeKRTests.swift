import Foundation
import Testing
import SourceTreeSupport  // R-INT: v4 read ../LondonCommuter/X by path; LC Next finds X by name
@testable import Domain

// KR7, P2-A-1 (J16, 21 Oct): Night drew the Appearance page's nav title and back chevron dark-on-black (the bar followed the
// system scheme, the page painted the theme's ground). Failure modes, each with a test:
//  - N1 Night on a light phone: bar dark   - N2 High Contrast on a light phone: bar dark   - N3 Day on a dark phone: bar light
//  - N4 Auto follows the phone, both ways  - N5 unknown / missing stored value follows the phone (never a trap)
//  - N6 every Settings page, the hub and My saved routes ask Core (source)

@Suite("KR7 P2-A-1: Settings nav bar scheme")
struct SettingsChromeSchemeKRTests {
    @Test("N1 Night is dark even on a light phone") func night() {
        #expect(SettingsChromeScheme.resolve(themeRaw: "night", systemIsDark: false) == .dark)
        #expect(SettingsChromeScheme.resolve(themeRaw: "night", systemIsDark: true) == .dark)
    }

    @Test("N2 High Contrast is dark on either phone") func highContrast() {
        #expect(SettingsChromeScheme.resolve(themeRaw: "highContrast", systemIsDark: false) == .dark)
        #expect(SettingsChromeScheme.resolve(themeRaw: "highContrast", systemIsDark: true) == .dark)
    }

    @Test("N3 Day is light even on a dark phone") func day() {
        #expect(SettingsChromeScheme.resolve(themeRaw: "day", systemIsDark: true) == .light)
        #expect(SettingsChromeScheme.resolve(themeRaw: "day", systemIsDark: false) == .light)
    }

    @Test("N4 Auto follows the phone") func auto() {
        #expect(SettingsChromeScheme.resolve(themeRaw: "auto", systemIsDark: true) == .dark)
        #expect(SettingsChromeScheme.resolve(themeRaw: "auto", systemIsDark: false) == .light)
    }

    @Test("N5 unknown or missing follows the phone") func unknown() {
        for raw in [nil, "", "sepia", "NIGHT "] as [String?] {
            #expect(SettingsChromeScheme.resolve(themeRaw: raw, systemIsDark: true) == .dark)
            #expect(SettingsChromeScheme.resolve(themeRaw: raw, systemIsDark: false) == .light)
        }
    }
}

@Suite("KR7 P2-A-1: Settings pages set the bar scheme (source)")
struct SettingsChromeWiringKRTests {
    private func source(_ name: String) throws -> String {
        return try SourceTree.read(name)  // finds a v4 file the port split, too
    }

    private func count(_ needle: String, in s: String) -> Int { s.components(separatedBy: needle).count - 1 }

    @Test("N6 every page title in SettingsPages is paired with the bar modifier") func pages() throws {
        let s = try source("SettingsPages.swift")
        #expect(count(".navigationTitle(", in: s) >= 6)
        #expect(count(".settingsNavBar(", in: s) == count(".navigationTitle(", in: s), "each page sets the bar scheme")
        #expect(s.contains("ThemeManager.chromeScheme("), "the modifier takes the page scheme from the live look (Classic: Core's rule)")
    }

    @Test("N6 My saved routes list and its detail page both set it") func savedRoutes() throws {
        // The detail page has no .navigationTitle, so the title count above cannot see it (REVIEW-439 P1).
        let s = try source("SavedRoutesListView.swift")
        #expect(count(".settingsNavBar(", in: s) >= 2, "list and SavedRouteDetailView")
        let detail = try #require(s.range(of: "struct SavedRouteDetailView"))
        #expect(s[detail.lowerBound...].contains(".settingsNavBar("), "the pushed detail page paints the theme ground")
    }

    @Test("N7 (KS H-1) the hub paints the page's own ground, so its bar follows that ground like every page") func hub() throws {
        // KR8 had left the hub on the system grouped ground, so Night's white row titles sat on a light list on a light phone
        // (J22 H-1). The hub now paints the look's ground and rows (SettingsNightRolesWiringKSTests), so it sets its bar too.
        let s = try source("SettingsHubView.swift")
        #expect(s.contains(".settingsNavBar("), "the themed bar over the themed list")
        #expect(!s.contains("system grouped ground"), "the old reason is gone")
    }
}
