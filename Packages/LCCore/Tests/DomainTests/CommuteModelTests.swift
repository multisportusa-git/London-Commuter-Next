import Foundation
import Testing
@testable import Domain
import Application

// Change 169 (Phase B item 3): the Commute model. Failure modes and the test for each:
//   F1 clock crosses the morning/evening switch (noon, the 03:00 switch, the DST Sunday): the morning's plan and board
//      are never shown under the evening trip ......................... CommuteModelDirectionTests
//   F2 clock set back / a manual flip or fix from the future or long ago ... CommuteModelDirectionTests
//   F3 no Home or Work (either, both; a detour still works; nothing written) . CommuteModelSetupTests
//   F4 saved route unplannable -> TfL's fastest, labelled as the fallback .. CommuteModelRouteTests
//   F5 offline with a last good answer and its age; offline with none ....... CommuteModelLiveTests
//   F6 refused board / refused plan: never empty, never a Leave-by from another service . CommuteModelLiveTests
//   F7 app killed and relaunched: loading, never old data as live ........... CommuteModelLiveTests
//   F8 a board polled long ago (pocket, suspended) reads stale, not live .... CommuteModelLiveTests
//   F9 locked: nothing but scrolling responds ............................... CommuteModelLiveTests

private typealias F = CommuteFixtures
private let model = CommuteModel()

private func screen(_ saved: CommuteSaved, _ live: CommuteLive = CommuteLive(), at now: Date, locked: Bool = false) -> CommuteScreen {
    model.screen(CommuteInputs(saved: saved, live: live, now: now, isLocked: locked))
}

/// The live inputs a well-behaved app would hold for `s` after fetching what it asked for.
private func answered(_ s: CommuteScreen, routes: [JourneyRoute], board: [Departure], boardAt: Date, now: Date,
                      followsChosen: Bool = true, walk: WalkEstimate? = F.walk) -> CommuteLive {
    CommuteLive(walk: walk,
                plan: CommuteAnswer(key: s.needs.plan!.key, .fresh(CommutePlanAnswer(routes: routes, followsChosen: followsChosen), asOf: now)),
                board: CommuteAnswer(key: s.needs.board!.id, .fresh(board, asOf: boardAt)))
}

/// One full round: ask, plan with the 486, then ask again so the board is the planner's stop, and answer that.
private func liveRound(_ saved: CommuteSaved, now: Date, boardAt: Date? = nil) -> (CommuteScreen, CommuteLive) {
    let first = screen(saved, at: now)
    let routes = [F.fastest486(now: now)]
    var live = answered(first, routes: routes, board: [], boardAt: now, now: now)
    let second = screen(saved, live, at: now)
    live.board = CommuteAnswer(key: second.needs.board!.id, .fresh(F.busBoard(now: now), asOf: boardAt ?? now))
    return (screen(saved, live, at: now), live)
}

@Suite("CommuteModel direction")
struct CommuteModelDirectionTests {
    @Test("Morning by the clock: Home to Work, the reason says why")
    func morningByClock() {
        let s = screen(F.saved(), at: F.london("08:00"))
        #expect(s.direction == .toWork)
        #expect(s.basis == .clock)
        #expect(s.context?.reason == "Morning")
        #expect(s.header?.chip() == "TO WORK")
        #expect(s.context?.origin == F.home && s.context?.destination == F.work)
        #expect(s.actions.contains(.flip))
        #expect(s.phase == .loading)
    }

    @Test("F1: at noon the trip flips, and the morning's plan and board are not shown under the evening header")
    func noonSwitchDropsMorningAnswers() throws {
        let morning = F.london("11:59")
        let (before, live) = liveRound(F.saved(), now: morning)
        #expect(before.direction == .toWork)
        #expect(before.route != nil)
        guard case .leave = before.hero else { Issue.record("expected a Leave-by before noon"); return }

        let after = screen(F.saved(), live, at: F.london("12:00:30"))
        #expect(after.direction == .toHome)
        #expect(after.context?.reason == "Afternoon")
        #expect(after.context?.origin == F.work)
        #expect(after.route == nil, "the morning's route under the evening trip")
        #expect(after.departures.isEmpty, "the morning's board under the evening trip")
        #expect(after.phase == .loading)
        if case .none = after.hero {} else { Issue.record("hero shows the morning's answer: \(after.hero)") }
        #expect(after.needs.plan?.key != before.needs.plan?.key)
    }

