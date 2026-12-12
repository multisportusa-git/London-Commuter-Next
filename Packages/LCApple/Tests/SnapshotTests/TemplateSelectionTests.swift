@testable import TestSupport
@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
import CommuterThemes
import Foundation
import SwiftUI
import Testing
import TemplateLine
import ThemeWireframe

// Failure mode 10 (presentation brief section 6): `-template` unknown, `labs.look.v1` missing or corrupt, killed and
// resumed. The default (Line) for unknown/missing/corrupt; the app and the overlay window always get the same template.

@MainActor
private func fresh() throws -> UserDefaults {
    let name = "p0-look-\(UUID().uuidString)"
    let d = try #require(UserDefaults(suiteName: name))
    d.removePersistentDomain(forName: name)
    return d
}

@MainActor
private let probeTraveler = Template(id: .traveler, trip: ScreenTemplate(screen: { _, _, _ in AnyView(Color.red.frame(height: 600)) }))

@Suite("Template selection (failure mode 10)")
@MainActor
struct TemplateSelectionTests {
    private let available = [TemplateLine.template, probeTraveler]
    private func args(_ a: String...) -> DebugLaunch { DebugLaunch(arguments: ["app"] + a) }

    @Test func templateIDIsOpenAndStable() {
        #expect(TemplateID.line.rawValue == "line" && TemplateID.traveler.rawValue == "traveler")
        #expect(TemplateID("line") == .line && TemplateID(rawValue: "x") == TemplateID("x"))
        #expect(TemplateRegistry.defaultTemplate.id == .line && ThemeRegistry.defaultTheme.id == ThemeID("convoy"), "JB, 10 Dec: Line × Convoy")
        #expect(DebugLaunch.Name(rawValue: "template") == .template)
    }

    @Test func argumentThenStoredThenTheDefault() {
        #expect(TemplateRegistry.launch(args("-template", "traveler"), stored: nil, available: available).id == .traveler)
        #expect(TemplateRegistry.launch(args(), stored: "traveler", available: available).id == .traveler)
        #expect(TemplateRegistry.launch(args(), stored: nil, available: available).id == .line)
        #expect(TemplateRegistry.launch(args("-template", "line"), stored: "traveler", available: available).id == .line)
    }

    @Test func unknownOrBlankFallsBackToTheDefault() {
        for bad in ["nonsense", "", " ", "TRAVELER", "traveler ", "commuter", "classic", "💥", String(repeating: "x", count: 10_000)] {
            #expect(TemplateRegistry.launch(args("-template", bad), stored: "traveler", available: available).id == .line, "arg \(bad.prefix(12))")
            #expect(TemplateRegistry.launch(args(), stored: bad, available: available).id == .line, "stored \(bad.prefix(12))")
        }
        // A bare `-template` with no value is present but empty: unknown, so the default.
        #expect(TemplateRegistry.launch(args("-template"), stored: "traveler", available: available).id == .line)
        // Safe mode always boots the default.
        #expect(TemplateRegistry.launch(args("-themeSafeMode", "-template", "traveler"), stored: "traveler", available: available).id == .line)
    }

    /// JB, 10 Dec: "Maintain the following Templates: Line and Traveler."
    @Test func theRegistryHoldsLineAndTraveler() {
        #expect(TemplateRegistry.all.map(\.id) == [.line, .traveler])
        #expect(TemplateRegistry.launch(args("-template", "line"), stored: "traveler").id == .line)
        #expect(TemplateRegistry.launch(args("-template", "traveler"), stored: "line").id == .traveler)
        #expect(TemplateRegistry.launch(args(), stored: "traveler").id == .traveler)
        #expect(TemplateRegistry.launch(args("-template", "travel"), stored: "traveler").id == .line, "unknown: the default")
    }

