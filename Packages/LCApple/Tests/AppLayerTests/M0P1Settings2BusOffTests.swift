@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// M0-P1-settings-2 (K80): Settings > Transit Modes Bus OFF was ignored by Near Me (list, saved rows, the Bus pill), the Commute card
// (its plan and board) and Planner > Choose journey. Failure modes, each with a test (each failed first):
//  - N1 a bus stop the broker sent with no `modes` stays in the Near Me list with Bus off; N2 a SAVED bus stop stays in the list;
//    N3 the Bus pill is still offered; N4 a Bus pill already selected hides every place when Bus goes off;
//    N5 with Bus on (or no setting) nothing changes (list, pills).
//  - C4 a change of Settings asks the plan again (and passes the modes), no change does not; C6 all modes off is said (modes_off), never sent.
//  - C1 the Commute card's plan is asked for every mode (bus included); C2 a saved bus leg is planned on its own mode; C3 a bus row of
//    the board is shown; C4 C5 Bus on / no setting: unchanged requests and rows.
//  - P1 Planner > Choose journey plans on the pills alone (Bus off is not sent); P2 the Bus pill is offered; P3 pills that are all
//    off give "none", never "every mode"; P4 Bus on: unchanged.

private let busOff = "tube,overground,dlr,elizabeth-line,tram,rail"

@Suite("M0-P1-settings-2 Near Me honours Bus off", .endsAHang)
@MainActor
struct M0P1S2NearMeTests {
    typealias St = NearMeStoreTests
    private let now = Date(timeIntervalSince1970: 1_791_000_000)
    // The broker's bus stop with NO `modes` (an older answer) and a station.
    private let busNoModes = St.st("490000001A", "Charlton Church Lane", d: 100, kind: "bus-stop", modes: nil)
    private let station = St.st("940GZZLUNGW", "North Greenwich", d: 400, kind: "station", modes: ["tube"])

    private func loaded(modesParam: String?, saved: [Station] = []) async -> NearMeStore {
        let provider = NearMeProvider()
        let stations = [busNoModes, station]
        provider.handler = { _ in .success(stations) }
        let defaults = UserDefaults(suiteName: "m0p1s2.\(UUID().uuidString)")!
        let find = FindBoardStore(provider: provider, favourites: [], search: nil, deadlines: ImmediateDeadlines(), now: { Date() })
        let s = NearMeStore(provider: provider, find: find, cache: NearbyCacheStore(defaults: defaults),
                            settings: .init(radiusM: 1500, includeBus: true, stationTypes: "rail,interchange"),
                            timing: St.timing, deadlines: NearMeStoreTests.deadlines(), now: { Date(timeIntervalSince1970: 1_791_000_000) })
        find.modesParam = modesParam
        s.modesParam = modesParam
        s.updateLocation(.fix(St.here))
        await waitForLookup(s)
        return s
    }

    private func ids(_ s: NearMeStore, saved: [Station] = []) -> [String] {
        NearMeModelBuilder.build(s, .init(saved: saved, now: now, modesParam: s.modesParam, gazetteer: StationGazetteer.bundled)).sections.flatMap(\.rows).map(\.id)
    }

    @Test func n1ABusStopWithNoModesIsNotListedWithBusOff() async {
        let s = await loaded(modesParam: busOff)
        #expect(ids(s) == ["940GZZLUNGW"], "got \(ids(s))")
    }

    @Test func n2ASavedBusStopIsNotListedWithBusOff() async {
        let saved = St.st("490000009Z", "Saved bus stop", d: 50, kind: "bus-stop", modes: ["bus"])
        let s = await loaded(modesParam: busOff)
        #expect(!ids(s, saved: [saved]).contains("490000009Z"), "got \(ids(s, saved: [saved]))")
    }

    @Test func n3TheBusPillIsNotOfferedWithBusOff() async {
        let s = await loaded(modesParam: busOff)
        let model = NearMeModelBuilder.build(s, .init(now: now, modesParam: s.modesParam, gazetteer: StationGazetteer.bundled))
        #expect(model.modesOff.contains(.bus) && !model.modesOff.contains(.tube))
    }

    @Test func n4ASelectedBusPillIsDroppedWhenBusGoesOff() async {
        let s = await loaded(modesParam: nil)
        s.toggleFilter(.bus)
        #expect(s.modeFilter == [.bus])
        s.find.modesParam = busOff
        s.modesParam = busOff
        #expect(s.modeFilter.isEmpty, "a selection of only Bus would hide every place")
        #expect(ids(s) == ["940GZZLUNGW"])
    }

