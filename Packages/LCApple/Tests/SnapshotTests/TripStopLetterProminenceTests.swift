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

// Change 266, JB's K18 sign-off (19 Oct 16:3x): at the stop the rider matches three things, the line, the destination and
// the stop letter. So "Stop M" (or "Platform 3") is drawn in the destination's own type role (same size and weight),
// never small secondary text: a template-level rule, so every built template x theme is checked. The role each field is
// drawn in is reported by the renderer (`role(_:reporting:)`), since a PNG can't prove a weight. The comparison is with
// the destination as drawn, not the theme's raw title role: a theme may draw its cards' titles in another role (Grid's
// sentence role), and the stop letter follows it.
// Wireframe x skins-only is the QA field printer (every field in one style, field names printed): not a rider's screen.

@Suite("Change 266: the stop letter is as prominent as the destination, in every template and theme")
@MainActor
struct TripStopLetterProminenceTests {
    static func roles(_ m: TripScreenModel, theme: Theme, template: Template, appearance: AppearanceChoice = .system) -> (roles: [SlotField: TypeRole], slots: Set<SlotID>) {
        let roles = FieldRoleRecorder(), slots = SlotPresenceRecorder()
        let view = TripScreen(model: m, send: { _ in }).look(Look(theme: theme, template: template), appearance: appearance)
            .recordingFieldRoles(into: roles).recordingSlotPresence(into: slots)
        _ = GoldenRender.png(view)
        return (roles.roles, slots.slots)
    }

    static func isFieldPrinter(_ entry: ThemeEntry, _ id: TemplateID) -> Bool { entry.theme.tokens.printsFieldNames && id != .line }

    @Test(arguments: [TripFixture.planned, .atStop, .boarding, .didYouBoard])
    func theStopLetterIsDrawnInTheDestinationsRole(_ f: TripFixture) throws {
        let m = TripScreenModel.make(TripFixtures.make(f, now: GoldenRender.now))
        let v = try #require(m.vehicle, "\(f.rawValue): the fixture has a vehicle")
        #expect(v.place?.text() == "Stop M" || v.point?.value == "M", "\(f.rawValue): the fixture boards at Stop M")
        var checked = 0
        for entry in TestThemes.entries {
            for id in entry.builtFor where !Self.isFieldPrinter(entry, id) {
                let template = try #require(TemplateRegistry.all.first { $0.id == id })
                let tag = "\(f.rawValue) \(id.rawValue) x \(entry.theme.id.rawValue)"
                let drawn = Self.roles(m, theme: entry.theme, template: template)
                guard drawn.slots.contains(.tripVehicle) else { continue }
                checked += 1
                let place = try #require(drawn.roles[.place], "\(tag): the stop letter is drawn and says its role")
                let destination = try #require(drawn.roles[.frontDisplay], "\(tag): the destination says its role")
                #expect(place == destination, "\(tag): stop letter \(place.style) \(place.weight) vs destination \(destination.style) \(destination.weight)")
            }
        }
        #expect(checked >= 7, "\(f.rawValue): the boarding card is checked in every built template x theme (\(checked))")
    }

    /// The rider's font (N45) reaches the headline, the destination and the stop letter as they are drawn, not only the theme's tokens:
    /// a theme that draws a slot in a role of its own hands that role over with the font applied (11 Dec: Grid's trip sentences kept
    /// Titillium Web under a chosen Serif, seen in the picture walk).
    @Test func theRidersFontIsDrawnOnTheWholeTripCard() throws {
        let m = TripScreenModel.make(TripFixtures.make(.atStop, now: GoldenRender.now))
        let font = AppearanceFont(regular: "Georgia", emphasized: "Georgia-Bold", fallback: .serif)
        var checked = 0
        for entry in TestThemes.entries {
            for id in entry.builtFor where !Self.isFieldPrinter(entry, id) {
                let template = try #require(TemplateRegistry.all.first { $0.id == id })
                let drawn = Self.roles(m, theme: entry.theme, template: template, appearance: AppearanceChoice(font: font))
                for field in [SlotField.instruction, .frontDisplay, .place] {
                    guard let role = drawn.roles[field] else { continue }
                    checked += 1
                    #expect(role.family == font.family(weight: role.weight), "\(id.rawValue) x \(entry.theme.id.rawValue) \(field.rawValue): \(role.family)")
                }
            }
        }
        #expect(checked >= 14, "the card's words say their role in every built template x theme (\(checked))")
    }

    /// The headline ("486 in 4 min · Stop M") keeps the stop letter in the sentence's own style: never a quieter run.
    @Test func theHeadlineKeepsTheStopLetterInItsOwnStyle() {
        let m = TripScreenModel.make(TripFixtures.make(.atStop, now: GoldenRender.now))
        let runs = m.now.instruction.runs()
        let letter = runs.first { $0.text.contains("Stop M") }
        #expect(letter != nil, "the headline names the stop: \(runs.map(\.text))")
        #expect(letter?.style == .plain, "Stop M is a plain run, as loud as the line and the time")
    }
}