    @Test func labsLookReadsMissingValueAndCorruptValues() throws {
        let d = try fresh()
        let store = LabsLook(defaults: d)
        #expect(store.read() == .absent && store.template == nil)

        store.write(.init(template: "line"))
        #expect(store.read() == .value(.init(template: "line")) && store.template == "line")
        #expect(d.dictionary(forKey: LabsLook.key) as? [String: String] == ["template": "line"], "the key is labs.look.v1")
        #expect(LabsLook.key == "labs.look.v1")

        // A later build's extra field is ignored, not a failure.
        d.set(["template": "line", "theme": "wireframe", "density": "tight"], forKey: LabsLook.key)
        #expect(store.read() == .value(.init(template: "line", theme: "wireframe")))
        // Only the known fields are type-checked: a later build's field of another type is ignored too, and kept.
        d.set(["template": "line", "density": 3, "flags": ["a"]], forKey: LabsLook.key)
        #expect(store.read() == .value(.init(template: "line")))

        // A write merges: a template-only write keeps the stored theme and a later build's fields.
        d.set(["template": "traveler", "theme": "wireframe", "density": "tight"], forKey: LabsLook.key)
        store.write(.init(template: "line"))
        #expect(d.dictionary(forKey: LabsLook.key) as? [String: String] == ["template": "line", "theme": "wireframe", "density": "tight"])
        // Over a corrupt value (not a dictionary), a write starts afresh.
        d.set("garbage", forKey: LabsLook.key)
        store.write(.init(template: "line"))
        #expect(store.read() == .value(.init(template: "line")))

        let corrupt: [Any] = ["line", 42, Data([0xFF, 0x00]), ["line"], ["template": 7], ["template": ["line"]], true]
        for value in corrupt {
            d.set(value, forKey: LabsLook.key)
            #expect(store.read() == .unreadable, "\(value)")
            #expect(store.template == nil)
            #expect(AppLook.make(args: args(), store: store, glyphStore: GlyphColourStore(defaults: d), shop: nil, templates: available).template.id == .line, "corrupt → the default: \(value)")
            #expect(d.object(forKey: LabsLook.key) != nil, "reading never removes or rewrites what is stored")
        }
    }

    @Test func killedAndRelaunchedKeepsTheSameTemplate() throws {
        let d = try fresh()
        LabsLook(defaults: d).write(.init(template: "traveler"))
        // Two launches over the same stored value (the app was killed in between).
        let first = AppLook.make(args: args(), store: LabsLook(defaults: d), glyphStore: GlyphColourStore(defaults: d), shop: nil, templates: available)
        let second = AppLook.make(args: args(), store: LabsLook(defaults: d), glyphStore: GlyphColourStore(defaults: d), shop: nil, templates: available)
        #expect(first.template.id == .traveler && second.template.id == .traveler)
        // No stored value: the default, launch after launch.
        let empty = try fresh()
        #expect(AppLook.make(args: args(), store: LabsLook(defaults: empty), glyphStore: GlyphColourStore(defaults: empty), shop: nil, templates: available).template.id == .line)
        // A live look over the same stored value starts where `make` does (Change 295: LiveLook replaced AppLook.launch).
        let live = LiveLook(args: args(), store: LabsLook(defaults: d), glyphStore: GlyphColourStore(defaults: d), shop: nil, templates: available)
        #expect(live.look.template.id == first.template.id && live.look.theme.id == first.theme.id)
    }

    /// The overlay window's trip screen takes the look it is given (theme AND template), whatever its parent says.
    @Test func theOverlayAndTheAppGetTheSameTemplate() throws {
        let now = TripFixtures.make(.onBoard)
        let look = Look(theme: ThemeWireframe.theme, template: probeTraveler)
        let view = TripRoot.tripScreenView(now, look: look, send: { _ in }, close: {})
        #expect(view.look.template.id == .traveler && view.look.theme.id == .wireframe)

        // GoldenRender: static layout, fixed clock, drawn through Core Graphics (byte-stable).
        func pixels(_ v: some View) throws -> Data {
            try #require(GoldenRender.png(v.frame(width: 390, height: 400, alignment: .top).clipped()))
        }
        let skins = Look(theme: ThemeWireframe.theme, template: .skinsOnly)
        let underSkins = try pixels(view.look(skins).environment(\.chassisClock, .fixed(TripFixtures.referenceNow)))
        let underProbe = try pixels(view.look(look).environment(\.chassisClock, .fixed(TripFixtures.referenceNow)))
        #expect(underSkins == underProbe, "the parent's template leaked into the overlay's screen")
        let plainSkins = try pixels(TripRoot.tripScreenView(now, look: skins, send: { _ in }, close: {})
            .environment(\.chassisClock, .fixed(TripFixtures.referenceNow)))
        #expect(plainSkins != underProbe, "the probe template's trip renderer draws")
    }
}
