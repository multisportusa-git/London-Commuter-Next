@testable import Application
@testable import CommuterThemes
@testable import Domain
@testable import LookFeature
@testable import Presentation
import Foundation
import TestSupport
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
        AppLook.make(args: args(), store: LabsLook(defaults: d), glyphStore: GlyphColourStore(defaults: d))
    }

    private func model(_ d: UserDefaults) -> LookPickerModel {
        LookPickerModel(store: LabsLook(defaults: d), glyphStore: GlyphColourStore(defaults: d), args: args())
    }

    @Test func aFreshInstallDrawsTheDefaultLookAndWritesNothing() throws {
        let d = try fresh()
        let catalogue = LookCatalogue()
        #expect(launch(d).template.id == catalogue.defaultTemplate.id && launch(d).theme.id == ThemeRegistry.fallback.id)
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
            #expect(m.template.id == m.catalogue.defaultTemplate.id && m.theme.id == ThemeRegistry.fallback.id, "\(value)")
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
}
