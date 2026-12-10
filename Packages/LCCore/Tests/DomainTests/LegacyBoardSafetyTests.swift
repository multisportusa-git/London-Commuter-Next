import Foundation
import Testing
@testable import Domain

// Cycle 1, legacy safety patch (audit 2026-10-14 E13 and B9). The legacy boards got two ways of telling the rider
// something untrue:
//   E13. The station board left out trains the walk couldn't make, so at Woolwich Arsenal (40 minute walk) the
//        09:11-09:13 trains were not listed and the first row was 09:32 "Too tight".
//   B9.  "Your commuter route only" matched the saved destination's text against the terminus, matched nothing at many
//        stops, and showed "NO DEPARTURES" while trains ran; "grey the rest" greyed every row.
// Each test below failed on the code before the fix (the commit message says how that was proved).

nonisolated(unsafe) private let iso = ISO8601DateFormatter()
private let base = Date(timeIntervalSince1970: 1_791_590_100)
private func at(_ seconds: Double) -> String { iso.string(from: base.addingTimeInterval(seconds)) }

private func dep(_ seconds: Double, to destination: String = "Stratford", line: String = "Jubilee", status: String? = nil,
                 platform: String = "1") -> Departure {
    Departure(line: line, mode: "tube", platform: platform, direction: "", destination: destination,
              expectedAt: at(seconds), scheduledAt: at(seconds), secondsToArrive: Int(seconds), operatorName: nil, status: status)
}

private let longWalk = WalkEstimate(seconds: 40 * 60, metres: 3200, routed: true)
private let shortWalk = WalkEstimate(seconds: 600, metres: 670, routed: true)

private func rows(_ d: [Departure], walk: WalkEstimate?, earliest: Date? = nil, showAll: Bool = false,
                  listedAt: Date? = nil) -> [LeaveBy.Row] {
    LeaveBy.rows(departures: d, plan: .empty, hasDestination: false, walk: walk, earliest: earliest, showAll: showAll,
                 now: base, listedAt: listedAt).rows
}

private func isTooTight(_ row: LeaveBy.Row) -> Bool {
    if case .tooTight = row.reach { return true }
    return false
}

extension TripPlanning {
@Suite("Legacy board: trains the walk can't make stay listed (E13)")
struct UnreachableTrainsListedTests {
    @Test func everyTrainBeyondTheWalkIsListedAsTooTight() {
        // 09:04 at Woolwich Arsenal, 40 minute walk: nothing is catchable, and nothing may be dropped.
        let deps = [dep(420), dep(480), dep(540), dep(1500)]
        let r = rows(deps, walk: longWalk)
        #expect(r.count == 4, "every train listed")
        #expect(r.allSatisfy { isTooTight($0) && !$0.isCatchable }, "all muted as Too tight")
        #expect(r.map(\.id) == deps.map(\.id), "in time order")
        #expect(LeaveBy.best(in: r, requireRoute: false, hasDestination: false, plan: .empty) == nil, "no hero to aim for")
    }

    @Test func aTrainTheWalkCanMakeDoesNotHideTheEarlierOnes() throws {
        // The Woolwich Arsenal case: 09:04, 40 minute walk, trains at 09:11-09:13 and the first one the walk can make
        // later. The early ones were dropped; the board began with the last of them or later.
        let deps = [dep(420), dep(480), dep(540), dep(2700)]
        let r = rows(deps, walk: longWalk)
        try #require(r.count == 4, "the board lists 4 rows")
        #expect(r.map(\.id) == deps.map(\.id), "in time order")
        #expect(isTooTight(r[0]) && isTooTight(r[1]) && isTooTight(r[2]) && r[3].isCatchable)
        #expect(LeaveBy.best(in: r, requireRoute: false, hasDestination: false, plan: .empty)?.id == deps[3].id,
                "the hero stays the first train the walk can make")
    }

    @Test func mixedReachableAndUnreachableKeepsOrderAndTheHero() throws {
        let deps = [dep(300), dep(400), dep(800), dep(1500), dep(2000)]
        let r = rows(deps, walk: shortWalk)
        try #require(r.count == 5, "the board lists 5 rows")
        #expect(r.map(\.id) == deps.map(\.id), "all five, in time order")
        #expect(isTooTight(r[0]) && isTooTight(r[1]) && !r[0].isCatchable && !r[1].isCatchable)
        #expect(r[2].isCatchable && r[3].isCatchable && r[4].isCatchable)
        let all = rows(deps, walk: shortWalk, showAll: true)
        let hero = LeaveBy.best(in: r, requireRoute: false, hasDestination: false, plan: .empty)
        #expect(hero?.id == deps[2].id, "the hero is the first train the walk can make, as before")
        #expect(hero?.id == LeaveBy.best(in: all, requireRoute: false, hasDestination: false, plan: .empty)?.id)
    }