    @Test("F1: the 03:00 switch on the DST Sunday (01:30 happens twice; both are late night, 03:00 GMT is morning)")
    func dstSundaySwitch() {
        let firstPass = F.iso.date(from: "2026-10-25T00:30:00Z")!   // 01:30 BST
        let secondPass = F.iso.date(from: "2026-10-25T01:30:00Z")!  // 01:30 GMT
        let three = F.iso.date(from: "2026-10-25T03:00:00Z")!       // 03:00 GMT
        for at in [firstPass, secondPass] {
            let s = screen(F.saved(), at: at)
            #expect(s.direction == .toHome)
            #expect(s.context?.reason == "Late night")
        }
        #expect(screen(F.saved(), at: three).direction == .toWork)
        #expect(screen(F.saved(), at: three.addingTimeInterval(-1)).direction == .toHome)
    }

    @Test("A flip holds four hours, then the app chooses again")
    func manualHold() {
        let manual = CommuteSaved.Manual(direction: .toHome, setAt: F.london("06:00"))
        let held = screen(F.saved(manual: manual), at: F.london("09:59"))
        #expect(held.direction == .toHome)
        #expect(held.basis == .manual)
        #expect(held.context?.reason == "Your pick")
        let expired = screen(F.saved(manual: manual), at: F.london("10:01"))
        #expect(expired.direction == .toWork)
        #expect(expired.basis == .clock)
    }

    @Test("F2: a flip from the future (clock set back two days) does not hold the direction")
    func clockSetBackDropsFlip() {
        let manual = CommuteSaved.Manual(direction: .toHome, setAt: F.london("08:00", day: "2026-10-17"))
        let s = screen(F.saved(manual: manual), at: F.london("08:00"))
        #expect(s.direction == .toWork)
        #expect(s.basis == .clock)
    }

    @Test("F2: a detour from the future does not outlive its hold either")
    func clockSetBackDropsDetour() {
        let detour = CommuteSaved.Detour(origin: F.work, destination: F.pub, setAt: F.london("08:00", day: "2026-10-17"))
        #expect(screen(F.saved(detour: detour), at: F.london("08:00")).context?.purpose == .commute)
    }

    @Test("F2: a fresh fix near work decides; last night's fix and a NaN fix do not")
    func locationFix() {
        let now = F.london("08:00")
        let nearWork = CommuteFix(latitude: 51.5030, longitude: -0.0190, at: now.addingTimeInterval(-30))
        let s = screen(F.saved(), CommuteLive(location: nearWork), at: now)
        #expect(s.direction == .toHome)
        #expect(s.basis == .location)
        #expect(s.context?.reason == "You're near work")

        let lastNight = CommuteFix(latitude: 51.5030, longitude: -0.0190, at: now.addingTimeInterval(-10 * 3600))
        #expect(screen(F.saved(), CommuteLive(location: lastNight), at: now).direction == .toWork)
        let broken = CommuteFix(latitude: .nan, longitude: .infinity, at: now)
        let b = screen(F.saved(), CommuteLive(location: broken), at: now)
        #expect(b.direction == .toWork)
        #expect(b.basis == .clock)
    }
}

@Suite("CommuteModel setup")
struct CommuteModelSetupTests {
    @Test("F3: no Home and no Work: the first-run screen, nothing to fetch, only Edit places")
    func noPlaces() {
        let s = screen(F.saved(home: nil, work: nil), at: F.london("08:00"))
        #expect(s.phase == .setup(missingHome: true, missingWork: true))
        #expect(s.context == nil)
        #expect(s.needs.plan == nil && s.needs.board == nil)
        #expect(s.actions == [.editPlaces])
        #expect(s.departures.isEmpty)
    }

    @Test("F3: only Work missing: says which, and a saved route alone does not invent a trip")
    func workMissing() {
        let s = screen(F.saved(work: nil, morning: F.morningRoute), at: F.london("08:00"))
        #expect(s.phase == .setup(missingHome: false, missingWork: true))
        #expect(s.context == nil)
    }

