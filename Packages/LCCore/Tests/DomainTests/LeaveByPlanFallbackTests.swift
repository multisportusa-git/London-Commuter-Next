import Foundation
import Testing
import Application
@testable import Domain

// Change 141 (R68, 15 Oct 01:20, build 9fedb9f+). Commute tab, Nadine Street -> Charlton: the journey card planned
// "01:23-01:57, 486 -> N472, change at Anchor and Hope Lane" and TfL listed the 486 at Nadine Street stop M due 01:23,
// yet the Leave-by panel said "NOTHING TO CATCH RIGHT NOW · No live departures towards Charlton from Nadine Street".
// The 486 was matched to the plan's first leg, but with a 10 minute walk it was Too tight, `best` found nothing
// catchable, and the hero's last branch said there were no live departures at all. These tests failed on the code
// before the fix (stub `fallback` returning `.nothing`; /tmp/claude-503/c141-failed-first.txt).

nonisolated(unsafe) private let iso = ISO8601DateFormatter()
/// 15 Oct 2026 01:20 London (00:20 UTC).
private let base = iso.date(from: "2026-10-15T00:20:00Z")!
private func at(_ seconds: Double) -> String { iso.string(from: base.addingTimeInterval(seconds)) }

private func bus(_ line: String, to destination: String, in seconds: Double, status: String? = nil,
                 direction: String = "") -> Departure {
    Departure(line: line, mode: "bus", platform: "M", direction: direction, destination: destination,
              expectedAt: at(seconds), scheduledAt: at(seconds), secondsToArrive: Int(seconds), operatorName: nil, status: status)
}

/// The card's plan: 486 from Nadine Street (stop M) to Anchor and Hope Lane, walk, N472 to Charlton.
private func twoLegPlan(boardIn seconds: Double = 180) -> JourneyRoute {
    JourneyRoute(durationMinutes: 34, departureTime: at(seconds), arrivalTime: at(seconds + 34 * 60), legs: [
        JourneyLeg(label: "486", color: "#DC241F", mode: "bus", from: "Nadine Street", to: "Anchor and Hope Lane",
                   path: [[51.4887, 0.0304], [51.4920, 0.0290]], departureTime: at(seconds), lineName: "486",
                   directions: ["North Greenwich Station"], fromId: "490010146N", fromLat: 51.4887, fromLon: 0.0304,
                   toLat: 51.4920, toLon: 0.0290),
        JourneyLeg(label: "Walk", color: "", mode: "walking", durationMinutes: 1),
        JourneyLeg(label: "N472", color: "#DC241F", mode: "bus", from: "Anchor and Hope Lane", to: "Charlton",
                   path: [[51.4920, 0.0290], [51.4866, 0.0314]], departureTime: at(seconds + 20 * 60), lineName: "N472",
                   directions: ["Thamesmead, Nathan Way"]),
        JourneyLeg(label: "Walk", color: "", mode: "walking", durationMinutes: 3),
    ], transferNote: "1 change", fare: nil)
}

/// A direct train: Charlton to Woolwich Arsenal on Southeastern (towards Dartford).
private func directPlan(boardIn seconds: Double) -> JourneyRoute {
    JourneyRoute(durationMinutes: 6, departureTime: at(seconds), arrivalTime: at(seconds + 360), legs: [
        JourneyLeg(label: "Southeastern", color: "#000", mode: "national-rail", from: "Charlton", to: "Woolwich Arsenal",
                   path: [[51.4866, 0.0314], [51.4900, 0.0690]], departureTime: at(seconds), lineName: "Southeastern",
                   directions: ["Dartford"]),
    ], transferNote: "", fare: nil)
}

private func train(to destination: String, in seconds: Double) -> Departure {
    Departure(line: "Southeastern", mode: "national-rail", platform: "1", direction: "", destination: destination,
              expectedAt: at(seconds), scheduledAt: at(seconds), secondsToArrive: Int(seconds), operatorName: nil, status: nil)
}

private let tenMinuteWalk = WalkEstimate(seconds: 600, metres: 670, routed: true)

private func rows(_ d: [Departure], _ plan: TripPlan, walk: WalkEstimate?) -> [LeaveBy.Row] {
    LeaveBy.rows(departures: d, plan: plan, hasDestination: true, walk: walk, earliest: nil, showAll: false, now: base).rows
}

