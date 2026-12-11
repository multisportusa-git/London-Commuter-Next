@testable import Application
@testable import Domain
@testable import Presentation
@testable import TestSupport
import CommuterThemes
import Foundation
import SwiftUI
import Testing
import ThemeWireframe

// JB, 10 Dec: Wireframe is the tests' reference theme, outside the app, and covers both kept templates. What Line had is
// asked of Traveler too: every screen draws, with every slot the template draws in Wayfinder, at every text size and in High
// Contrast, and the Theme Lab is complete.

@Suite("Wireframe, the reference theme, covers Line and Traveler")
@MainActor
struct WireframeReferenceTests {
    nonisolated static let templates = ["line", "traveler"]

    @Test(arguments: templates)
    func everyScreenDrawsWithEverySlot(_ id: String) {
        let template = TemplateRegistry.template(id)
        #expect(template.id.rawValue == id, "the registered one, not the default")
        for (name, view) in LineProbe.allScreens() {
            let d = LineProbe.draw(view, theme: ThemeWireframe.theme, template: template)
            let wayfinder = LineProbe.draw(view, theme: TestThemes.theme("wayfinder"), template: template)
            #expect(!LineProbe.isBlank(d.png) && d.png != wayfinder.png, "\(id) \(name)")
            #expect(d.slots == wayfinder.slots, "\(id) \(name): \(d.slots.symmetricDifference(wayfinder.slots).map(\.rawValue))")
        }
    }

    @Test(arguments: templates)
    func everyTextSizeAndHighContrastDraws(_ id: String) throws {
        let template = TemplateRegistry.template(id)
        for (name, view) in LineProbe.allScreens() {
            let normal = LineProbe.draw(view, theme: ThemeWireframe.theme, template: template)
            for size in [DynamicTypeSize.xxxLarge, .accessibility3, .accessibility5] {
                let d = LineProbe.draw(view, theme: ThemeWireframe.theme, template: template, typeSize: size)
                #expect(!LineProbe.isBlank(d.png) && normal.slots.isSubset(of: d.slots), "\(id) \(name) \(size)")
            }
            let hc = try #require(LineProbe.draw(view, theme: ThemeWireframe.theme, template: template, variant: .highContrast).png)
            #expect(LineProbe.colouredPixels(hc) == 0, "\(id) \(name): colour under High Contrast")
        }
    }

    @Test(arguments: templates)
    func theThemeLabIsComplete(_ id: String) throws {
        let dir = try SharedThemeLabExport.skinsLineAndTraveler().dir
        let report = try JSONDecoder().decode(ThemeLabExport.Report.self, from: Data(contentsOf: dir.appendingPathComponent("template-\(id)/completeness.json")))
        let board = SharedThemeLabExport.totals(report.results["wireframe"]), trip = SharedThemeLabExport.totals(report.tripResults["wireframe"])
        #expect(board.required > 0 && board.drawn == board.required, "\(id): board \(board)")
        #expect(trip.required > 0 && trip.drawn == trip.required, "\(id): trip \(trip)")
    }

    /// Line's cases are C149's own (`everyChassisScreenReadsInLightMode` / `...InDarkMode`); Traveler gets the same two
    /// measures: every piece of text 4.5:1 on the ground drawn under it, and nothing vanishes in system dark.
    @Test(arguments: C149.Case.screens, [false, true])
    func travelerReadsInLightAndLosesNothingInDark(_ screen: String, largest: Bool) throws {
        let theme = ThemeWireframe.theme, name = "wireframe-traveler-\(screen)\(largest ? "-a5" : "")"
        let look = Look(theme: theme, template: TemplateRegistry.orSkinsOnly("traveler"))
        let size: DynamicTypeSize = largest ? .accessibility5 : .large
        let light = try C149.hosted(C149.screen(screen, look: look).buttonStyle(.borderless), appearance: .aqua, typeSize: size, name: "\(name)-light")
        let v = R94.verdict(light, tokens: theme.tokens)
        #expect(v.text.count >= 3 && v.failing.isEmpty, "\(name): \(v.text.count) pieces read, under 4.5:1: \(v.failing)")
        let dark = C149.bands(try C149.hosted(C149.screen(screen, look: look), appearance: .darkAqua, typeSize: size, name: "\(name)-dark"))
        let lightBands = C149.bands(try C149.hosted(C149.screen(screen, look: look), appearance: .aqua, typeSize: size, name: "\(name)-light2"))
        #expect(lightBands.count >= 3 && dark.count >= lightBands.count, "\(name): text vanished in dark")
        let bad = C149.unreadable(dark: dark, light: lightBands)
        #expect(bad.isEmpty, "\(name): unreadable in dark mode: \(bad)")
    }
}