    @Test("F3: a one-off trip works without Home and Work; its X ends it")
    func detourWithoutPlaces() {
        let now = F.london("19:00")
        let detour = CommuteSaved.Detour(origin: F.work, destination: F.pub, setAt: now.addingTimeInterval(-600))
        let s = screen(F.saved(home: nil, work: nil, detour: detour), at: now)
        #expect(s.context?.purpose == .detour)
        #expect(s.basis == .detour)
        #expect(s.header?.chip() == "ONE-OFF TRIP")
        #expect(s.actions.contains(.endTrip) && !s.actions.contains(.flip))
        #expect(s.context?.saveSlot == nil, "a detour is never saved as a commute")
    }

    @Test("F3: the model hands back the saved places untouched (it has no way to write them)")
    func neverWritesPlaces() {
        let saved = F.saved(manual: .init(direction: .toHome, setAt: F.london("07:00")))
        let s = screen(saved, at: F.london("08:00"))
        // The trip's ends are the saved places, the right way round for the direction, never swapped into them.
        #expect(s.context?.origin == F.work && s.context?.destination == F.home)
        #expect(saved.home == F.home && saved.work == F.work)
        #expect(s.context?.saveSlot == .evening)
    }
}

@Suite("CommuteModel route")
struct CommuteModelRouteTests {
    @Test("A saved morning route that runs Home to Work is followed and named")
    func savedMorningFollowed() {
        let now = F.london("08:00")
        let saved = F.saved(morning: F.morningRoute)
        let first = screen(saved, at: now)
        #expect(first.context?.chosen == .savedMorning)
        #expect(first.needs.plan?.kind == .chosen(F.morningRoute))
        let s = screen(saved, answered(first, routes: [F.plannedMorning(now: now)], board: [], boardAt: now, now: now), at: now)
        #expect(s.cardLabel() == "Your morning route" && s.card == .following(.savedMorning))
        #expect(s.context?.following == .asChosen)
    }

    @Test("F4: the saved route can't be planned: TfL's fastest is followed and the card says so (R103)")
    func unplannableSavedRoute() {
        let now = F.london("08:00")
        let saved = F.saved(morning: F.morningRoute)
        let first = screen(saved, at: now)
        let live = answered(first, routes: [F.fastest486(now: now)], board: [], boardAt: now, now: now, followsChosen: false)
        let s = screen(saved, live, at: now)
        #expect(s.cardLabel() == RouteSourceLabel.fallback)
        #expect(s.context?.followed == .tflFastest)
        #expect(s.context?.chosen == .savedMorning, "the rider's choice is still what was chosen")
        #expect(s.route != nil)
    }

    @Test("No saved route: TfL's fastest, called that")
    func nothingSaved() {
        let now = F.london("08:00")
        let first = screen(F.saved(), at: now)
        #expect(first.needs.plan?.kind == .fastest)
        let s = screen(F.saved(), answered(first, routes: [F.fastest486(now: now)], board: [], boardAt: now, now: now), at: now)
        #expect(s.cardLabel() == "TfL's fastest" && s.card == .following(.tflFastest))
    }

    @Test("Evening with no evening route: the morning route reversed, named as such")
    func eveningReversed() {
        let s = screen(F.saved(morning: F.morningRoute), at: F.london("18:00"))
        #expect(s.context?.chosen == .morningReversed)
        #expect(s.needs.plan?.kind == .chosen(F.morningRoute.reversed))
        let off = screen(F.saved(morning: F.morningRoute, reverses: false), at: F.london("18:00"))
        #expect(off.context?.chosen == .tflFastest)
    }

    @Test("A saved route between other places than Home and Work is not followed")
    func savedRouteElsewhere() {
        let elsewhere = CommuteSavedRoute(legs: [.init(from: F.pub, to: F.londonBridge, mode: "national-rail")])
        let s = screen(F.saved(morning: elsewhere), at: F.london("08:00"))
        #expect(s.context?.chosen == .tflFastest)
        #expect(s.needs.plan?.kind == .fastest)
    }

    @Test("F4: a picked journey whose legs are lost (pin without its route) plans TfL's fastest, labelled the fallback")
    func pinWithoutLegs() {
        let now = F.london("08:00")
        let pin = ThisTripOverride.Pin(tripKey: ThisTripOverride.key(F.home, F.work), origin: F.busStop, destination: F.work,
                                       setAt: now.addingTimeInterval(-600), oneOff: false)
        let saved = F.saved(pin: pin, pinnedRoute: nil)
        let first = screen(saved, at: now)
        #expect(first.context?.chosen == .pickedForTrip)
        #expect(first.needs.plan?.kind == .fastest)
        let s = screen(saved, answered(first, routes: [F.fastest486(now: now)], board: [], boardAt: now, now: now), at: now)
        #expect(s.cardLabel() == RouteSourceLabel.fallback)
    }