extension TripPlanning {
@Suite("Commute Leave-by follows the planned journey's first leg (R68, Change 141)")
struct LeaveByPlanFallbackTests {
    @Test func theFirstLegBusOnTheBoardIsOfferedNotNothingToCatch() throws {
        // The field case: 01:20, the 486 due 01:23, a 10 minute walk to stop M.
        let plan = TripPlan(routes: [twoLegPlan()])
        let the486 = bus("486", to: "North Greenwich", in: 180)
        let r = rows([the486, bus("486", to: "Bexleyheath, Town Centre", in: 240)], plan, walk: tenMinuteWalk)
        let row = try #require(r.first { $0.id == the486.id }, "the first leg's bus is on the board")
        #expect(row.route != nil, "matched to the plan's first leg (line and direction), not to a direct service")
        #expect(LeaveBy.best(in: r, requireRoute: true, hasDestination: true, plan: plan) == nil,
                "the walk can't make it, so there is nothing to aim for")
        guard case .onBoard(let shown) = LeaveBy.fallback(rows: r, plan: plan, hasDestination: true, now: base) else {
            Issue.record("the panel said nothing to catch while the plan's 486 was live on the board")
            return
        }
        #expect(shown.id == the486.id, "it shows the plan's 486, never the 486 the other way")
    }

    @Test func theFirstLegBusIsTheHeroWhenItCanBeCaught() {
        // Location off, or a walk that makes it: the plan's first leg is the hero, as a direct service would be.
        let plan = TripPlan(routes: [twoLegPlan(boardIn: 900)])
        let the486 = bus("486", to: "North Greenwich", in: 900)
        #expect(LeaveBy.best(in: rows([the486], plan, walk: nil), requireRoute: true, hasDestination: true, plan: plan)?.id
                == the486.id)
        #expect(LeaveBy.best(in: rows([the486], plan, walk: tenMinuteWalk), requireRoute: true, hasDestination: true,
                             plan: plan)?.id == the486.id)
    }

    @Test func aDirectServiceStillWorks() {
        // R193 (Change 194): a National Rail row is the plan's train at its time and the way it runs (Dartford placed).
        let saved = TripPlan.terminusCoordinates
        defer { TripPlan.terminusCoordinates = saved }
        TripPlan.terminusCoordinates[TripPlan.placeKey("Dartford")] = .init(latitude: 51.4467, longitude: 0.2188)
        let plan = TripPlan(routes: [directPlan(boardIn: 900)])
        let dartford = train(to: "Dartford", in: 900)
        let r = rows([train(to: "London Cannon Street", in: 600), dartford], plan, walk: tenMinuteWalk)
        #expect(LeaveBy.best(in: r, requireRoute: true, hasDestination: true, plan: plan)?.id == dartford.id)
        // Too tight for the walk: shown as it is, not "nothing to catch". The plan is for that train (R193: a National
        // Rail row is the planned one only at the planned time).
        let tight = train(to: "Dartford", in: 300)
        let tightPlan = TripPlan(routes: [directPlan(boardIn: 300)])
        let rt = rows([tight], tightPlan, walk: tenMinuteWalk)
        #expect(LeaveBy.best(in: rt, requireRoute: true, hasDestination: true, plan: tightPlan) == nil)
        guard case .onBoard(let shown) = LeaveBy.fallback(rows: rt, plan: tightPlan, hasDestination: true, now: base) else {
            Issue.record("a direct train on the board, too tight, was reported as nothing to catch")
            return
        }
        #expect(shown.id == tight.id)
    }

    @Test func nothingLiveNeverContradictsThePlan() {
        let route = twoLegPlan()
        let plan = TripPlan(routes: [route])
        // Nothing on the board, or only the other direction, or only a bus that has gone: the plan's next ride is
        // named with its planned time, not "no departures".
        for board in [[], [bus("486", to: "Bexleyheath, Town Centre", in: 240)], [bus("486", to: "North Greenwich", in: -300)]] {
            let r = rows(board, plan, walk: tenMinuteWalk)
            guard case .planned(let line, let when) = LeaveBy.fallback(rows: r, plan: plan, hasDestination: true, now: base) else {
                Issue.record("board \(board.map(\.destination)): the panel contradicted the plan")
                continue
            }
            #expect(line == "486")
            #expect(when == route.plannedBoarding)
        }
        // The plan's time has long gone: name the line, never a time in the past as if it were to come.
        let stale = TripPlan(routes: [twoLegPlan(boardIn: -1800)])
        guard case .planned(let line, let when) = LeaveBy.fallback(rows: [], plan: stale, hasDestination: true, now: base) else {
            Issue.record("a stale plan was reported as nothing to catch")
            return
        }
        #expect(line == "486" && when == nil)
    }

    @Test func noPlanAndNothingLiveIsStillNothing() {
        guard case .nothing = LeaveBy.fallback(rows: [], plan: .empty, hasDestination: true, now: base) else {
            Issue.record("no plan, nothing live: nothing to catch")
            return
        }
        guard case .nothing = LeaveBy.fallback(rows: [], plan: .empty, hasDestination: false, now: base) else {
            Issue.record("station board, nothing live: nothing to catch")
            return
        }
    }

    @Test func aCancelledPlanBusIsShownAsItIsNotAsNotYetLive() {
        let plan = TripPlan(routes: [twoLegPlan()])
        let cancelled = bus("486", to: "North Greenwich", in: 180, status: "Cancelled")
        let r = rows([cancelled], plan, walk: nil)
        #expect(LeaveBy.best(in: r, requireRoute: true, hasDestination: true, plan: plan) == nil)
        guard case .onBoard(let shown) = LeaveBy.fallback(rows: r, plan: plan, hasDestination: true, now: base) else {
            Issue.record("a cancelled plan bus must be shown cancelled, not as 'not yet live'")
            return
        }
        #expect(shown.isCancelled)
    }

    @Test func anUnrelatedServiceIsNeverOfferedForATrip() {
        // Unmatched fallback rows (another line entirely) are not the trip's departure.
        let plan = TripPlan(routes: [twoLegPlan()])
        let r = rows([bus("177", to: "Thamesmead", in: 180)], plan, walk: tenMinuteWalk)
        guard case .planned(let line, _) = LeaveBy.fallback(rows: r, plan: plan, hasDestination: true, now: base) else {
            Issue.record("the 177 was offered for a trip whose plan starts on the 486")
            return
        }
        #expect(line == "486")
    }

    @Test func aTripWithNoPlanNeverOffersWhateverIsOnTheBoard() {
        // The planner failed or has not answered: nothing ties a board row to the trip, so none is offered as the
        // trip's departure.
        let r = rows([bus("177", to: "Thamesmead", in: 180)], .empty, walk: tenMinuteWalk)
        guard case .nothing = LeaveBy.fallback(rows: r, plan: .empty, hasDestination: true, now: base) else {
            Issue.record("with no plan, an unrelated bus was offered for the trip")
            return
        }
    }

    @Test func aStationBoardWithEveryTrainTooTightNamesTheNextOne() {
        // The same lie on a plain station board: "No live departures from this station" while trains were listed.
        let near = train(to: "Dartford", in: 300)
        let r = LeaveBy.rows(departures: [near], plan: .empty, hasDestination: false, walk: tenMinuteWalk, earliest: nil,
                             showAll: false, now: base).rows
        guard case .onBoard(let shown) = LeaveBy.fallback(rows: r, plan: .empty, hasDestination: false, now: base) else {
            Issue.record("station board said no departures while one was listed")
            return
        }
        #expect(shown.id == near.id)
    }
}
}

