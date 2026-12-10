import Application
@testable import Domain
import Foundation
import Testing
import SourceTreeSupport  // R-INT: v4 read ../LondonCommuter/X by path; LC Next finds X by name

// Change 249, K2 (L0 register): the legacy board's hero said "20:30 to West Ham · EB" over "Jubilee · Eastbound · Platform 4":
// the platform's official sign twice, once abbreviated as if the app had worked it out. CLAUDE.md: official signage is shown
// ALONE, in regular type; the worked-out bound only when there is no sign. The hero's two lines come from one place.

@Suite("Hero shows the signage once (K2)")
struct HeroSignageOnceK2Tests {
    private func departure(direction: String) -> Departure {
        Departure(line: "Jubilee", mode: "tube", platform: "4", direction: direction, destination: "West Ham Underground Station",
                  expectedAt: "2026-10-18T19:30:00Z", scheduledAt: "2026-10-18T19:30:00Z", secondsToArrive: 0, operatorName: nil, status: nil)
    }

    @Test("a signed row: the destination is bare, the sign word is said once, in full")
    func signedOnce() {
        let t = departure(direction: "Eastbound").heroText(clock: "20:30", platform: "4")
        #expect(t.title == "20:30 to West Ham")
        #expect(t.detail == "Jubilee · Eastbound · Platform 4")
        #expect(!t.title.contains("EB") && !t.title.contains("·"))
    }

    @Test("VoiceOver says the sign once, as signed")
    func spokenAsSigned() {
        let t = departure(direction: "Eastbound").heroText(clock: "20:30", platform: "4")
        #expect(t.spokenDirection == "Eastbound, as signed")
    }

    @Test("no sign: no direction in either line (the app never invents one here)")
    func unsigned() {
        let t = departure(direction: "").heroText(clock: "20:30", platform: "4")
        #expect(t.title == "20:30 to West Ham" && t.detail == "Jubilee · Platform 4" && t.spokenDirection == nil)
    }

    @Test("every sign word, every mode: never the abbreviation beside the full word", arguments: ["Northbound", "Southbound", "Eastbound", "Westbound", "Inner Rail", "Clockwise"])
    func neverBoth(sign: String) {
        for mode in ["tube", "dlr", "tram", "overground", "national-rail"] {
            var d = departure(direction: sign)
            d = Departure(line: d.line, mode: mode, platform: "2", direction: sign, destination: "Bank Station", expectedAt: d.expectedAt,
                          scheduledAt: d.scheduledAt, secondsToArrive: 0, operatorName: nil, status: nil)
            let t = d.heroText(clock: "09:00", platform: "2")
            #expect(t.detail.contains(sign) && !t.title.contains(d.directionAbbreviation), "\(mode) \(sign)")
        }
    }

    @Test("VoiceOver reads the whole detail line with the sign said as signed")
    func spokenDetailCarriesTheSign() {
        let t = departure(direction: "Eastbound").heroText(clock: "20:30", platform: "4")
        #expect(t.spokenDetail == "Jubilee, Eastbound, as signed, Platform 4")
        let unsigned = departure(direction: "").heroText(clock: "20:30", platform: "4")
        #expect(unsigned.spokenDetail == "Jubilee, Platform 4")
    }

    // The struct is not enough: the hero's detail Text sits under .accessibilityElement(children: .combine), so VoiceOver
    // read the visible words and dropped "as signed" until the view carried the spoken form (review of PR 340).
    @Test("the hero's detail line is labelled with the spoken detail")
    func heroViewUsesTheSpokenDetail() throws {
        let view = try SourceTree.url("LeaveByBoardView.swift")
        let source = try String(contentsOf: view, encoding: .utf8)
        #expect(source.contains(".accessibilityLabel(heroText.spokenDetail)"))
    }
}
