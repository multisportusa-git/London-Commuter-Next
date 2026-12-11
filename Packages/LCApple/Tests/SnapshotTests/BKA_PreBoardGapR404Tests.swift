@testable import Presentation
@testable import Application
@testable import Domain
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import CommuterThemes
import Foundation
import SwiftUI
import Testing
@testable import TemplateLine
import ThemeWayfinder

// BKA task 4 (R404): golden evidence that the end-trip gap is rendered on the pre-board prompt.
// First run: records the golden and fails; second run: compares and passes.

@Suite("BKA task 4: pre-board gap golden (R404)")
@MainActor
struct BKA_PreBoardGapR404Tests {
    @Test func skinsOnlyTemplateGap() {
        let d = LineProbe.draw(LineProbe.tripScreen(LineProbe.trip(.atStop)),
                               theme: ThemeWayfinder.theme, template: .skinsOnly)
        GoldenRender.expectMatches(d.png,
                                   golden: Golden(theme: "wayfinder", screen: "bka-preboard-gap-commuter"),
                                   "pre-board: skins-only shows gap between I'm on and End trip")
    }

    @Test func lineTemplateGap() {
        let d = LineProbe.draw(LineProbe.tripScreen(LineProbe.trip(.atStop)))
        GoldenRender.expectMatches(d.png,
                                   golden: Golden(theme: "wayfinder", screen: "bka-preboard-gap-line"),
                                   "pre-board: Line shows gap between I'm on and End trip")
    }
}