extension TripPlanning {
@Suite("Change 141 review: the fallback hero never reads as a time to act on")
struct LeaveByFallbackReviewTests {
    @Test func aTooTightPlanBusLeadsWithItsStateAndIsNotDrawnAsTheTimeToAct() throws {
        let plan = TripPlan(routes: [twoLegPlan()])
        let the486 = bus("486", to: "North Greenwich", in: 180)
        let row = try #require(rows([the486], plan, walk: tenMinuteWalk).first)
        let copy = LeaveBy.fallbackCopy(row, hasTrip: true, walkMinutes: tenMinuteWalk.minutes)
        #expect(copy.label == "TOO TIGHT · YOUR PLAN'S 486", "the state is in the label")
        #expect(copy.big == DepartureFormatting.clockTime(from: base.addingTimeInterval(180)))
        #expect(!copy.actionable, "drawn muted, not in the LEAVE BY slot's colour")
        #expect(copy.spoken(direction: nil).hasPrefix("Too tight"), "VoiceOver says the state before the time: \(copy.spoken(direction: nil))")
        #expect(copy.note.contains("10 min walk"))
    }

    @Test func aCancelledOrDelayedPlanBusSaysSoInTheLabel() throws {
        let plan = TripPlan(routes: [twoLegPlan()])
        let cancelled = try #require(rows([bus("486", to: "North Greenwich", in: 180, status: "Cancelled")], plan, walk: nil).first)
        let c = LeaveBy.fallbackCopy(cancelled, hasTrip: true, walkMinutes: nil)
        #expect(c.label == "CANCELLED · YOUR PLAN'S 486" && !c.actionable && c.spoken(direction: nil).hasPrefix("Cancelled"))
        let late = LeaveBy.Row(departure: bus("486", to: "North Greenwich", in: 180), route: plan.routes[0], expected: nil,
                               reach: .tooTight, isCancelled: false, timing: .delayed(lastExpected: nil))
        let d = LeaveBy.fallbackCopy(late, hasTrip: true, walkMinutes: nil)
        #expect(d.label == "DELAYED · YOUR PLAN'S 486" && d.spoken(direction: nil).hasPrefix("Delayed"))
    }

