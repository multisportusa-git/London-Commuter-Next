@testable import Presentation
@testable import Application
@testable import Domain
@testable import TestSupport
import Foundation
import Testing

// Change 353 (J10): platform boarding line reads like the station sign.
// Defect: app showed "District line, Upminster, Eastbound, Platform 2";
// sign says "District and Circle lines, Eastbound platform 2, Tower Hill".
// Fix: when alsoLines is present on a tube row, combine the line names and show them on the
// platform view/group heading; expose the wire `towards` field for tube platforms.

private func districtCircleRow() -> String {
    #"""
    {"line":"District","mode":"tube","platform":"2","direction":"Eastbound",
     "destination":"Upminster Underground Station",
     "expectedAt":"2026-10-12T07:04:00Z","scheduledAt":"2026-10-12T07:04:00Z","secondsToArrive":240,"vehicleId":"041",
     "alsoLines":["Circle"],"towards":"Tower Hill",
     "directionLabel":{"sign":"Eastbound","heading":"E","headingBasis":"destination","bearingDeg":90}}
    """#
}

@Suite("Platform boarding line reads like the station sign (J10, Change 353)")
struct PlatformSignageJ10Tests {
    // PlatformViewModel.lines combines the primary line with alsoLines into the official sign label.
    @Test func districtAndCirclePlatformLinesLabelCombinesAlsoLines() throws {
        let m = try busBoard(districtCircleRow())
        let view = try #require(m.platformView("2"))
        #expect(view.lines?.value == "District and Circle")
    }

    // PlatformViewModel.towards surfaces the wire `towards` field for tube platforms.
    @Test func tubePlatformTowardsFromWireField() throws {
        let m = try busBoard(districtCircleRow())
        let view = try #require(m.platformView("2"))
        #expect(view.towards?.value == "Tower Hill")
    }

    // The platform group heading must not include the row's destination when alsoLines is present.
    @Test func platformGroupHeadingDropsDestinationForTubePlatform() throws {
        let m = try busBoard(districtCircleRow())
        let heading = try #require(m.platformGroups.first?.heading.text())
        #expect(!heading.contains("Upminster"), "destination must not appear in platform heading: \(heading)")
    }

    // The platform group heading must include the combined line names.
    @Test func platformGroupHeadingShowsLinesForTubePlatform() throws {
        let m = try busBoard(districtCircleRow())
        let heading = try #require(m.platformGroups.first?.heading.text())
        #expect(heading.contains("District and Circle"), "combined lines label must appear in heading: \(heading)")
    }

    // A single-line tube platform has no lines label (nothing to combine).
    @Test func singleLineTubePlatformLinesIsNil() throws {
        let m = try busBoard(jubileeEastbound)
        let view = try #require(m.platformView("2"))
        #expect(view.lines == nil, "no alsoLines → lines label is nil")
    }

    // A bus stop is never given a lines label regardless of wire content.
    @Test func busStopLinesIsNil() throws {
        let m = try busBoard(nadine486)
        let view = try #require(m.platformView("M"))
        #expect(view.lines == nil, "bus stop has no platform lines label")
        #expect(view.towards == nil, "bus stop has no towards")
    }

    // Three line names join with "and" and no Oxford comma.
    @Test func threeLineNamesJoinWithoutOxfordComma() {
        #expect(BoardModel.platformLinesLabel(["District", "Circle", "Hammersmith & City"]) == "District, Circle and Hammersmith & City")
    }

    // A tube row with no towards field yields nil towards on the view.
    @Test func missingTowardsIsNil() throws {
        let m = try busBoard(#"""
        {"line":"District","mode":"tube","platform":"2","direction":"Eastbound",
         "destination":"Upminster Underground Station",
         "expectedAt":"2026-10-12T07:04:00Z","scheduledAt":"2026-10-12T07:04:00Z","secondsToArrive":240,"vehicleId":"041",
         "alsoLines":["Circle"],
         "directionLabel":{"sign":"Eastbound","heading":"E","headingBasis":"destination","bearingDeg":90}}
        """#)
        let view = try #require(m.platformView("2"))
        #expect(view.towards == nil, "no towards field → towards is nil")
    }

    // The platform view title is "Platform 2", never the destination.
    @Test func platformTitleIsNotDestination() throws {
        let m = try busBoard(districtCircleRow())
        let view = try #require(m.platformView("2"))
        #expect(!view.title.text().contains("Upminster"), "title is the platform phrase, not the destination")
    }
}
