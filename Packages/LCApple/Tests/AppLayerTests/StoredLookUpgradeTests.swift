import SwiftUI
@testable import Application
@testable import CommuterThemes
@testable import Composition
@testable import Device
@testable import Domain
@testable import LookFeature
@testable import Presentation
import Foundation
@testable import TestSupport
import Testing

// JB, 10 Dec: the Labs switches, the Classic option and their original screens are gone. An upgrading rider's phone still
// holds what older builds stored: the Labs lists, `classic` in `labs.look.v1`, a board style. None of it may crash, choose a
// screen that no longer exists, or be rewritten by reading.

@MainActor
private func fresh() throws -> UserDefaults {
    let name = "stored-look-\(UUID().uuidString)"
    let d = try #require(UserDefaults(suiteName: name))
    d.removePersistentDomain(forName: name)
    return d
}

private func args(_ a: String...) -> DebugLaunch { DebugLaunch(arguments: ["app"] + a) }

@Suite("An upgrading rider's stored look")
@MainActor
struct StoredLookUpgradeTests {
    private func launch(_ d: UserDefaults) -> Look {
        AppLook.make(args: args(), store: LabsLook(defaults: d), glyphStore: GlyphColourStore(defaults: d), shop: nil)
    }

    private func model(_ d: UserDefaults) -> LookPickerModel {
        LookPickerModel(store: LabsLook(defaults: d), glyphStore: GlyphColourStore(defaults: d), shop: nil, args: args())
    }

    @Test func aFreshInstallDrawsTheDefaultLookAndWritesNothing() throws {
        let d = try fresh()
        let catalogue = LookCatalogue()
        #expect(launch(d).template.id == catalogue.defaultTemplate.id && launch(d).theme.id == ThemeRegistry.defaultTheme.id)
        #expect(model(d).fallback == nil && model(d).templateOptions.filter(\.isSelected).count == 1)
        #expect(d.object(forKey: LabsLook.key) == nil, "reading writes nothing")
    }

    /// Classic was chosen on an older build: the pair it kept beside it draws, and the stored value stays as it was.
    @Test func aStoredClassicIsIgnoredAndKept() throws {
        for classic: Any in [true, false, 1, "yes"] {
            let d = try fresh()
            let stored: [String: Any] = ["template": "line", "theme": "convoy", "classic": classic]
            d.set(stored, forKey: LabsLook.key)
            #expect(launch(d).template.id == .line && launch(d).theme.id == ThemeID("convoy"), "classic \(classic)")
            let m = model(d)
            #expect(m.fallback == nil && m.summary == "Line \u{B7} Convoy")
            #expect(d.dictionary(forKey: LabsLook.key) as NSDictionary? == stored as NSDictionary, "reading rewrites nothing")
        }
        let alone = try fresh()
        alone.set(["classic": true], forKey: LabsLook.key)
        #expect(launch(alone).template.id == LookCatalogue().defaultTemplate.id, "Classic with no pair: the default look")
    }

    @Test func storedLabsListsAndBoardStyleChangeNothing() throws {
        let plain = try fresh(), d = try fresh()
        d.set(["newPlanner"], forKey: "labs.flags")
        d.set(["newBoard", "newTrip", "newCommute", "newNearMe"], forKey: "labs.flags.off.v1")
        d.set("literal", forKey: "appearance.boardStyle")
        #expect(launch(d).template.id == launch(plain).template.id && launch(d).theme.id == launch(plain).theme.id)
        #expect(d.stringArray(forKey: "labs.flags.off.v1")?.count == 4, "ignored, not rewritten")
    }

    @Test func anUnreadableStoredLookDrawsTheDefaultAndSaysSo() throws {
        let corrupt: [Any] = ["classic", 42, Data([0xFF]), ["classic"], ["template": 7, "classic": true], ["template": "line", "theme": 3]]
        for value in corrupt {
            let d = try fresh()
            d.set(value, forKey: LabsLook.key)
            let m = model(d)
            #expect(m.template.id == m.catalogue.defaultTemplate.id && m.theme.id == ThemeRegistry.defaultTheme.id, "\(value)")
            #expect(m.fallback == .savedUnavailable && m.fallbackLine?.contains(m.summary) == true, "\(value)")
            #expect(d.object(forKey: LabsLook.key) != nil, "reading never removes what is stored")
        }
    }

    @Test func anUnknownTemplatePickIsIgnored() throws {
        let d = try fresh()
        let m = model(d)
        for id in ["classic", "nope", ""] { m.choose(template: TemplateID(id)) }
        #expect(m.template.id == m.catalogue.defaultTemplate.id && d.object(forKey: LabsLook.key) == nil)
    }

    @Test func thePickerOffersTheRegistrysTemplatesOnly() throws {
        let m = model(try fresh())
        #expect(m.templateOptions.map(\.id) == m.catalogue.templates.map(\.id))
    }

    @Test func r401PreviewCardDrawsAtANormalTextSize() {
        // Phone, 17 Oct: at JB's text size the Chassis accessible fallback left a blank band above the sample and broke
        // "Brighto/n". The card is a fixed-height sample, so it is drawn at a normal size whatever the rider's setting.
        #expect(!LookPreviewSample.dynamicTypeSize.isAccessibilitySize)
        let source = (try? SourceTree.read("LookSettingsPage.swift")) ?? ""
        #expect(source.contains(".dynamicTypeSize(LookPreviewSample.dynamicTypeSize)"), "the preview card applies it")
    }