    @Test func aTrainThatHasLeftIsShownLeftAndNeverCatchable() throws {
        let deps = [dep(-300), dep(200), dep(1500)]
        let r = rows(deps, walk: shortWalk)
        try #require(r.count == 3, "the board lists 3 rows")
        #expect(r[0].timing.hasLeft && isTooTight(r[0]) && !r[0].isCatchable, "gone: Left")
        #expect(!r[1].timing.hasLeft && isTooTight(r[1]), "only the walk stops this one: Too tight")
        #expect(r[2].isCatchable)
    }

    @Test func aRunOfLeftTrainsIsTrimmedToTheLastOne() throws {
        // A stale board must not list a long run of "Left".
        let deps = [dep(-900), dep(-800), dep(-700), dep(-600), dep(200), dep(1500)]
        let r = rows(deps, walk: shortWalk)
        try #require(r.count == 3, "the board lists 3 rows")
        #expect(r.map(\.id) == [deps[3].id, deps[4].id, deps[5].id], "the last Left, then the rest")
        #expect(r[0].timing.hasLeft)
    }

    @Test func aBoardWhereEverythingHasLeftShowsOnlyTheLast() {
        let deps = [dep(-900), dep(-800), dep(-700)]
        #expect(rows(deps, walk: nil).map(\.id) == [deps[2].id])
        #expect(rows(deps, walk: longWalk).map(\.id) == [deps[2].id])
    }

    @Test func atTheStopPastTrainsOnAFreshBoardAreTrimmedToTheLast() throws {
        // At the stop a walk can't make a train "too tight"; one 90 s past its time on a fresh board is the only
        // thing that does, and a run of them is noise.
        let stop = WalkEstimate(seconds: 20, metres: 20, routed: false, atStop: true)
        let deps = [dep(-130), dep(-120), dep(-110), dep(30)]
        let r = rows(deps, walk: stop, listedAt: base)
        try #require(r.count == 2, "the board lists 2 rows")
        #expect(r.map(\.id) == [deps[2].id, deps[3].id])
        #expect(r[1].isBoardNow)
    }

    @Test func aCancelledTrainAmongTheUnreachableIsListedCancelled() throws {
        let deps = [dep(200, status: "Cancelled"), dep(300), dep(1500)]
        let r = rows(deps, walk: shortWalk)
        try #require(r.count == 3, "the board lists 3 rows")
        #expect(r[0].isCancelled && !r[0].isCatchable)
        #expect(!r[1].isCancelled && isTooTight(r[1]))
    }

    @Test func aRunOfPastCancelledTrainsIsTrimmedLikeAnyGoneTrain() throws {
        // A cancelled train has no "left" timing, so a stale board kept every past Cancelled row.
        let deps = [dep(-900, status: "Cancelled"), dep(-800, status: "Cancelled"), dep(-700, status: "Cancelled"), dep(200), dep(1500)]
        let r = rows(deps, walk: shortWalk)
        try #require(r.count == 3, "the last gone (cancelled) row, then the rest")
        #expect(r.map(\.id) == [deps[2].id, deps[3].id, deps[4].id])
        #expect(r[0].isCancelled)
    }

    @Test func atTheStopPastCancelledTrainsAreTrimmedToo() throws {
        let stop = WalkEstimate(seconds: 20, metres: 20, routed: false, atStop: true)
        let deps = [dep(-130, status: "Cancelled"), dep(-120, status: "Cancelled"), dep(-110, status: "Cancelled"), dep(30)]
        let r = rows(deps, walk: stop, listedAt: base)
        try #require(r.count == 2, "one gone row, then the train in front of you")
        #expect(r[0].isCancelled && r[1].isBoardNow)
    }

    @Test func aCancelledTrainDueSoonIsNotTrimmed() throws {
        let deps = [dep(-30, status: "Cancelled"), dep(200, status: "Cancelled"), dep(1500)]
        let r = rows(deps, walk: shortWalk)
        #expect(r.count == 3, "not past the 90 s grace yet: still listed")
    }

    @Test func hubDuplicatesAreStillRemoved() throws {
        let d = dep(200)
        let r = rows([d, d, dep(1500)], walk: shortWalk)
        try #require(r.count == 2, "the board lists 2 rows")
        #expect(isTooTight(r[0]) && r[1].isCatchable)
    }

