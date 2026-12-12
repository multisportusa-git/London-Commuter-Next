import Foundation
import Testing
@testable import Domain

// R260 (P2, JB agreed 21 Oct 00:1x). `TripPlan.headings(of:)` read a closed path (first point == last point) as both
// bounds true, so a loop leg worked out "eastbound" AND "northbound" from nothing, and `route(for:)` then refused the
// row the official sign names. A closed path has no worked-out heading: the sign decides, and with neither the app
// says nothing rather than a wrong direction. An open path is unchanged.

nonisolated(unsafe) private let iso = ISO8601DateFormatter()
private let base = iso.date(from: "2026-10-21T07:00:00Z")!
private func at(_ seconds: Double) -> String { iso.string(from: base.addingTimeInterval(seconds)) }

private func leg(_ path: [[Double]], line: String = "Circle", mode: String = "tube") -> JourneyLeg {
    JourneyLeg(label: line, color: "#000", mode: mode, from: "A", to: "B", path: path, departureTime: at(300),
               lineName: line, directions: nil)
}

private func row(_ line: String, mode: String = "tube", direction: String, to destination: String) -> Departure {
    Departure(line: line, mode: mode, platform: "2", direction: direction, destination: destination,
              expectedAt: at(300), scheduledAt: at(300), secondsToArrive: 300, operatorName: nil, status: nil)
}

private func plan(_ path: [[Double]], line: String = "Circle", mode: String = "tube") -> TripPlan {
    TripPlan(routes: [JourneyRoute(durationMinutes: 20, departureTime: at(300), arrivalTime: at(1500),
                                   legs: [leg(path, line: line, mode: mode)], transferNote: "", fare: nil)])
}

// Aldgate -> Tower Hill -> ... round the loop -> Aldgate: the leg ends where it began.
private let aldgateLoop = [[51.5143, -0.0755], [51.5098, -0.0766], [51.5107, -0.1273], [51.5029, -0.1337],
                           [51.5117, -0.0889], [51.5143, -0.0755]]
private let sameTwice = [[51.5, 0.0], [51.5, 0.0]]

@Suite("R260: a closed path has no worked-out heading")
struct ClosedPathHeadingR260Tests {
    @Test func aPathThatEndsWhereItStartedHasNoHeading() {
        #expect(TripPlan.headings(of: leg(sameTwice)).isEmpty)
        #expect(TripPlan.headings(of: leg(aldgateLoop)).isEmpty)
    }

    @Test func aPathWhoseEndsAreAMetreApartHasNoHeading() {
        let nearlyClosed = [[51.5, 0.0], [51.51, 0.01], [51.500004, 0.000004]]
        #expect(TripPlan.headings(of: leg(nearlyClosed)).isEmpty)
    }

    @Test func aNonFinitePathHasNoHeading() {
        #expect(TripPlan.headings(of: leg([[51.5, 0.0], [Double.nan, 0.1]])).isEmpty)
    }

    @Test func openPathsAreUnchanged() {
        #expect(TripPlan.headings(of: leg([[51.5, 0.0], [51.5, 0.1]])) == ["eastbound"])
        #expect(Set(TripPlan.headings(of: leg([[51.53, -0.13], [51.505, -0.086]]))) == ["eastbound", "southbound"])
        #expect(TripPlan.headings(of: JourneyLeg(label: "x", color: "")).isEmpty)
    }

    @Test func circleViaTowerHillSignedEastboundMatchesOnAClosedLeg() {
        let p = plan(aldgateLoop)
        #expect(p.services.first?.headings.isEmpty == true)
        #expect(p.route(for: row("Circle", direction: "Eastbound", to: "Hammersmith")) != nil)
        #expect(p.route(for: row("Circle", direction: "Westbound", to: "Edgware Road")) != nil)
    }

    @Test func aClosedBusLegAcceptsAnyCompassWordItHasNothingToJudgeBy() {
        let p = plan(sameTwice, line: "54", mode: "bus")
        #expect(p.route(for: row("54", mode: "bus", direction: "Eastbound", to: "Woolwich")) != nil)
        #expect(p.route(for: row("54", mode: "bus", direction: "Northbound", to: "Woolwich")) != nil)
    }

    @Test func anOpenWestboundLegStillRefusesAnEastboundRow() {
        let p = plan([[51.5, 0.1], [51.5, 0.0]], line: "54", mode: "bus")
        #expect(p.route(for: row("54", mode: "bus", direction: "Eastbound", to: "Woolwich")) == nil)
    }
}
