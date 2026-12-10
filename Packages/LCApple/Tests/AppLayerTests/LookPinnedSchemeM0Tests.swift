@testable import Presentation
@testable import Application
@testable import TestSupport
@testable import CommuterThemes
import Foundation
import SwiftUI
import Testing
@testable import ThemeWireframe

// M0-P1-landing-1 (P2) and M0-P1-planner-2: a sheet (landing Favourites, Route legs, Find a Station) or a nav title drew
// the SYSTEM's dark chrome (white title, white Close pill, dark search field) on a light look, because `.look(_:)` pinned
// only the SwiftUI environment scheme, not the presentation's (UIKit) scheme. `Look.pinnedScheme(choice:)` is the scheme the
// look asks the window / sheet to take (`.preferredColorScheme`); nil = follow the system. Failure modes, each below:
//  - P1 a light-only look on a dark phone (and the reverse) pins its one form   - P2 Day / Night pin the look's own form
//  - P3 High Contrast pins dark                                                 - P4 auto on a both-forms look follows the system (nil),
//    so a later system change is never frozen out                               - P5 the pin agrees with the environment scheme the look draws in

@MainActor
private func wireframe(_ appearance: Appearance?) -> Theme {
    let w = ThemeWireframe.theme
    guard let appearance else {
        return Theme(id: w.id, light: w.tokens(for: .light), dark: w.tokens(for: .dark), skins: w.skins, maxDynamicType: w.maxDynamicType)
    }
    return Theme(id: w.id, tokens: w.tokens, skins: w.skins, maxDynamicType: w.maxDynamicType, appearance: appearance)
}

@Suite("M0: a look pins its colour scheme for sheets and nav chrome")
@MainActor
struct LookPinnedSchemeM0Tests {
    @Test("P1: a light-only look pins light and a dark-only look pins dark, in every mode but High Contrast")
    func oneForm() {
        for mode in AppearanceChoice.Mode.allCases where mode != .highContrast {
            #expect(Look(theme: wireframe(.light)).pinnedScheme(choice: AppearanceChoice(mode: mode)) == .light, "\(mode)")
            #expect(Look(theme: wireframe(.dark)).pinnedScheme(choice: AppearanceChoice(mode: mode)) == .dark, "\(mode)")
        }
    }

    @Test("P2: Day and Night pin a both-forms look's own form")
    func dayNight() {
        let look = Look(theme: wireframe(nil))
        #expect(look.pinnedScheme(choice: AppearanceChoice(mode: .day)) == .light)
        #expect(look.pinnedScheme(choice: AppearanceChoice(mode: .night)) == .dark)
    }

    @Test("P3: High Contrast pins dark for every registered theme")
    func highContrast() {
        for entry in ThemeRegistry.entries {
            #expect(Look(theme: entry.theme).pinnedScheme(choice: AppearanceChoice(mode: .highContrast)) == .dark)
        }
    }

    @Test("P4: auto on a both-forms look pins nothing, so the system's change still reaches it")
    func autoFollowsSystem() {
        #expect(Look(theme: wireframe(nil)).pinnedScheme(choice: AppearanceChoice(mode: .auto)) == nil)
    }

    @Test("P5: whenever a look pins a scheme, it is the scheme the look draws its environment in, from either system scheme")
    func agreesWithEnvironment() {
        let looks = [Look(theme: wireframe(.light)), Look(theme: wireframe(.dark)), Look(theme: wireframe(nil))]
        for look in looks {
            for mode in AppearanceChoice.Mode.allCases {
                let choice = AppearanceChoice(mode: mode)
                for system in [ColorScheme.light, .dark] {
                    guard let pinned = look.pinnedScheme(choice: choice) else { continue }
                    #expect(look.environment(choice: choice, scheme: system, typeSize: .large, forced: nil).scheme == pinned,
                            "\(mode) from \(system)")
                }
            }
        }
    }

    @Test("P6: a QA override wins over the pin and a nil override never clears it")
    func qaOverride() {
        #expect(Look.windowScheme(pinned: .light, qaOverride: .dark) == .dark)
        #expect(Look.windowScheme(pinned: .dark, qaOverride: .light) == .light)
        #expect(Look.windowScheme(pinned: .light, qaOverride: nil) == .light)
        #expect(Look.windowScheme(pinned: nil, qaOverride: nil) == nil)
    }

    @Test("P7: `.look(_:)` itself never pins a scheme (previews in Settings and Theme Lab must not flip the page); only pinLookScheme does")
    func lookDoesNotPin() throws {
        let template = try SourceTree.read("Template.swift")
        #expect(!template.contains("preferredColorScheme"))
        // R-INT (10 Dec): the Theme Lab half is its own test below (disabled: not carried); Settings' preview stays checked.
        for preview in ["CommuterFeatures/Look/LookSettingsPage.swift"] {
            let text = try SourceTree.read((preview as NSString).lastPathComponent)
            #expect(!text.contains("pinLookScheme") && !text.contains("preferredColorScheme") && !text.contains("liveLook"), "\(preview)")
        }
    }

    @Test("P7: Theme Lab's preview never pins a scheme", .disabled("J20: not carried (Theme Lab, DEBUG QA tool; P6 C3 cut list)"))
    func lookDoesNotPinInThemeLab() throws {
        let text = try SourceTree.read("ThemeLabView.swift")
        #expect(!text.contains("pinLookScheme") && !text.contains("preferredColorScheme") && !text.contains("liveLook"))
    }
}