    @Test func noWalkEstimateListsEverything() {
        let deps = [dep(60), dep(200), dep(1500)]
        let r = rows(deps, walk: nil)
        #expect(r.count == 3)
        #expect(r.allSatisfy { if case .unknown = $0.reach { return true } else { return false } })
    }

    @Test func aWalkBeyondWalkableIsIgnored() {
        // 46 minutes is not "walking to the station": leave-by maths would be noise, so nothing is judged.
        let far = WalkEstimate(seconds: 46 * 60, metres: 4000, routed: true)
        let r = rows([dep(60), dep(200), dep(1500)], walk: far)
        #expect(r.count == 3 && r.allSatisfy(\.isCatchable))
    }

    @Test func showAllIsUnchanged() {
        let deps = [dep(-900), dep(-800), dep(300), dep(400), dep(1500)]
        #expect(rows(deps, walk: shortWalk, showAll: true).count == 5)
    }

    @Test func aChangeBoardKeepsTodaysTrimming() throws {
        // `earliest` (still on your way to a change): trains before you arrive keep the old rule.
        let arrive = base.addingTimeInterval(1000)
        let none = rows([dep(100), dep(200), dep(300), dep(400)], walk: shortWalk, earliest: base.addingTimeInterval(10_000))
        #expect(none.count == 3, "nothing reachable yet: the last three show the pattern")
        let some = rows([dep(100), dep(200), dep(300), dep(1200), dep(1300)], walk: shortWalk, earliest: arrive)
        try #require(some.count == 3, "the last train before you arrive, then the ones you can be on")
        guard case .beforeArrival = some[0].reach else { Issue.record("first kept should be before you arrive"); return }
        #expect(some[1].isCatchable)
    }

    @Test func tripBoardListsTheMatchedTrainsTheWalkCantMake() {
        let leg = JourneyLeg(label: "Jubilee", color: "#000", mode: "tube", from: "Here", to: "Stratford",
                             path: [[51.5, 0.0], [51.55, 0.0]], departureTime: at(300), lineName: "Jubilee", directions: ["Stratford"])
        let route = JourneyRoute(durationMinutes: 20, departureTime: at(240), arrivalTime: at(1500), legs: [leg], transferNote: "")
        let plan = TripPlan(routes: [route])
        let deps = [dep(300), dep(400), dep(1500)]
        let r = LeaveBy.rows(departures: deps, plan: plan, hasDestination: true, walk: shortWalk, earliest: nil, showAll: false,
                             now: base).rows
        #expect(r.count == 3, "matched trains the walk can't make are listed too")
    }
}
}

@Suite("Legacy board: the row cap never hides a catchable train (E13)")
struct RowCapTests {
    @Test func aLongWalkAtABusyStationKeepsEveryCatchableRowAfterTheCap() {
        // 25 trains the 40 minute walk can't make, then 5 it can. A plain prefix(20) shows none of the 5.
        let unreachable = (0..<25).map { dep(Double(120 + $0 * 60)) }
        let catchable = (0..<5).map { dep(Double(2800 + $0 * 120)) }
        let r = rows(unreachable + catchable, walk: longWalk)
        #expect(r.count == 30)
        #expect(Array(r.prefix(20)).allSatisfy { !$0.isCatchable }, "why a plain prefix is wrong")
        let shown = LeaveBy.capped(r, limit: 20)
        #expect(shown.filter(\.isCatchable).count == 5, "all five catchable rows survive the cap")
        #expect(shown.first.map(\.id) == r.first.map(\.id))
        #expect(shown.map(\.id) == r.map(\.id), "30 rows: 25 free + 5 counted")
    }

    @Test func theCapStillLimitsTheCatchableRows() {
        let unreachable = (0..<3).map { dep(Double(120 + $0 * 60)) }
        let catchable = (0..<30).map { dep(Double(1500 + $0 * 120)) }
        let shown = LeaveBy.capped(rows(unreachable + catchable, walk: shortWalk), limit: 12)
        #expect(shown.count == 3 + 12, "the three leading unreachable rows are free; 12 more count")
        #expect(shown.filter(\.isCatchable).count == 12)
    }

    @Test func nothingCatchableJustCaps() {
        let r = rows((0..<30).map { dep(Double(120 + $0 * 60)) }, walk: longWalk)
        #expect(LeaveBy.capped(r, limit: 20).count == 20)
        #expect(LeaveBy.capped([], limit: 20).isEmpty)
        #expect(LeaveBy.capped(r, limit: -1).isEmpty)
    }
}

