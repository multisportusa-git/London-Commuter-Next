@testable import Presentation
@testable import Application
@testable import Domain
import Foundation
import Testing

// Change 183 (R168, P2; D's 486 phone run, 15-16 Oct 23:58): the legacy tracker header said "towards North Greenwich ·
// [WB]" and the Commute card "486 [NB] › 180 [EB]": the Change 24 estimate marker (plain text in square brackets), never
// moved to the Change 124 form. The rule (CLAUDE.md): the official sign or descriptor alone, in regular type; only with
// none, the worked-out bound in italics followed by the compass needle; never both; VoiceOver says which. A legacy
// screen now builds a `DirectionLabel` and draws it with `TripDirectionText`, the view the new screens use.

@Suite("R168: legacy directions in the Change 124 form")
struct LegacyDirectionTests {
    @Test func everyLegacyBoundIsACompassPoint() {
        #expect(CompassPoint8(CardinalDirection.north) == .n)
        #expect(CompassPoint8(CardinalDirection.east) == .e)
        #expect(CompassPoint8(CardinalDirection.south) == .s)
        #expect(CompassPoint8(CardinalDirection.west) == .w)
    }

    /// The model: a bound with its needle and no brackets (the italic itself is drawn by `TripDirectionText`; checked on
    /// the phone, as the legacy fonts are custom faces).
    @Test func aWorkedOutBoundHasItsNeedleAndNoBrackets() throws {
        let label = try #require(DirectionLabel.legacy(sign: "", workedOut: .west))
        let m = TripDirectionModel(label)
        #expect(m.sign == nil)
        #expect(m.text() == "WB" && !m.text().contains("["))
        #expect(m.headingPoint == .w, "the needle, turned west")
        #expect(m.spoken() == "heading west, worked out by the app")
    }

    @Test func aTfLSignWordIsShownAsTheSignAloneInRegularType() throws {
        // The header used to say " · WB" for TfL's "Westbound": the sign, abbreviated. Now the word itself, alone, even
        // when the app's own bound disagrees.
        for (sign, worked) in [("Westbound", CardinalDirection?.none), ("Westbound", .east), ("Inner Rail", .north), ("Anti-Clockwise", nil)] {
            let m = TripDirectionModel(try #require(DirectionLabel.legacy(sign: sign, workedOut: worked)))
            #expect(m.text() == sign && m.heading == nil && m.headingPoint == nil, "\(sign)")
            #expect(m.spoken() == "\(sign), as signed")
        }
    }

    @Test func aTripDirectionWordIsNoSign() throws {
        // TfL's "inbound"/"outbound" and placeholders are not signage: the worked-out bound shows instead.
        for raw in ["inbound", "outbound", "null", " ", "Platform Unknown"] {
            let m = TripDirectionModel(try #require(DirectionLabel.legacy(sign: raw, workedOut: .north), "\(raw)"))
            #expect(m.sign == nil && m.text() == "NB" && m.headingPoint == .n, "\(raw): \(m.text())")
        }
    }

    @Test func nothingTrueToSayIsNothing() {
        #expect(DirectionLabel.legacy(sign: "", workedOut: nil) == nil)
        #expect(DirectionLabel.legacy(sign: nil, workedOut: nil) == nil)
        #expect(DirectionLabel.legacy(sign: "outbound", workedOut: nil) == nil)
    }

    @Test func aPlannerLegExposesItsWorkedOutBound() {
        // The Commute card's chips (planner legs) draw from the bound, not from the bracketed string.
        let leg = JourneyLeg(label: "486", color: "#f00", mode: "bus", from: "Nadine Street", to: "Anchor and Hope Lane",
                             fromLat: 51.4846, fromLon: 0.0390, toLat: 51.4925, toLon: 0.0336)
        #expect(leg.inferredDirection == .north)
        #expect(leg.directionAbbreviation == "[NB]", "legacy string unchanged for any other reader")
        let walk = JourneyLeg(label: "Walk", color: "#000", mode: "walking", from: "A", to: "B")
        #expect(walk.inferredDirection == nil)
    }
}