    @Test("A route built for this trip only names its own places, whichever way the commute resolves")
    func thisTripOnly() {
        let now = F.london("09:21")
        let pin = ThisTripOverride.Pin(tripKey: ThisTripOverride.key(F.charltonParkRoad, F.wyndcliffRoad), origin: F.charltonParkRoad,
                                       destination: F.wyndcliffRoad, setAt: now.addingTimeInterval(-60), oneOff: true)
        let built = CommuteSavedRoute(legs: [.init(from: F.charltonParkRoad, to: F.wyndcliffRoad, mode: "bus", line: "380")])
        let s = screen(F.saved(pin: pin, pinnedRoute: built), at: now)
        #expect(s.context?.purpose == .thisTripOnly)
        #expect(s.basis == .thisTripOnly)
        #expect(s.header?.chip() == "ONE-OFF TRIP")
        #expect(s.needs.plan?.kind == .chosen(built))
        #expect(s.needs.board == F.charltonParkRoad)
        #expect(s.actions.contains(.endTrip))
    }

    @Test("The board is the planner's bus stop; an answer for the trip's origin is not that board")
    func boardsAtPlannersStop() {
        let now = F.london("08:00")
        let first = screen(F.saved(), at: now)
        #expect(first.needs.board == F.home)
        let live = answered(first, routes: [F.fastest486(now: now)], board: F.busBoard(now: now), boardAt: now, now: now)
        let s = screen(F.saved(), live, at: now)
        #expect(s.needs.board?.id == F.busStop.id)
        #expect(s.phase == .loading, "Charlton's board shown as the bus stop's")
        #expect(s.departures.isEmpty)
    }
}

@Suite("CommuteModel live")
struct CommuteModelLiveTests {
    @Test("Live: the next 486s, Leave-by for the first catchable, arrival at Work, and every consumer agrees")
    func live() throws {
        let now = F.london("08:00")
        let (s, _) = liveRound(F.saved(), now: now, boardAt: now.addingTimeInterval(-10))
        #expect(s.phase == .live)
        #expect(s.freshness.kind == .live)
        #expect(s.departures.allSatisfy { $0.departure.line == "486" }, "the 472 is not the plan's")
        // A fresh fetch that still lists the 07:54 means it has not left yet (DepartureTiming, listedAt).
        #expect(s.departures.count == 4)
        guard case .leave(let hero) = s.hero else { Issue.record("no Leave-by: \(s.hero)"); return }
        #expect(hero.isLive)
        #expect(hero.when == .leaveAt(now.addingTimeInterval(60)))
        #expect(hero.leaveWords() == "Leave Charlton Church Lane", "the planner's boarding stop, not Home")
        let arrive = try #require(hero.arriveWords())
        #expect(arrive.hasPrefix("Arrive Canary Wharf"))
        #expect(s.actions.isSuperset(of: [.flip, .chooseJourney, .openRow, .refresh]))
        #expect(s.needs.statusLines == ["486"])
        let ctx = try #require(s.context)
        let arrivePlace = hero.arrive?.place
        let drift = ctx.disagreements(header: s.header, card: s.card, heroArrivePlace: arrivePlace)
        #expect(drift.isEmpty)
    }

