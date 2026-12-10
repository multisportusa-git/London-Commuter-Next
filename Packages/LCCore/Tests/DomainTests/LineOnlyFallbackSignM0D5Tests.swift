import Foundation
import Testing
@testable import Domain
import Application

// M0-X-D5-1 (Change 299, P2: a wrong answer shown as right). Replay corpus m0/d5-fallback on the phone: a Jubilee leg North
// Greenwich -> West Ham (path runs north) named only "Stratford Underground Station", and a North Greenwich board with only
// Westbound Stanmore rows. No row matched by name, so `LeaveBy.rows` fell back to the line alone, where a tube row was
// judged by the opposite rule only: "Westbound" is not the opposite of "northbound", so the Stanmore train became the plan's
// train and the hero offered it with Track. On the line-only fallback of a named leg a signed row is now accepted only
// when its sign is one of the leg's own headings (8-point: up to two compass words); with no worked-out heading nothing
// says the row is the leg's, so it is refused (never guess). Review F1: a tube sign follows the line's convention, so the
// RIGHT train can be across the leg too (the Jubilee's Stratford train is "Eastbound" at North Greenwich, the leg runs
// north): such a row cannot be judged by its sign, and the hero says so (`.unjudged`: the planned time and "can't tell
// from the signs which train goes your way"), never a silent "not on the board" and never a guessed train with Track. The
// strict path is unchanged: the d5-hero-unnamed and d5-hero-named corpora (both PASS on the phone) keep the Eastbound
// Stratford hero.

nonisolated(unsafe) private let iso = ISO8601DateFormatter()
/// T: the corpus's `recordedAt` (launch time).
private let base = iso.date(from: "2026-10-22T07:00:00Z")!
private func at(_ seconds: Double) -> String { iso.string(from: base.addingTimeInterval(seconds)) }

private func jubilee(_ direction: String, to destination: String, in minutes: Double, vehicle: String) -> Departure {
    Departure(line: "Jubilee", mode: "tube", platform: "1", direction: direction, destination: destination,
              expectedAt: at(minutes * 60), scheduledAt: at(minutes * 60), secondsToArrive: Int(minutes * 60),
              operatorName: nil, status: nil, vehicleId: vehicle)
}

// The corpus leg: North Greenwich -> Canning Town -> West Ham, about 3.1 km north; headings == ["northbound"].
private let ngToWestHam = [[51.5005, 0.0039], [51.5147, 0.0082], [51.5287, 0.005]]

private func d5Plan(named: Bool, path: [[Double]] = ngToWestHam, mode: String = "tube", line: String = "Jubilee") -> TripPlan {
    TripPlan(routes: [JourneyRoute(durationMinutes: 7, departureTime: at(8 * 60), arrivalTime: at(15 * 60), legs: [
        JourneyLeg(label: line, color: "#A0A5A9", mode: mode, from: "North Greenwich Underground Station",
                   to: "West Ham Underground Station", path: path, departureTime: at(8 * 60), lineName: line,
                   directions: named ? ["Stratford Underground Station"] : nil),
    ], transferNote: "no changes", fare: nil)])
}

private let stanmore = [jubilee("Westbound", to: "Stanmore Underground Station", in: 4, vehicle: "312"),
                        jubilee("Westbound", to: "Stanmore Underground Station", in: 9, vehicle: "320")]
private let stratford = [jubilee("Eastbound", to: "Stratford Underground Station", in: 6, vehicle: "305"),
                         jubilee("Eastbound", to: "Stratford Underground Station", in: 10, vehicle: "311"),
                         jubilee("Eastbound", to: "Stratford Underground Station", in: 14, vehicle: "318")]

private func rows(_ departures: [Departure], _ plan: TripPlan, now: Date = base) -> (rows: [LeaveBy.Row], unmatchedFallback: Bool) {
    LeaveBy.rows(departures: departures, plan: plan, hasDestination: true, walk: nil, earliest: nil, showAll: false, now: now)
}

@Suite("M0-X-D5-1: the line-only fallback never takes a row signed another way than the leg")
struct LineOnlyFallbackSignM0D5Tests {
    @Test func theCorpusLegReallyHeadsNorth() {
        let leg = d5Plan(named: true).routes[0].legs[0]
        #expect(TripPlan.headings(of: leg) == ["northbound"])
    }

    // d5-fallback: the defect.
    @Test func aWestboundStanmoreRowIsNotThePlansTrainOnTheFallbackOfANorthboundNamedLeg() {
        let plan = d5Plan(named: true)
        for row in stanmore {
            #expect(plan.route(for: row) == nil, "strict: Stanmore is not the plan's Stratford")
            #expect(plan.route(for: row, lineOnly: true) == nil, "line-only: Westbound is not the leg's northbound")
        }
    }