    @Test func aStationBoardLabelNamesTheStateAndTheMode() throws {
        let r = LeaveBy.rows(departures: [train(to: "Dartford", in: 300)], plan: .empty, hasDestination: false,
                             walk: tenMinuteWalk, earliest: nil, showAll: false, now: base).rows
        let copy = LeaveBy.fallbackCopy(try #require(r.first), hasTrip: false, walkMinutes: 10)
        #expect(copy.label == "TOO TIGHT · NEXT TRAIN" && !copy.actionable)
    }

    @Test func notOnTheBoardYetNeverComesWithATimeInThePast() {
        // Planned 60 s ago: inside the old 90 s grace, so it said "486 at 01:19, not on the live board yet" at 01:20.
        let plan = TripPlan(routes: [twoLegPlan(boardIn: -60)])
        guard case .planned(let line, let when) = LeaveBy.fallback(rows: [], plan: plan, hasDestination: true, now: base) else {
            Issue.record("expected the plan's line")
            return
        }
        #expect(line == "486")
        #expect(when == nil, "no past time offered as still to come")
    }

    @Test func aRailRowMatchedByLineOnlyIsNotThePlansTrain() {
        // The plan rides Southeastern towards Dartford; the board lists only Southeastern towards London. rows() ties it
        // to the plan by line only (names that don't compare), but it may be the wrong direction: never "YOUR PLAN'S".
        let plan = TripPlan(routes: [directPlan(boardIn: 900)])
        let london = train(to: "London Cannon Street", in: 300)
        let r = rows([london], plan, walk: tenMinuteWalk)
        // Change 152 (R91): this used to be tied by line only. A train with no direction whose terminus is unplaced is
        // now refused outright, so the row is not tied to the plan at all and the hero says NEXT ON YOUR PLAN.
        #expect(r.first?.route == nil, "no line-only match for a train whose way is unknown")
        guard case .planned(let line, _) = LeaveBy.fallback(rows: r, plan: plan, hasDestination: true, now: base) else {
            Issue.record("a line-only match (maybe the wrong direction) was offered as the plan's train")
            return
        }
        #expect(line == "Southeastern")
    }
}
}

extension TripPlanning {
@Suite("Change 141 re-review: no bright placeholder, and the direction is spoken")
struct LeaveByFallbackReReviewTests {
    @Test func aDelayedBusWithNoTimeSaysDelayedInTheBigSlotMuted() {
        let plan = TripPlan(routes: [twoLegPlan()])
        let late = LeaveBy.Row(departure: bus("486", to: "North Greenwich", in: 180), route: plan.routes[0], expected: nil,
                               reach: .unknown, isCancelled: false, timing: .delayed(lastExpected: nil))
        let copy = LeaveBy.fallbackCopy(late, hasTrip: true, walkMinutes: nil)
        #expect(copy.big == "DELAYED", "never a bare --:--")
        #expect(!copy.actionable, "muted, not the time-to-act colour")
    }

    @Test func theSpokenTextGivesTheWorkedOutHeadingWhenNothingIsSigned() throws {
        let plan = TripPlan(routes: [twoLegPlan()])
        let row = try #require(rows([bus("486", to: "North Greenwich", in: 180)], plan, walk: tenMinuteWalk).first)
        let copy = LeaveBy.fallbackCopy(row, hasTrip: true, walkMinutes: 10)
        let said = copy.spoken(direction: copy.direction?.argument?.text(.spoken))
        #expect(said.contains("North Greenwich, heading north, worked out by the app"), "\(said)")
        #expect(said.hasPrefix("Too tight"))
    }

    @Test func theSpokenTextGivesTheSignAsSignedAndNotAlsoTheHeading() throws {
        let plan = TripPlan(routes: [twoLegPlan()])
        let signed = bus("486", to: "North Greenwich", in: 180, direction: "Eastbound")
        let row = LeaveBy.Row(departure: signed, route: plan.routes[0], expected: base.addingTimeInterval(180),
                              reach: .tooTight, isCancelled: false, timing: .due(base.addingTimeInterval(180)))
        let copy = LeaveBy.fallbackCopy(row, hasTrip: true, walkMinutes: 10)
        let said = copy.spoken(direction: copy.direction?.argument?.text(.spoken))
        #expect(said.contains("Eastbound, as signed"), "\(said)")
        #expect(!said.contains("worked out by the app"), "signage alone, never both")
    }

    @Test func noDirectionKnownSaysNone() {
        let row = LeaveBy.Row(departure: train(to: "Dartford", in: 300), route: nil, expected: base.addingTimeInterval(300),
                              reach: .tooTight, isCancelled: false, timing: .due(base.addingTimeInterval(300)))
        let copy = LeaveBy.fallbackCopy(row, hasTrip: false, walkMinutes: 10)
        #expect(copy.direction == nil || copy.direction?.isEmpty == true)
        #expect(copy.spoken(direction: copy.direction?.argument?.text(.spoken)) == copy.spoken(direction: nil))
    }
}
}
