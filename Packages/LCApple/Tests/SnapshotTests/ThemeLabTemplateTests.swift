@testable import TestSupport
@testable import Domain
@testable import Presentation
@testable import Application
@testable import LookFeature
@testable import Composition
import CommuterThemes
import Foundation
import SwiftUI
import Testing

// Theme Lab's template axis (brief section 3 item 6, ADR-024 point 5): slot x fixture x variant x template x theme,
// one `screen-*` PNG per template and screen, completeness.json per template with each screen's slots by name.

@Suite("Theme Lab: template axis")
@MainActor
struct ThemeLabTemplateTests {
    /// A template that drops the board slot from the board screen: its completeness must say so.
    static let dropsBoard = Template(id: TemplateID("probe"), board: ScreenTemplate(screen: { _, _, s in
        AnyView(VStack { s.boardHeader; s.boardFooter })
    }))

    @Test func theSkinsNumbersAreUnchangedAndEachTemplateHasItsOwnReport() throws {
        let fm = FileManager.default
        let both = fm.temporaryDirectory.appendingPathComponent("ThemeLabT2-\(UUID())")
        defer { try? fm.removeItem(at: both) }
        let now = GoldenRender.now
        // `a`: skins-only's report from the shared export (skins-only + Line + Traveler, same clock). `b` is run here, with the
        // probe as its other template, so the comparison below is two real skins-only renders with different companions.
        let a = try SharedThemeLabExport.skinsLineAndTraveler().root
        let b = try ThemeLabExport.run(into: both, templates: [.skinsOnly, Self.dropsBoard], now: now)

        // skins-only's report (the root completeness.json) is the same whichever other templates are exported.
        #expect(a.template == "skins-only" && b.template == "skins-only")
        #expect(a.required == b.required && a.drawn == b.drawn && a.percent == 100 && a.complete)
        #expect(a.tripRequired == b.tripRequired && a.tripDrawn == b.tripDrawn && a.tripComplete)
        #expect(a.results == b.results && a.tripResults == b.tripResults)

        // Each slot of each screen, by name.
        let f05 = try #require(a.slotsPresent["wayfinder"]?["F05"]?["screen-board"])
        #expect(f05.contains("slot:boardHeader") && f05.contains("slot:board") && f05.contains("slot:boardFooter"))
        #expect(a.slotsPresent["wireframe"]?["trip-onBoard"]?["screen-trip"]?.contains("slot:tripNow") == true)
        #expect(a.slotsPresent["wayfinder"]?["F05"]?["screen-find"]?.contains("slot:stationList") == true)

        // The probe template: its own folder and report; the dropped slot is a missing screen.
        #expect(b.templates == ["skins-only": "completeness.json", "probe": "template-probe/completeness.json"])
        let probeURL = both.appendingPathComponent("template-probe/completeness.json")
        let probe = try JSONDecoder().decode(ThemeLabExport.Report.self, from: Data(contentsOf: probeURL))
        #expect(probe.template == "probe")
        // F05's board builds tabs, filters, the board and messages too; the probe drew only header and footer.
        #expect(probe.results["wayfinder"]?["F05"]?["screen-board"] == "missing slot: boardTabs, boardFilters, board, boardMessages")
        #expect(probe.results["wayfinder"]?["F05"]?["screen-find"] == "drawn", "a screen with no renderer is the default arrangement")
        #expect(!probe.complete && probe.drawn < probe.required)
        #expect(fm.fileExists(atPath: both.appendingPathComponent("template-probe/wayfinder/F05/screen-board.png").path))
        // skins-only keeps today's layout at the root (the phone pull and its readers are unchanged).
        #expect(fm.fileExists(atPath: both.appendingPathComponent("wayfinder/F05/screen-board.png").path))
    }
}