    @Test func d5FallbackBoardSaysTheSignCannotBeJudgedNotAStanmoreHero() {
        let plan = d5Plan(named: true)
        let result = rows(stanmore, plan)
        #expect(result.unmatchedFallback, "nothing on the board is tied to the plan")
        #expect(result.rows.allSatisfy { $0.route == nil })
        #expect(stanmore.allSatisfy(plan.signUnjudged), "a tube sign across the leg cannot be judged")
        #expect(LeaveBy.heroRow(in: result.rows, hasDestination: true, plan: plan) == nil, "no Track for a Stanmore train")
        guard case .unjudged(let line, let when?) = LeaveBy.fallback(rows: result.rows, plan: plan, hasDestination: true, now: base) else {
            Issue.record("expected the planned time with 'can't tell from the signs'"); return
        }
        #expect(line == "Jubilee")
        #expect(when == base.addingTimeInterval(8 * 60), "the planned boarding, T+8 min")
    }

    @Test func d5FallbackAfterThePlannedTimeSaysThePlannedTimeHasPassed() {
        let plan = d5Plan(named: true)
        let later = base.addingTimeInterval(10 * 60)
        let result = rows(stanmore, plan, now: later)
        #expect(LeaveBy.heroRow(in: result.rows, hasDestination: true, plan: plan) == nil)
        guard case .unjudged(let line, nil) = LeaveBy.fallback(rows: result.rows, plan: plan, hasDestination: true, now: later) else {
            Issue.record("expected the planned-time-passed note that still says the signs can't be judged"); return
        }
        #expect(line == "Jubilee")
    }

    // Review F1: the RIGHT tube train whose sign does not follow the leg's geography is not refused silently.
    @Test func aNamedJubileeLegWithOnlyEastboundPlaceholderRowsSaysItCannotTellNotNotOnTheBoard() {
        // TfL's "Check Front of Train" placeholder (common on the Jubilee): no name match, so the line-only fallback runs.
        // Eastbound is the right train's sign here, but it is across the northbound leg, as Westbound is.
        let plan = d5Plan(named: true)
        let board = [jubilee("Eastbound", to: "Check Front of Train", in: 5, vehicle: "401"),
                     jubilee("Eastbound", to: "Check Front of Train", in: 11, vehicle: "402")]
        #expect(board.allSatisfy { plan.route(for: $0, lineOnly: true) == nil }, "not taken as the plan's train (no guess)")
        #expect(board.allSatisfy(plan.signUnjudged))
        let result = rows(board, plan)
        #expect(result.unmatchedFallback)
        #expect(result.rows.count == 2, "both trains stay listed")
        #expect(LeaveBy.heroRow(in: result.rows, hasDestination: true, plan: plan) == nil)
        guard case .unjudged(let line, let when?) = LeaveBy.fallback(rows: result.rows, plan: plan, hasDestination: true, now: base) else {
            Issue.record("expected 'can't tell from the signs', not a silent NEXT ON YOUR PLAN"); return
        }
        #expect(line == "Jubilee")
        #expect(when == base.addingTimeInterval(8 * 60))
    }

    @Test func aPiccadillyEastboundShortWorkingOnANamedNorthboundLegSaysItCannotTell() {
        // King's Cross -> Arnos Grove runs north and is signed Eastbound; the planner named Cockfosters, the board shows a
        // short working the planner did not list.
        let kingsCrossToArnosGrove = [[51.5308, -0.1240], [51.6164, -0.1334]]
        let plan = TripPlan(routes: [JourneyRoute(durationMinutes: 20, departureTime: at(8 * 60), arrivalTime: at(28 * 60), legs: [
            JourneyLeg(label: "Piccadilly", color: "#000", mode: "tube", from: "King's Cross St. Pancras", to: "Arnos Grove",
                       path: kingsCrossToArnosGrove, departureTime: at(8 * 60), lineName: "Piccadilly",
                       directions: ["Cockfosters Underground Station"]),
        ], transferNote: "", fare: nil)])
        let row = Departure(line: "Piccadilly", mode: "tube", platform: "1", direction: "Eastbound",
                            destination: "Wood Green Underground Station", expectedAt: at(300), scheduledAt: at(300),
                            secondsToArrive: 300, operatorName: nil, status: nil)
        #expect(plan.route(for: row) == nil)
        #expect(plan.route(for: row, lineOnly: true) == nil)
        #expect(plan.signUnjudged(row))
        let result = rows([row], plan)
        guard case .unjudged(let line, _) = LeaveBy.fallback(rows: result.rows, plan: plan, hasDestination: true, now: base) else {
            Issue.record("expected 'can't tell from the signs'"); return
        }
        #expect(line == "Piccadilly")
    }

    @Test func aGeographySignedRowAcrossAKnownHeadingIsJudgedAndGivesThePlainNote() {
        // DLR signs by geography: Westbound on a north leg is judged not the leg's, so the plain planned note stays.
        let plan = d5Plan(named: true, mode: "dlr", line: "DLR")
        let across = Departure(line: "DLR", mode: "dlr", platform: "1", direction: "Westbound", destination: "Bank",
                               expectedAt: at(300), scheduledAt: at(300), secondsToArrive: 300, operatorName: nil, status: nil)
        #expect(!plan.signUnjudged(across))
        let result = rows([across], plan)
        guard case .planned(let line, _?) = LeaveBy.fallback(rows: result.rows, plan: plan, hasDestination: true, now: base) else {
            Issue.record("expected the plain planned note"); return
        }
        #expect(line == "DLR")
    }