    @Test func n5BusOnOrNoSettingChangesNothing() async {
        for param in [nil, "bus,tube"] as [String?] {
            let s = await loaded(modesParam: param)
            #expect(Set(ids(s)) == ["490000001A", "940GZZLUNGW"], "param \(param ?? "nil")")
            let model = NearMeModelBuilder.build(s, .init(now: now, modesParam: param, gazetteer: StationGazetteer.bundled))
            #expect(!model.modesOff.contains(.bus))
        }
    }
}

@Suite("M0-P1-settings-2 the Commute card honours Bus off")
@MainActor
struct M0P1S2CommuteTests {
    let now = C237.london("08:00")

    private func planner(_ p: CommuteFakeProvider) -> CommutePlanner { CommutePlanner(provider: p) }
    private func provider() -> CommuteFakeProvider {
        let n = now
        return CommuteFakeProvider(journey: { _ in .fresh([C237.fastest(now: n)], asOf: n) }, arrivals: { _ in .fresh(C237.busBoard(now: n), asOf: n) })
    }

    @Test func c1TheFastestPlanIsAskedOnlyForTheModesLeftOn() async {
        let p = provider()
        _ = await planner(p).fastest(origin: C237.busStop, destination: C237.work, modes: busOff)
        #expect(p.journeys.first?.modes == busOff)
    }

    @Test func c2ASavedBusLegIsNotPlannedOnBusWithBusOff() async {
        let p = provider()
        let leg = CommuteSavedRoute.Leg(from: C237.busStop, to: C237.northGreenwich, mode: "bus", line: "380")
        _ = await planner(p).options(for: leg, at: now, modes: busOff)
        #expect(!p.journeys.isEmpty && p.journeys.allSatisfy { $0.modes == busOff }, "got \(p.journeys.map { $0.modes ?? "nil" })")
    }

    @Test func c2bABusLegWithBusOffNeverSendsNilModes() async {
        // Review of #472 blocker: the leg's own mode is off, so the first try must not be modes nil (= every mode, bus first).
        let p = provider()
        let leg = CommuteSavedRoute.Leg(from: C237.busStop, to: C237.northGreenwich, mode: "bus", line: "380")
        _ = await planner(p).options(for: leg, at: now, modes: busOff)
        #expect(p.journeys.first?.modes == busOff && p.journeys.allSatisfy { $0.modes != nil })
    }

