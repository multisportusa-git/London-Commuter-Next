@testable import Presentation
@testable import Application
@testable import Domain
import Foundation
import SwiftUI
import Testing
import TestSupport

// Change 249, K9 (R404): "End trip" sat directly under "I'm on" on the pre-board prompt, so a tap meant for I'm on could end
// the trip. The ending action keeps a clear gap from the rider's step, in every template (one rule: `TripActionLayout`).

@Suite("End trip is kept apart from I'm on (K9, R404)")
struct TripActionGapK9Tests {
    @Test("the gap before End trip is at least a thumb's width of air after any other action")
    func gap() {
        for before in TripAction.allCases where before != .end {
            #expect(TripActionLayout.gap(before: .end, after: before) >= 24, "after \(before)")
        }
    }

    @Test("other neighbours keep the ordinary spacing, and the first action has no gap")
    func ordinary() {
        #expect(TripActionLayout.gap(before: .imOn, after: nil) == 0)
        #expect(TripActionLayout.gap(before: .undo, after: .imOn) == 0)
        #expect(TripActionLayout.gap(before: .end, after: nil) == 0)
        #expect(TripActionLayout.gap(before: .keep, after: .confirmEnd) == 0)
    }

    @Test("every template that draws the trip's actions applies the rule")
    func everyTemplateUsesIt() throws {
        for file in ["CommuterChassis/Trip/TripChassisView.swift", "TemplateCommuter/CommuterTripSkins.swift",
                     "TemplateLine/LineTripScreen.swift", "ThemeWireframe/WireframeTrip.swift"] {
            let text = try SourceTree.read((file as NSString).lastPathComponent)
            #expect(text.contains("TripActionLayout"), "\(file) draws actions without the End trip gap")
        }
    }
}
