import Foundation
import Testing
@testable import Domain
@testable import Application

// Change 351 (J8): walk leg destination name, direction, and map marker.
// C2 red-first: tests written before walkDestination existed on JourneyLeg.

@Suite("J8: walk leg destination")
struct WalkLegDestinationJ8Tests {
    // The destination is taken from `to` when present.
    @Test func walkDestinationFromToField() {
        let leg = JourneyLeg(label: "Walk", color: "#5B6670", mode: "walking",
                             from: "London Bridge Rail Station", to: "Monument Underground Station",
                             durationMinutes: 17)
        #expect(leg.walkDestination == "Monument Underground Station")
    }

    // When `to` is nil, walkDestination is nil — the label falls back to "Walk X min", never "Walk to <origin>".
    @Test func walkDestinationNilWhenToAbsent() {
        let leg = JourneyLeg(label: "Walk", color: "#5B6670", mode: "walking",
                             from: "London Bridge", to: nil, durationMinutes: 5)
        #expect(leg.walkDestination == nil)
        #expect(leg.walkLegLabel() == "Walk 5 min")
    }

    // An empty `to` string is treated as absent — walkDestination is nil, label falls back to duration.
    @Test func walkDestinationNilWhenToEmpty() {
        let leg = JourneyLeg(label: "Walk", color: "#5B6670", mode: "walking",
                             from: "Waterloo", to: "", durationMinutes: 8)
        #expect(leg.walkDestination == nil)
        #expect(leg.walkLegLabel() == "Walk 8 min")
    }

    // When neither `to` nor `from` is known, walkDestination is nil — never a blank string.
    @Test func walkDestinationNilWhenBothAbsent() {
        let leg = JourneyLeg(label: "Walk", color: "#5B6670", mode: "walking",
                             durationMinutes: 5)
        #expect(leg.walkDestination == nil)
    }

    // The copy key produces a label that contains the destination name.
    @Test func copyKeyContainsDestination() throws {
        let leg = JourneyLeg(label: "Walk", color: "#5B6670", mode: "walking",
                             from: "London Bridge Rail Station", to: "Monument Underground Station",
                             durationMinutes: 17)
        let dest = try #require(leg.walkDestination)
        let label = CopyKey.journeyWalkLeg.text(.full, ["minutes": "17", "place": dest])
        #expect(label.contains("Monument"), "label was: \(label)")
        #expect(!label.hasPrefix("journey."), "raw key leaked: \(label)")
    }

    // When minutes is unknown the walk label names the destination without a stray "min".
    @Test func copyKeyWithNoMinutesStillNamesDestination() throws {
        let leg = JourneyLeg(label: "Walk", color: "#5B6670", mode: "walking",
                             from: "London Bridge Rail Station", to: "Monument Underground Station")
        try #require(leg.walkDestination != nil)
        let label = leg.walkLegLabel()
        #expect(label.contains("Monument"), "label was: \(label)")
        #expect(!label.contains("min"), "stray 'min' in no-duration label: \(label)")
    }

    // The spoken label spells "minutes" in full when duration is known.
    @Test func walkLegSpokenSpellsMinutes() throws {
        let leg = JourneyLeg(label: "Walk", color: "#5B6670", mode: "walking",
                             from: "London Bridge Rail Station", to: "Monument Underground Station",
                             durationMinutes: 17)
        let label = leg.walkLegSpokenLabel()
        #expect(label.contains("Monument"), "label was: \(label)")
        #expect(label.contains("minutes"), "spoken label should say 'minutes': \(label)")
        #expect(!label.contains(" min "), "spoken label should not abbreviate: \(label)")
    }

    // The spoken label never renders a stray "min" when duration is absent.
    @Test func walkLegSpokenOmitsMinWhenNoDuration() throws {
        let leg = JourneyLeg(label: "Walk", color: "#5B6670", mode: "walking",
                             from: "London Bridge Rail Station", to: "Monument Underground Station")
        let label = leg.walkLegSpokenLabel()
        #expect(label.contains("Monument"), "label was: \(label)")
        #expect(!label.contains("min"), "stray 'min' in no-duration spoken label: \(label)")
    }

    // A walk leg with fromLat/fromLon/toLat/toLon returns a non-nil inferredDirection (J8 walk chip path).
    @Test func walkLegInferredDirectionWhenCoordsPresent() {
        // London Bridge (~51.5074, -0.0878) → Monument (~51.5112, -0.0861): eastward.
        let leg = JourneyLeg(label: "Walk", color: "#5B6670", mode: "walking",
                             from: "London Bridge Rail Station", to: "Monument Underground Station",
                             fromLat: 51.5074, fromLon: -0.0878, toLat: 51.5112, toLon: -0.0861)
        let dir = leg.inferredDirection
        #expect(dir != nil, "walk leg with coords should produce a direction")
        #expect(dir == .east || dir == .north, "London Bridge → Monument is NE; collapsed to east or north")
    }

    // walkMarkerCoordinate is nil when toLat/toLon are absent (guard against older broker).
    @Test func walkMarkerCoordinateNilWhenAbsent() {
        let leg = JourneyLeg(label: "Walk", color: "#5B6670", mode: "walking",
                             from: "A", to: "B", durationMinutes: 5)
        #expect(leg.walkMarkerCoordinate == nil)
    }

    // walkMarkerCoordinate is nil when coords are zero (older broker sentinel).
    @Test func walkMarkerCoordinateNilWhenZero() {
        let leg = JourneyLeg(label: "Walk", color: "#5B6670", mode: "walking",
                             to: "Monument", toLat: 0, toLon: 0)
        #expect(leg.walkMarkerCoordinate == nil)
    }

    // walkMarkerCoordinate is non-nil and correct when coords are present.
    @Test func walkMarkerCoordinatePresentWhenNonZero() {
        let leg = JourneyLeg(label: "Walk", color: "#5B6670", mode: "walking",
                             to: "Monument", toLat: 51.5112, toLon: -0.0861)
        let coord = leg.walkMarkerCoordinate
        #expect(coord != nil)
        #expect(abs((coord?.latitude ?? 0) - 51.5112) < 0.0001)
    }
}