@Suite("Legacy board: route-only never says NO DEPARTURES while trains run (B9)")
struct RouteFilterTests {
    /// The saved route as `AppSettings` holds it: a destination text, a line, either or both.
    struct Saved {
        var destination = ""
        var line = ""
        var hasSavedLine: Bool { !line.isEmpty }
        func isOnSavedLine(_ d: Departure) -> Bool { d.line.localizedCaseInsensitiveCompare(line) == .orderedSame }
        /// Mirrors `AppSettings.isOnRoute`.
        func isOnRoute(_ d: Departure) -> Bool {
            guard !destination.isEmpty || hasSavedLine else { return true }
            var matches = true
            if !destination.isEmpty { matches = matches && d.destination.localizedCaseInsensitiveContains(destination) }
            if hasSavedLine { matches = matches && isOnSavedLine(d) }
            return matches
        }
        /// What ContentView's "Your commuter route only" shows.
        func routeOnly(_ rows: [Departure]) -> (rows: [Departure], note: String?) {
            RouteFilter.apply(rows, isOnRoute: isOnRoute, hasSavedLine: hasSavedLine, isOnLine: isOnSavedLine)
        }
        /// Which rows the "grey the rest" mode greys, as the four board styles decide it.
        func greyed(_ rows: [Departure]) -> [Bool] {
            let anyMine = RouteFilter.anyOnRoute(rows, isOnRoute: isOnRoute)
            return rows.map { RouteFilter.isDimmed(onRoute: isOnRoute($0), anyOnRoute: anyMine) }
        }
    }

    private let board = [dep(300, to: "Stratford", line: "Jubilee"), dep(600, to: "Stanmore", line: "Jubilee"),
                         dep(900, to: "Cockfosters", line: "Piccadilly")]

    @Test func aDestinationTextThatMatchesNoTerminusShowsEveryRowWithTheNote() {
        let r = Saved(destination: "North Greenwich").routeOnly(board)
        #expect(r.rows.map(\.id) == board.map(\.id), "all rows, in order, not an empty board")
        #expect(r.note == "Can't tell which of these are on your route \u{00B7} showing all")
    }

    @Test func someMatchesShowsOnlyTheMatchesAndNoNote() {
        let r = Saved(destination: "Stan").routeOnly(board)
        #expect(r.rows.map(\.id) == [board[1].id])
        #expect(r.note == nil)
    }

    @Test func aSavedLineAndDestinationBothMatchingShowsOnlyThoseRows() {
        let r = Saved(destination: "Stan", line: "Jubilee").routeOnly(board)
        #expect(r.rows.map(\.id) == [board[1].id] && r.note == nil)
    }

    @Test func theSavedLineMatchesButTheDestinationTextDoesNotShowsJustThatLine() {
        // Not every line at the station: the Piccadilly train is not on the route.
        let r = Saved(destination: "North Greenwich", line: "Jubilee").routeOnly(board)
        #expect(r.rows.map(\.id) == [board[0].id, board[1].id])
        #expect(r.note == RouteFilter.lineFallbackNote)
    }

    @Test func aSavedLineAloneMatchesByLine() {
        let r = Saved(line: "Piccadilly").routeOnly(board)
        #expect(r.rows.map(\.id) == [board[2].id] && r.note == nil)
    }

    @Test func aSuspendedSavedLineStaysAnEmptyBoardNotOtherLinesTrains() {
        // Jubilee is saved and suspended; Northern trains run. Showing them as "your route" would hide the suspension.
        let northern = [dep(300, to: "Edgware", line: "Northern"), dep(600, to: "High Barnet", line: "Northern")]
        for saved in [Saved(line: "Jubilee"), Saved(destination: "Stratford", line: "Jubilee")] {
            let r = saved.routeOnly(northern)
            #expect(r.rows.isEmpty && r.note == nil, "today's \"No departures match this filter\"")
        }
    }

    @Test func anEmptyBoardStaysEmptyWithoutANote() {
        for saved in [Saved(destination: "Stan"), Saved(line: "Jubilee"), Saved()] {
            let r = saved.routeOnly([])
            #expect(r.rows.isEmpty && r.note == nil, "NO DEPARTURES stays for a board with no rows")
        }
    }

    @Test func withNoSavedRouteEveryRowIsOnIt() {
        let r = Saved().routeOnly(board)
        #expect(r.rows.count == 3 && r.note == nil)
    }

    @Test func greyTheRestGreysNothingWhenNoRowIsOnTheRoute() {
        #expect(Saved(destination: "North Greenwich").greyed(board) == [false, false, false])
    }

    @Test func greyTheRestStillGreysTheOthersWhenSomeRowsAreOnTheRoute() {
        #expect(Saved(destination: "Stan").greyed(board) == [true, false, true])
        #expect(Saved(line: "Jubilee").greyed(board) == [false, false, true])
    }
}