    @Test func c6AllModesOffIsSaidNeverSentToTheBroker() async {
        let p = provider()
        let req = CommuteScreen.PlanRequest(origin: C237.busStop, destination: C237.work, kind: .fastest, key: "k")
        let out = await planner(p).plan(req, departing: now, modes: ModeSelection.noneParam)
        if case .failed(let why, _) = out { #expect(why.code == "modes_off") } else { Issue.record("expected failed") }
        #expect(p.journeys.isEmpty, "the broker reads modes=none as every mode")
    }

    @Test func c4SettingsChangeAsksThePlanAgainAndNoChangeDoesNot() async throws {
        let n = now
        let p = provider()
        let box = C237Saved(CommuteSaved(home: C237.home, work: C237.work))
        final class Modes: @unchecked Sendable { var value: String? }
        let m = Modes()
        let inputs = CommuteStoreInputs(saved: { box.saved }, directionFix: { box.fix }, modes: { m.value }, isLocked: { false })
        let store = CommuteTabStore(provider: p, inputs: inputs, bridge: { nil }, now: { n }, deadlines: GCDDeadlineScheduler(), planDeadline: .seconds(1800))
        await store.refresh()
        let first = p.journeys.count
        #expect(first >= 1 && p.journeys.first?.modes == nil)
        await store.refresh()
        #expect(p.journeys.count == first, "unchanged settings: the held plan is kept")
        m.value = busOff
        await store.refresh()
        #expect(p.journeys.count > first && p.journeys.last?.modes == busOff, "wiring: cycle passes the Settings modes to the planner")
    }

    @Test func c7ABoardEmptiedByBusOffSaysTheModeIsOff() async {
        let n = now
        let p = provider()
        let box = C237Saved(CommuteSaved(home: C237.home, work: C237.work))
        let inputs = CommuteStoreInputs(saved: { box.saved }, directionFix: { box.fix }, modes: { busOff }, isLocked: { false })
        let store = CommuteTabStore(provider: p, inputs: inputs, bridge: { nil }, now: { n }, deadlines: GCDDeadlineScheduler(), planDeadline: .seconds(1800))
        await store.refresh()
        #expect(store.screen.departures.isEmpty && store.screen.boardModesHidden)
        if case .note(let note) = store.model.hero { #expect(note.label == Phrase(.stateModesOff).text(), "got \(note.label)") }
    }

    @Test func c8AnEmptyBoardNothingWasDroppedFromKeepsTheOldWords() async {
        let n = now
        let p = CommuteFakeProvider(journey: { _ in .fresh([C237.fastest(now: n)], asOf: n) }, arrivals: { _ in .fresh([], asOf: n) })
        let box = C237Saved(CommuteSaved(home: C237.home, work: C237.work))
        let inputs = CommuteStoreInputs(saved: { box.saved }, directionFix: { box.fix }, modes: { busOff }, isLocked: { false })
        let store = CommuteTabStore(provider: p, inputs: inputs, bridge: { nil }, now: { n }, deadlines: GCDDeadlineScheduler(), planDeadline: .seconds(1800))
        await store.refresh()
        #expect(!store.screen.boardModesHidden)
    }

    @Test func c3BusRowsOfTheBoardAreDroppedWithBusOff() {
        let rows = C237.busBoard(now: now) + [C237.departure("Jubilee", to: "Stanmore", at: now.addingTimeInterval(300), mode: "tube", vehicle: "T1")]
        let result = CommuteTabStore.dropping(modesOff: busOff, from: .fresh(rows, asOf: now))
        let kept = result.value ?? []
        #expect(kept.allSatisfy { $0.mode != "bus" }, "got \(kept.map(\.mode))")
    }

    @Test func c5BusOnOrNoSettingKeepsEverything() async {
        let rows = C237.busBoard(now: now)
        for param in [nil, "bus,tube"] as [String?] {
            #expect((CommuteTabStore.dropping(modesOff: param, from: .fresh(rows, asOf: now)).value ?? []).count == rows.count)
        }
        let p = provider()
        _ = await planner(p).fastest(origin: C237.busStop, destination: C237.work)
        #expect(p.journeys.first?.modes == nil)
        let leg = CommuteSavedRoute.Leg(from: C237.busStop, to: C237.northGreenwich, mode: "bus", line: "380")
        _ = await planner(p).options(for: leg, at: now)
        #expect(p.journeys.last?.modes == "bus")
    }
}

@Suite("M0-P1-settings-2 Planner honours Bus off")
struct M0P1S2PlannerTests {
    @Test func p1NoPillsPlanOnTheSettingsModes() {
        #expect(PlannerModes.param(for: [], enabled: busOff) == busOff)
        #expect(PlannerModes.param(for: [.rail, .bus], enabled: busOff) == "rail")
    }

    @Test func p2TheBusPillIsHidden() {
        #expect(PlannerModes.hiddenPills(enabled: busOff) == [.bus])
        #expect(PlannerModes.hiddenPills(enabled: nil).isEmpty)
    }

    @Test func p3PillsAllOffFallBackToTheSettingsNeverEveryMode() {
        #expect(PlannerModes.param(for: [.bus], enabled: busOff) == busOff)
        #expect(PlannerModes.param(for: [.tube], enabled: ModeSelection.noneParam) == ModeSelection.noneParam)
    }

    @Test func p4BusOnOrNoSettingIsUnchanged() {
        #expect(PlannerModes.param(for: [], enabled: nil) == nil)
        #expect(PlannerModes.param(for: [.bus, .tube], enabled: nil) == "bus,tube")
        #expect(PlannerModes.param(for: [.bus], enabled: "bus,tube") == "bus")
    }

    @Test func keepsTreatsRailAndUnknownModesSafely() {
        #expect(ModeSelection.keeps(departureMode: "national-rail", param: "rail"))
        #expect(!ModeSelection.keeps(departureMode: "bus", param: busOff))
        #expect(ModeSelection.keeps(departureMode: "river-bus", param: busOff), "no switch for it: never hidden")
        #expect(ModeSelection.keeps(departureMode: "", param: busOff))
    }
}