    @Test func aSignedRowOnALegWithNoWorkedOutHeadingCannotBeJudged() {
        let dlr = d5Plan(named: true, path: [], mode: "dlr", line: "DLR")
        let row = Departure(line: "DLR", mode: "dlr", platform: "1", direction: "Northbound", destination: "Stratford",
                            expectedAt: at(300), scheduledAt: at(300), secondsToArrive: 300, operatorName: nil, status: nil)
        #expect(dlr.route(for: row, lineOnly: true) == nil)
        #expect(dlr.signUnjudged(row))
    }

    @Test func theUnjudgedNoteSaysItCannotTellAndKeepsThePlannedTime() {
        let full = CopyKey.commuteHeroSignUnjudged.text(.full, ["line": "Jubilee", "time": "07:08"])
        #expect(full.contains("Jubilee at 07:08"), "\(full)")
        #expect(full.contains("Can't tell from the signs"), "\(full)")
        let passed = CopyKey.commuteHeroSignUnjudgedPassed.text(.spoken, ["line": "Jubilee"])
        #expect(passed.contains("every planned time has passed"), "\(passed)")
        #expect(passed.contains("can't tell from the platform signs"), "\(passed)")
    }

    // d5-hero-named and d5-hero-unnamed: what passed on the phone stays.
    @Test func d5HeroNamedKeepsTheEastboundStratfordTrainAndNeverTheStanmoreRows() {
        let plan = d5Plan(named: true)
        let result = rows(stanmore + stratford, plan)
        #expect(!result.unmatchedFallback)
        let hero = LeaveBy.heroRow(in: result.rows, hasDestination: true, plan: plan)
        #expect(hero?.departure.vehicleId == "305", "the +6 Stratford train")
        #expect(hero?.departure.direction == "Eastbound")
        #expect(result.rows.allSatisfy { $0.departure.destination.hasPrefix("Stratford") }, "Stanmore rows are never the plan's")
    }

    @Test func d5HeroUnnamedKeepsTheEastboundStratfordTrain() {
        let plan = d5Plan(named: false)
        let result = rows(stratford, plan)
        #expect(!result.unmatchedFallback)
        let hero = LeaveBy.heroRow(in: result.rows, hasDestination: true, plan: plan)
        #expect(hero?.departure.vehicleId == "305")
        #expect(hero?.route != nil)
    }

    // Edges of the rule.
    @Test func mechanics_aRowSignedOneOfTheLegsHeadingsIsStillTakenOnTheFallback() {
        // The rule's mechanics only (review F3): the Jubilee is NOT signed Northbound at North Greenwich, so this row does
        // not exist there; its real right-way row (Eastbound) cannot be judged (see the F1 tests above).
        let plan = d5Plan(named: true)
        #expect(plan.route(for: jubilee("Northbound", to: "Canning Town Underground Station", in: 5, vehicle: "9"), lineOnly: true) != nil)
        #expect(!plan.signUnjudged(jubilee("Northbound", to: "Canning Town Underground Station", in: 5, vehicle: "9")))
    }

    @Test func aGeographySignedRowTheLegsWayIsTakenOnTheFallback() {
        // The realistic right-way case: a DLR short working signed by geography, Northbound on a north leg.
        let plan = d5Plan(named: true, mode: "dlr", line: "DLR")
        let row = Departure(line: "DLR", mode: "dlr", platform: "1", direction: "Northbound", destination: "Canning Town",
                            expectedAt: at(300), scheduledAt: at(300), secondsToArrive: 300, operatorName: nil, status: nil)
        #expect(plan.route(for: row, lineOnly: true) != nil)
    }

    @Test func aSignedRowIsRefusedOnTheFallbackWhenTheLegHasNoWorkedOutHeading() {
        // No path (or a closed one): nothing says which way the leg runs, so the fallback does not guess.
        let plan = d5Plan(named: true, path: [])
        #expect(plan.route(for: stanmore[0], lineOnly: true) == nil)
    }

    @Test func aGeographicModeAcrossRowIsRefusedOnTheFallbackOfANamedLegToo() {
        // DLR signs by geography: a Westbound row is not the way north, by name or by line.
        let plan = d5Plan(named: true, mode: "dlr", line: "DLR")
        let across = Departure(line: "DLR", mode: "dlr", platform: "1", direction: "Westbound", destination: "Bank",
                               expectedAt: at(300), scheduledAt: at(300), secondsToArrive: 300, operatorName: nil, status: nil)
        #expect(plan.route(for: across, lineOnly: true) == nil)
    }
}