    @Test("F8: a board fetched five minutes ago (polling stopped) is stale, and so is the Leave-by")
    func agedBoardIsStale() {
        let now = F.london("08:00")
        let (s, _) = liveRound(F.saved(), now: now, boardAt: now.addingTimeInterval(-300))
        #expect(s.phase == .stale(asOf: now.addingTimeInterval(-300)))
        #expect(s.dataAge(now: now) == 300)
        if case .leave(let hero) = s.hero { #expect(!hero.isLive) }
    }

    @Test("F8: a board from a clock that has since moved back ten minutes is not live")
    func clockMovedBack() {
        let now = F.london("08:00")
        let (s, _) = liveRound(F.saved(), now: now, boardAt: now.addingTimeInterval(600))
        #expect(s.freshness.kind == .stale)
    }

    @Test("F5: offline with a last good board: its time, its age, and the 486s that have gone since are gone")
    func offlineWithLastGood() {
        let fetched = F.london("07:40")
        let now = F.london("08:00")
        let (base, live0) = liveRound(F.saved(), now: fetched)
        var live = live0
        live.board = CommuteAnswer(key: base.needs.board!.id, .offline(lastGood: F.busBoard(now: fetched), since: fetched))
        let s = screen(F.saved(), live, at: now)
        #expect(s.phase == .offline(lastGoodAt: fetched))
        #expect(s.dataAge(now: now) == 1200)
        #expect(s.freshness.kind == .offline)
        // 07:47 and 07:55 have gone (07:34 had already); only the 08:03 is ahead.
        let ahead = s.departures.filter { !$0.timing.hasLeft }
        #expect(ahead.count == 1)
        if case .leave(let hero) = s.hero { #expect(!hero.isLive && hero.asOf == fetched) }
    }

    @Test("F5: offline with nothing held: no rows, and the hero falls to the plan's next ride by the timetable")
    func offlineNothingHeld() {
        let now = F.london("08:00")
        let (base, live0) = liveRound(F.saved(), now: now)
        var live = live0
        live.board = CommuteAnswer(key: base.needs.board!.id, .offline(lastGood: nil, since: nil))
        let s = screen(F.saved(), live, at: now)
        #expect(s.phase == .offline(lastGoodAt: nil))
        #expect(s.departures.isEmpty)
        guard case .fallback(.planned(let line, let at)) = s.hero else { Issue.record("hero: \(s.hero)"); return }
        #expect(line == "486")
        #expect(at == now.addingTimeInterval(15 * 60))
    }

    @Test("F6: a refused board is refused (with its reason), never an empty board")
    func refusedBoard() {
        let now = F.london("08:00")
        let (base, live0) = liveRound(F.saved(), now: now)
        var live = live0
        live.board = CommuteAnswer(key: base.needs.board!.id, .refused(Reason("notFound")))
        let s = screen(F.saved(), live, at: now)
        #expect(s.phase == .refused(Reason("notFound")))
        #expect(s.freshness.kind == .refused && !s.freshness.isUnreachable)
        guard case .fallback(.planned) = s.hero else { Issue.record("hero: \(s.hero)"); return }
    }

    @Test("F6: no plan (no_journey): the board is listed as information, and nothing on it becomes a Leave-by")
    func refusedPlan() {
        let now = F.london("08:00")
        let first = screen(F.saved(), at: now)
        let live = CommuteLive(walk: F.walk,
                               plan: CommuteAnswer(key: first.needs.plan!.key, .refused(Reason("no_journey"))),
                               board: CommuteAnswer(key: first.needs.board!.id, .fresh(F.busBoard(now: now), asOf: now)))
        let s = screen(F.saved(), live, at: now)
        #expect(s.phase == .live)
        guard case .cannotPlan(let why) = s.hero else { Issue.record("hero: \(s.hero)"); return }
        #expect(why.code == "no_journey")
        #expect(!s.departures.isEmpty)
        #expect(s.route == nil && s.card == nil && s.cardLabel() == nil)
        #expect(!s.actions.contains(.chooseJourney))
    }

    @Test("F7: killed and relaunched: the same trip, loading, nothing old shown as live")
    func killedApp() throws {
        let now = F.london("08:00")
        let pin = ThisTripOverride.Pin(tripKey: ThisTripOverride.key(F.charltonParkRoad, F.wyndcliffRoad), origin: F.charltonParkRoad,
                                       destination: F.wyndcliffRoad, setAt: now.addingTimeInterval(-600), oneOff: true)
        let built = CommuteSavedRoute(legs: [.init(from: F.charltonParkRoad, to: F.wyndcliffRoad, mode: "bus", line: "380")])
        let saved = F.saved(manual: .init(direction: .toHome, setAt: now.addingTimeInterval(-900)), pin: pin, pinnedRoute: built)
        let (before, _) = liveRound(saved, now: now)
        // Relaunch two minutes later: only what was saved survives.
        let after = screen(saved, at: now.addingTimeInterval(120))
        #expect(after.context?.key == before.context?.key)
        #expect(after.context?.purpose == .thisTripOnly)
        #expect(after.phase == .loading)
        #expect(after.freshness.kind == .loading)
        #expect(after.departures.isEmpty)
        if case .none = after.hero {} else { Issue.record("hero after relaunch: \(after.hero)") }
    }

    @Test("F9: locked: every control is inert, the data keeps coming")
    func locked() {
        let now = F.london("08:00")
        let (_, live) = liveRound(F.saved(), now: now)
        let s = screen(F.saved(), live, at: now, locked: true)
        #expect(s.isLocked)
        #expect(s.actions.isEmpty)
        #expect(!s.departures.isEmpty)
        #expect(s.needs.plan != nil && s.needs.board != nil)
        #expect(screen(F.saved(home: nil), at: now, locked: true).actions.isEmpty)
    }

    @Test("Alerts: not checked, clear, disruptions, and could-not-check are four different things; line notes carry")
    func alerts() {
        let now = F.london("08:00")
        var live = CommuteLive()
        #expect({ if case .notChecked = screen(F.saved(), live, at: now).alerts.state { true } else { false } }())
        live.disruptions = .fresh([], asOf: now)
        #expect({ if case .clear = screen(F.saved(), live, at: now).alerts.state { true } else { false } }())
        live.disruptions = .fresh([Disruption(category: "Minor Delays", description: "Jubilee: minor delays")], asOf: now)
        #expect({ if case .disruptions(let d, _) = screen(F.saved(), live, at: now).alerts.state { d.count == 1 } else { false } }())
        live.disruptions = .offline(lastGood: nil, since: nil)
        #expect({ if case .couldNotCheck = screen(F.saved(), live, at: now).alerts.state { true } else { false } }())
        live.disruptions = .refused(Reason("upstream"))
        #expect({ if case .couldNotCheck(let r) = screen(F.saved(), live, at: now).alerts.state { r.code == "upstream" } else { false } }())

        let first = screen(F.saved(), at: now)
        let noted = CommuteLive(plan: CommuteAnswer(key: first.needs.plan!.key, .fresh(
            CommutePlanAnswer(routes: [F.fastest486(now: now)], lineNotes: ["TfL's planner didn't offer the 380 here · showing 53"]), asOf: now)))
        #expect(screen(F.saved(), noted, at: now).alerts.notes.count == 1)
    }
}

// Change 169 on Change 166 (lane 1 merged as #220): the model's plan request is the journey context's own plan key,
// the planner's answer goes through `applying(_:)`, and every word comes from CommuterCopy.
@Suite("CommuteModel and the journey context")
struct CommuteModelContextTests {
    @Test("the plan request carries the context's plan key, and an edited saved route asks again")
    func planKeyIsTheContexts() throws {
        let now = F.london("08:00")
        let saved = F.saved(morning: F.morningRoute)
        let first = screen(saved, at: now)
        let ctx = try #require(first.context)
        #expect(first.needs.plan?.key == ctx.planKey)
        #expect(ctx.chosenRouteKey == F.morningRoute.key)
        // The morning route edited (another line on its leg): the old route's answer is not this plan's.
        var edited = F.morningRoute
        edited.legs[0].line = "422"
        let live = answered(first, routes: [F.plannedMorning(now: now)], board: [], boardAt: now, now: now)
        let s = screen(F.saved(morning: edited), live, at: now)
        #expect(s.needs.plan?.key != first.needs.plan?.key)
        #expect(s.context?.following == .planning && s.route == nil && s.card == nil, "nothing of the old route is shown")
    }

    @Test("a pinned route's legs are part of its plan key")
    func pinnedRouteKey() throws {
        let now = F.london("08:00")
        let built = CommuteSavedRoute(legs: [.init(from: F.charltonParkRoad, to: F.wyndcliffRoad, mode: "bus", line: "380")])
        let pin = ThisTripOverride.Pin(tripKey: ThisTripOverride.key(F.charltonParkRoad, F.wyndcliffRoad), origin: F.charltonParkRoad,
                                       destination: F.wyndcliffRoad, setAt: now, oneOff: true)
        var saved = F.saved()
        saved.pin = pin
        saved.pinnedRoute = built
        let s = screen(saved, at: now)
        #expect(s.context?.chosen == .builtForTrip && s.context?.chosenRouteKey == built.key)
        #expect(s.needs.plan?.key == s.context?.planKey)
    }

    @Test("the words: card, hero, elsewhere, in every variant")
    func words() throws {
        let now = F.london("08:00")
        let (s, _) = liveRound(F.saved(), now: now)
        #expect(s.cardLabel() == "TfL's fastest")
        guard case .leave(let hero) = s.hero else { Issue.record("no Leave-by: \(s.hero)"); return }
        #expect(hero.leavePlace.id == F.busStop.id)
        for variant in CopyVariant.allCases {
            #expect(hero.leaveWords(variant).contains("Charlton Church Lane"))
            #expect(hero.arriveWords(variant)?.contains("Canary Wharf") == true, "the arrival names the place (R99)")
        }
        #expect(s.elsewherePrompt() == "Going somewhere else today?")
        let evening = screen(F.saved(), at: F.london("21:00"))
        #expect(evening.elsewhereTonight && evening.elsewherePrompt() == "Going somewhere else tonight?")
        #expect(evening.elsewherePrompt() == ElsewherePrompt.text(now: F.london("21:00")), "the same words as the legacy tab")
    }
}

// Review of #227 (independent Opus; E made the should-fix a must: never stale as live). The plan's freshness was
// dropped: an hours-old plan (offline, last good) still fed the route, card and the hero's arrival while the phase came
// from the board alone, so a live board read fully live.
@Suite("CommuteModel review: the plan's age is shown, never as live")
struct CommuteModelPlanFreshnessTests {
    @Test("board live, plan offline from three hours ago: the plan says offline with its time, the arrival is not live")
    func offlinePlanUnderALiveBoard() {
        let now = F.london("08:00")
        var (s, live) = liveRound(F.saved(), now: now)
        let since = now.addingTimeInterval(-3 * 3600)
        let key = s.needs.plan!.key
        live.plan = CommuteAnswer(key: key, .offline(lastGood: CommutePlanAnswer(routes: [F.fastest486(now: now)]), since: since))
        s = screen(F.saved(), live, at: now)
        #expect(s.phase == .live, "the board itself is live")
        #expect(s.planFreshness.kind == .offline && s.planFreshness.asOf == since)
        #expect(!s.isFullyLive)
        guard case .leave(let hero) = s.hero else { Issue.record("no Leave-by: \(s.hero)"); return }
        #expect(hero.arrive?.isLive == false && hero.arrive?.asOf == since)
    }

    @Test("a plan fetched two hours ago and never refreshed is stale; one from just now is live")
    func agedPlan() {
        let now = F.london("08:00")
        var (s, live) = liveRound(F.saved(), now: now)
        let key = s.needs.plan!.key
        live.plan = CommuteAnswer(key: key, .fresh(CommutePlanAnswer(routes: [F.fastest486(now: now)]), asOf: now.addingTimeInterval(-2 * 3600)))
        s = screen(F.saved(), live, at: now)
        #expect(s.planFreshness.kind == .stale)
        #expect(!s.isFullyLive)
        let (fresh, _) = liveRound(F.saved(), now: now)
        #expect(fresh.planFreshness.kind == .live && fresh.isFullyLive)
        guard case .leave(let hero) = fresh.hero else { Issue.record("no Leave-by"); return }
        #expect(hero.arrive?.isLive == true)
    }

    @Test("a stop with no id never matches a board answer keyed \"\"")
    func emptyBoardID() {
        let now = F.london("08:00")
        let noID = Station(id: "", name: "Charlton", lat: F.home.lat, lon: F.home.lon)
        let saved = F.saved(home: noID)
        let first = screen(saved, at: now)
        #expect(first.needs.board == nil, "nothing to fetch for a stop with no id (re-review of #227)")
        let live = CommuteLive(board: CommuteAnswer(key: "", .fresh(F.busBoard(now: now), asOf: now)))
        let s = screen(saved, live, at: now)
        #expect(s.phase == .loading && s.departures.isEmpty, "a board for no stop is nobody's board")
    }

    @Test("a fix from five minutes in the future does not decide the direction (a minute of clock skew does)")
    func futureFix() {
        let now = F.london("08:00")
        let ahead = CommuteFix(latitude: 51.5030, longitude: -0.0190, at: now.addingTimeInterval(5 * 60))
        let s = screen(F.saved(), CommuteLive(location: ahead), at: now)
        #expect(s.basis == .clock && s.direction == .toWork)
        let skew = CommuteFix(latitude: 51.5030, longitude: -0.0190, at: now.addingTimeInterval(30))
        #expect(screen(F.saved(), CommuteLive(location: skew), at: now).basis == .location)
    }

    @Test("Change 214 review 1: a (0,0) fix, or a Home at (0,0), is decided by the clock and says so")
    func nullIslandBasisIsClock() {
        let now = F.london("08:00")
        let nullFix = CommuteFix(latitude: 0, longitude: 0, at: now.addingTimeInterval(-30))
        let s = screen(F.saved(), CommuteLive(location: nullFix), at: now)
        #expect(s.basis == .clock && s.direction == .toWork && s.context?.reason == "Morning")
        let nearWork = CommuteFix(latitude: 51.5030, longitude: -0.0190, at: now.addingTimeInterval(-30))
        let nullHome = Station(id: "CTN", name: "Charlton", lat: 0, lon: 0)
        let h = screen(F.saved(home: nullHome), CommuteLive(location: nearWork), at: now)
        #expect(h.basis == .clock && h.direction == .toWork)
    }
}

// Re-review of #227 (REQUEST CHANGES): the hero's arrival is the plan's arrival shifted by the BOARD's estimate, so it
// is live only while both are; and the plan's other states never read fully live.
@Suite("CommuteModel re-review: the arrival is live only when the plan and the board are")
struct CommuteModelArrivalFreshnessTests {
    @Test("board polled five minutes ago, plan fresh: the arrival is not live, and its time is the board's")
    func staleBoardFreshPlan() {
        let now = F.london("08:00")
        let boardAt = now.addingTimeInterval(-5 * 60)
        let (s, _) = liveRound(F.saved(), now: now, boardAt: boardAt)
        #expect(s.phase == .stale(asOf: boardAt) && s.planFreshness.kind == .live)
        guard case .leave(let hero) = s.hero else { Issue.record("no Leave-by: \(s.hero)"); return }
        #expect(!hero.isLive)
        #expect(hero.arrive?.isLive == false)
        #expect(hero.arrive?.asOf == boardAt, "the older of the two")
    }

    @Test("a stale plan feed and a refused plan under a live board never read fully live")
    func stalePlanAndRefusedPlan() {
        let now = F.london("08:00")
        var (s, live) = liveRound(F.saved(), now: now)
        let key = s.needs.plan!.key
        live.plan = CommuteAnswer(key: key, .stale(CommutePlanAnswer(routes: [F.fastest486(now: now)]), age: .seconds(600), because: Reason("upstream_5xx")))
        s = screen(F.saved(), live, at: now)
        #expect(s.phase == .live && s.planFreshness.kind == .stale && !s.isFullyLive)
        live.plan = CommuteAnswer(key: key, .refused(Reason("no_journey")))
        s = screen(F.saved(), live, at: now)
        #expect(s.planFreshness.kind == .refused && !s.isFullyLive)
    }
}

/// R199 (Change 194 review 1): the new app layer has no source of rail calls or termini yet (an injected store comes in
/// S5), so a National Rail row is never tied to the plan here: the hero never offers it by its name. This documents the
/// gap; it is not yet seen on the phone (the Commute tab still runs the legacy Leave-by).
@Suite("R199: the Commute model has no rail calls or termini store yet")
struct CommuteModelRailR199Tests {
    @Test("A National Rail row named as planned is not the Leave-by train without calls or a placed terminus")
    func aNationalRailRowIsNotOfferedByItsName() throws {
        let now = F.london("08:50")
        let boardAt = now.addingTimeInterval(10 * 60)
        // "Hayes (Kent)": a terminus no other test places (the statics are shared; this suite is not serialized).
        let routes = [F.journey(line: "Southeastern", mode: "national-rail", from: F.home, to: F.londonBridge,
                                towards: "Hayes (Kent)", board: boardAt)]
        let first = screen(F.saved(), at: now)
        var live = answered(first, routes: routes, board: [], boardAt: now, now: now)
        let second = screen(F.saved(), live, at: now)
        let board = try #require(second.needs.board)
        let iso = ISO8601DateFormatter()
        let row = Departure(line: "Southeastern", mode: "national-rail", platform: "1", direction: "", destination: "Hayes (Kent)",
                            expectedAt: iso.string(from: boardAt), scheduledAt: iso.string(from: boardAt), secondsToArrive: 600,
                            operatorName: nil, status: nil)
        live.board = CommuteAnswer(key: board.id, .fresh([row], asOf: now))
        let s = screen(F.saved(), live, at: now)
        if case .leave = s.hero { Issue.record("a National Rail row was offered with no calls or termini store: \(s.hero)") }
    }
}