    /// JB, 10 Dec: Commuter, Classic, Obsidian and Hallows are dropped, and Wireframe is for tests only. A rider who had chosen one gets the default in its
    /// place, is told so on the Look page, and keeps what was stored (an older build would still read it).
    @Test func aStoredDroppedLookDrawsTheDefaultInItsPlace() throws {
        let standard = ThemeRegistry.defaultTheme.id
        let cases: [(stored: [String: Any], template: TemplateID, theme: ThemeID)] = [
            (["template": "commuter", "theme": "wayfinder"], .line, ThemeID("wayfinder")),
            (["template": "commuter"], .line, standard), (["template": "classic"], .line, standard),
            (["template": "commuter", "theme": "obsidian"], .line, standard), (["template": "line", "theme": "hallows"], .line, standard),
            (["template": "traveler", "theme": "obsidian"], .traveler, standard),
            (["template": "commuter", "theme": "hallows", "classic": true], .line, standard),
            (["template": "line", "theme": "wireframe"], .line, standard), (["template": "commuter", "theme": "wireframe"], .line, standard),
            (["theme": "wireframe"], .line, standard),
        ]
        for c in cases {
            let d = try fresh()
            d.set(c.stored, forKey: LabsLook.key)
            let look = launch(d)
            #expect(look.template.id == c.template && look.theme.id == c.theme, "\(c.stored): \(look.template.id) × \(look.theme.id)")
            let m = model(d)
            #expect(m.template.id == c.template && m.theme.id == c.theme && m.fallback == .savedUnavailable, "\(c.stored)")
            #expect(m.fallbackLine == "Your saved look isn't available in this version, so \(m.summary) is shown.", "\(c.stored)")
            #expect(d.dictionary(forKey: LabsLook.key) as NSDictionary? == c.stored as NSDictionary, "reading rewrites nothing")
            m.choose(template: .traveler)
            #expect(m.fallback == nil && launch(d).template.id == .traveler, "a pick clears it")
        }
    }

    @Test func theDefaultLookIsLineAndConvoy() {
        #expect(TemplateRegistry.defaultTemplate.id == .line && ThemeRegistry.defaultTheme.id.rawValue == "convoy")
        let c = LookCatalogue()
        #expect(c.defaultTemplate.id == .line && c.defaultTheme(for: .line).id == ThemeRegistry.defaultTheme.id)
        #expect(c.defaultTheme(for: .traveler).id == ThemeRegistry.defaultTheme.id, "not the first registered theme")
    }
}

// JB, 10 Dec: New Trip, New Board, New Commute and New Near me have no switch any more.

/// The 486 at Stop 1, on board, with its calls scripted: a trip as an older build saved it.
@MainActor
private func rig(store: MemoryStore = MemoryStore()) throws -> BrokerRig {
    let r = BrokerRig(store: store)
    try r.sequence("486", T.busSequence)
    try r.vehicle("YX61DPF", T.busCalls(from: 2, first: T.at(1)))
    return r
}

@Suite("An upgrading rider's running trip")
@MainActor
struct StoredTripUpgradeTests {
    /// The app as it starts on this build, with the trip on disk and (from the older build) every Labs screen switched off.
    private func upgraded(_ r: BrokerRig) -> TripRoot {
        let services = AppServices(endpoint: BrokerEndpoint(baseURL: URL(fileURLWithPath: "/"), apiKeyHeader: "X-Test", apiKey: "t")) { _ in r.session }
        return TripRoot.wired(services: services, look: Look(theme: ThemeRegistry.defaultTheme), launch: args()).root
    }

    @Test func theSavedTripResumesAndEndsWithNoSwitch() async throws {
        let before = try rig()
        before.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil, departure: T.at(-1))]), alreadyOnBoard: true))
        await before.at(T.t0)
        #expect(before.now?.phase == .onBoard)
        let after = try rig(store: MemoryStore(before.store.contents))
        let root = upgraded(after)
        #expect(root.isBridgeAvailable && root.session?.current == nil)
        await root.resumeOnce()
        #expect(root.session?.current?.phase == .onBoard && root.isRiding, "resumed on board")
        root.session?.end()
        #expect(!root.isRiding && after.store.contents == nil, "ended, and not there at the next launch")
    }
}

@Suite("QA launch arguments without -labs")
struct QABoardPinTests {
    /// `-qaBoardId` alone pins the board (it needed `-labs newBoard` beside it), and `-labs` is not an argument any more.
    @Test func qaBoardIdPinsTheBoardByItself() throws {
        #expect(args("-qaBoardId", "HUBWEH").string(.qaBoardId) == "HUBWEH")
        #expect(!DebugLaunch.Name.allCases.map(\.rawValue).contains { $0.lowercased().contains("labs") })
        let content = try SourceTree.read("ContentView.swift")
        let pin = try #require(content.components(separatedBy: "private var qaBoardOverride: Bool {").dropFirst().first).prefix(160)
        #expect(pin.contains("return ambient.launch.string(.qaBoardId) != nil"))
        #expect(content.contains("if qaBoardOverride, let qaID = ambient.launch.string(.qaBoardId)"), "the board starts at that station")
    }
}
