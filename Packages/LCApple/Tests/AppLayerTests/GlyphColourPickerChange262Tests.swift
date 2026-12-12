@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import CommuterThemes
import Foundation
import SwiftUI
import TestSupport
import Testing

// Change 262 (K15): Settings › Look carries the glyph colour choice (Standard, the default: red bus, et al, or Theme). It is
// saved through `GlyphColourStore` only, reaches the app through the launch `Look`, is inert while locked, and is offered as
// two options with words from CommuterCopy.

@MainActor
private func fresh() throws -> UserDefaults {
    let name = "c262-pick-\(UUID().uuidString)"
    let d = try #require(UserDefaults(suiteName: name))
    d.removePersistentDomain(forName: name)
    return d
}

private func noArgs() -> DebugLaunch { DebugLaunch(arguments: ["app"]) }

@Suite("Glyph colour setting (Change 262)")
@MainActor
struct GlyphColourPickerChange262Tests {
    private func model(_ d: UserDefaults) -> LookPickerModel {
        LookPickerModel(store: LabsLook(defaults: d), glyphStore: GlyphColourStore(defaults: d), shop: nil, args: noArgs())
    }

    /// F1: nothing saved (every existing rider) is the theme's colours, in the model, in the launch look and in a bare Look.
    @Test func theDefaultIsStandard() throws {
        let d = try fresh()
        #expect(model(d).glyphColours == .standard)
        #expect(AppLook.make(args: noArgs(), store: LabsLook(defaults: d), glyphStore: GlyphColourStore(defaults: d), shop: nil).glyphColours == .standard)
        #expect(Look(theme: ThemeRegistry.defaultTheme).glyphColours == .standard)
        #expect(model(d).look.glyphColours == .standard)
    }

    /// F2: a pick is saved through the glyph store (and nothing else) and read back by the launch look and the next model.
    @Test func aPickIsSavedAndReachesTheLaunchLook() throws {
        let d = try fresh()
        let m = model(d)
        m.choose(glyphColours: .theme)
        #expect(m.glyphColours == .theme && m.look.glyphColours == .theme)
        #expect(GlyphColourStore(defaults: d).read() == .theme)
        #expect(d.object(forKey: LabsLook.key) == nil, "the glyph pick must not write the saved look")
        #expect(AppLook.make(args: noArgs(), store: LabsLook(defaults: d), glyphStore: GlyphColourStore(defaults: d), shop: nil).glyphColours == .theme)
        #expect(model(d).glyphColours == .theme)
        m.choose(glyphColours: .standard)
        #expect(GlyphColourStore(defaults: d).read() == .standard)
    }

    /// F3: a garbage stored value is Standard in the model and the launch look.
    @Test func garbageIsStandard() throws {
        let d = try fresh()
        d.set(["theme"], forKey: GlyphColourStore.key)
        #expect(model(d).glyphColours == .standard)
        #expect(AppLook.make(args: noArgs(), store: LabsLook(defaults: d), glyphStore: GlyphColourStore(defaults: d), shop: nil).glyphColours == .standard)
    }

    /// F4: the lock rule: while locked a pick does nothing and saves nothing.
    @Test func lockedPicksAreNoOps() throws {
        let d = try fresh()
        let m = model(d)
        m.choose(glyphColours: .theme, locked: true)
        #expect(m.glyphColours == .standard)
        #expect(d.object(forKey: GlyphColourStore.key) == nil)
    }

    /// F5: a template or theme pick keeps the glyph choice (it is not part of the pair).
    @Test func templateAndThemePicksKeepTheGlyphChoice() throws {
        let d = try fresh()
        let m = model(d)
        m.choose(glyphColours: .theme)
        m.choose(template: .line)
        #expect(m.glyphColours == .theme && m.look.glyphColours == .theme)
        #expect(GlyphColourStore(defaults: d).read() == .theme)
    }

    /// F6: both options are offered, in order, the chosen one marked, each with words from Copy (never a literal or a key).
    @Test func twoOptionsWithWords() throws {
        let d = try fresh()
        let m = model(d)
        #expect(m.glyphOptions.map(\.id) == [.standard, .theme])
        #expect(m.glyphOptions.map(\.isSelected) == [true, false])
        m.choose(glyphColours: .theme)
        #expect(m.glyphOptions.map(\.isSelected) == [false, true])
        for option in m.glyphOptions {
            #expect(!option.name.isEmpty && !option.name.contains("look.glyph"), "\(option.id) name")
            #expect(option.detail?.contains("look.glyph") == false && option.detail?.isEmpty == false, "\(option.id) detail")
            #expect(!option.spoken.contains("look.glyph") && !option.spoken.contains("{"), "\(option.id) spoken: \(option.spoken)")
        }
        for key in [CopyKey.lookGlyphHeader, .lookGlyphFooter] {
            #expect(!key.text().contains("look.glyph") && !key.text().isEmpty, "\(key)")
        }
    }
}
