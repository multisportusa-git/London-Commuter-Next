@testable import Application
@testable import Domain
import CoreLocation
@testable import Device
@testable import Presentation
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// Change 236 (R96, R173): a trip keeps tracking with the phone locked or the app in the background (background location
// while a trip runs, and only then; a slower poll in the background), and the rider is alerted, once, for the trip's key
// moments: a notification when the trip screen is not in front, a haptic when the app is.

@MainActor
final class FakeTripAlerts: TripAlerting {
    private(set) var started = 0
    private(set) var ended = 0
    private(set) var delivered: [(nudge: TripNudge, route: TripAlertRoute)] = []
    /// Change 240: what is scheduled to fire if the app dies (at most one), every id ever scheduled, notices, permission.
    private(set) var backstop: TripBackstop?
    private(set) var backstopIDs: [String] = []
    private(set) var notices: [String] = []
    var notificationsAllowed: Bool?
    func replaceBackstop(_ b: TripBackstop?) { backstop = b; if let b { backstopIDs.append(b.id) } }
    func deliverNotice(_ text: String) { notices.append(text) }
    func tripStarted() { started += 1 }
    func deliver(_ nudge: TripNudge, route: TripAlertRoute) { delivered.append((nudge, route)) }
    func tripEnded() { ended += 1; backstop = nil }
}

/// A GPS that says whether it can keep running with the phone locked.
@MainActor
final class BackgroundFakeLocation: LocationSource {
    var status: LocationStatus
    var latest: RiderFix?
    var tracksInBackground: Bool
    private(set) var starts = 0
    private(set) var stops = 0
    private var onChange: (@MainActor () -> Void)?
    func setStateChangeHandler(_ handler: (@MainActor () -> Void)?) { onChange = handler }
    func change(to status: LocationStatus) { self.status = status; onChange?() }
    init(status: LocationStatus, tracksInBackground: Bool = false) { self.status = status; self.tracksInBackground = tracksInBackground }
    func start() { starts += 1 }
    func stop() { stops += 1 }
}

/// Change 240 (M3): Core Location stood in for, so the source's error and authorization paths can be driven.
@MainActor
final class FakeManager: LocationManaging {
    var authorizationStatus: CLAuthorizationStatus = .authorizedAlways
    var accuracyAuthorization: CLAccuracyAuthorization = .fullAccuracy
    var distanceFilter: Double = 0
    var desiredAccuracy: Double = 0
    private(set) var starts = 0
    private(set) var stops = 0
    private(set) var oneShots = 0
    private(set) var temporaryRequests: [String] = []
    private(set) var background = false
    func install(delegate: any CLLocationManagerDelegate) {}
    func requestWhenInUseAuthorization() {}
    func startUpdatingLocation() { starts += 1 }
    func stopUpdatingLocation() { stops += 1 }
    func requestLocation() { oneShots += 1 }
    func setBackgroundUpdates(_ on: Bool) { background = on }
    func requestTemporaryFullAccuracy(purposeKey: String) { temporaryRequests.append(purposeKey) }
}

@Suite("Change 236: background trip and alerts (R96, R173)")
@MainActor
struct TripBackgroundAlertsTests {
    static let board = Station(id: "S1", name: "Stop 1", lat: T.busStops[1].lat, lon: T.busStops[1].lon)
    static let row = T.row(line: "486", mode: .bus, at: T.at(1), destination: "North Greenwich", vehicle: "YX61DPF")

    struct Ride {
        let clock: TripTestClock
        let calls: CallsBox
        let alerts: FakeTripAlerts
        let location: BackgroundFakeLocation
        let session: TripSession
    }

    func ride(location: BackgroundFakeLocation = BackgroundFakeLocation(status: .denied), store: MemoryStore = MemoryStore()) -> Ride {
        let clock = TripTestClock(T.t0)
        let provider = ScriptedProvider()
        let calls = CallsBox()
        calls.calls = T.busCalls(from: 2, first: T.at(1))
        provider.sequence = { _, _ in .fresh(T.busSequence, asOf: clock.now) }
        provider.vehicle = { _, _ in .fresh(calls.calls, asOf: clock.now) }
        let row = Self.row
        provider.arrivals = { _ in .fresh([row], asOf: clock.now) }
        let alerts = FakeTripAlerts()
        let session = TripSession(provider: provider, now: { clock.now }, location: location, store: store, autoPoll: false,
                                  alerts: alerts, railNetwork: { RailNetwork.shared }, railCallsScheduler: GCDDeadlineScheduler(qos: .userInitiated))
        return Ride(clock: clock, calls: calls, alerts: alerts, location: location, session: session)
    }

    func startOnBoard(_ r: Ride) async {
        let plan = TripBridge.plan(station: Self.board, departure: Self.row, lineID: "486", origin: .legacyImOnThis, now: T.t0,
                                   id: "p", alight: StopRef(id: "HUB5", name: "Stop 5", pointKind: .stopLetter))
        r.session.start(TripStartRequest(plan: plan, alreadyOnBoard: true))
        r.clock.set(T.t0)
        await r.session.tick()
    }

    /// One stop before Stop 5: the approach.
    func approach(_ r: Ride) async {
        r.calls.calls = T.busCalls(from: 5, first: T.at(5))
        r.clock.set(T.at(4))
        await r.session.tick()
    }

    // MARK: Alerts

    nonisolated static let routes: [(Bool, Bool, TripAlertRoute)] = [(true, true, TripAlertRoute.hapticOnly), (true, false, TripAlertRoute.notificationAndHaptic),
                                                        (false, true, TripAlertRoute.notificationOnly), (false, false, TripAlertRoute.notificationOnly)]

    @Test(arguments: routes)
    func getOffNextAlertsOnceRoutedByWhatIsInFront(foreground: Bool, showing: Bool, route: TripAlertRoute) async throws {
        let r = ride()
        r.session.isTripScreenShowing = { showing }
        await startOnBoard(r)
        #expect(r.session.current?.phase == .onBoard)
        #expect(r.alerts.delivered.isEmpty, "starting a trip is not a moment")
        r.session.setForeground(foreground)
        await approach(r)
        #expect(r.session.current?.phase == .approaching)
        let first = try #require(r.alerts.delivered.first)
        #expect(r.alerts.delivered.count == 1)
        #expect(first.nudge.kind == .getOffNext)
        #expect(first.route == route)
        #expect(first.nudge.line.text() == "Get off next stop · Stop 5", "the trip screen's own words")
        for minutes in [4.25, 4.5, 4.75] {
            r.clock.set(T.at(minutes))
            await r.session.tick()
        }
        #expect(r.alerts.delivered.count == 1, "re-ticks never repeat it")
    }

    @Test func notificationPermissionIsAskedAtTripStartNotBeforeAndTheEndClearsIt() async {
        let r = ride()
        #expect(r.alerts.started == 0, "nothing asked before a trip")
        await startOnBoard(r)
        #expect(r.alerts.started == 1)
        #expect(r.alerts.ended == 1, "a trip it replaces takes its notifications with it")
        r.session.end()
        #expect(r.alerts.ended == 2, "the trip's notifications go with it")
        let closed = ride()
        await startOnBoard(closed)
        let before = closed.alerts.ended
        closed.session.send(.requestClose)
        closed.session.send(.confirmClose)
        #expect(closed.alerts.ended > before, "closed by the rider: cleared too")
        #expect(closed.session.current == nil)
    }

    @Test func aRelaunchedTripDoesNotAlertForTheMomentItWasAlreadyIn() async {
        let snap = TripSnapshot(savedAt: T.t0, plan: T.plan([T.busLeg()]), legIndex: 0,
                                legs: [LegMemory(legID: "leg-bus", phase: .approaching)])
        let r = ride(store: MemoryStore(snap.encoded()))
        await r.session.resumeIfNeeded()
        r.clock.set(T.at(1))
        await r.session.tick()
        await r.session.tick()
        #expect(r.alerts.delivered.isEmpty, "relaunched while approaching: no second 'get off next stop'")
        #expect(r.alerts.started == 0, "a relaunch never asks for permission")
    }

    @Test func deniedNotificationsAndDeniedLocationLeaveTheTripWorking() async {
        // FakeLocation(.denied) and alerts that go nowhere: the trip still runs in the foreground and still reaches the stop.
        let r = ride(location: BackgroundFakeLocation(status: .denied))
        await startOnBoard(r)
        await approach(r)
        #expect(r.session.current?.phase == .approaching)
        #expect(r.session.current?.instruction.text() == "Get off next stop · Stop 5")
    }

    // MARK: Background tracking

    @Test func theBackgroundPollIsSlowerAndTheForegroundRestoresIt() async throws {
        let r = ride()
        await startOnBoard(r)
        let fg = try #require(r.session.interval())
        r.session.setForeground(false)
        let bg = try #require(r.session.interval())
        #expect(bg > fg, "background \(bg) vs foreground \(fg)")
        #expect(bg <= .seconds(120), "never so slow the approach is missed")
        r.session.setForeground(true)
        #expect(r.session.interval() == fg)
    }

    @Test func theScreenSaysTrackingPausesWhenLockedOnlyWhenItWill() async {
        // Denied: the trip runs in the foreground only.
        let denied = ride(location: BackgroundFakeLocation(status: .denied))
        #expect(!denied.session.trackingPausesWhenLocked, "no trip, nothing to say")
        await startOnBoard(denied)
        #expect(denied.session.trackingPausesWhenLocked)
        denied.session.end()
        #expect(!denied.session.trackingPausesWhenLocked, "the trip ended")

        let ok = ride(location: BackgroundFakeLocation(status: .authorized, tracksInBackground: true))
        await startOnBoard(ok)
        #expect(!ok.session.trackingPausesWhenLocked)
        #expect(ok.location.starts == 1, "the GPS starts with the trip")
        ok.session.end()
        #expect(ok.location.stops == 1, "and stops with it: no background location without a trip")

        let pending = ride(location: BackgroundFakeLocation(status: .notDetermined, tracksInBackground: true))
        await startOnBoard(pending)
        #expect(!pending.session.trackingPausesWhenLocked, "the permission question is still up")
    }

    @Test func thePauseRuleCoversEveryStatus() {
        for status in LocationStatus.allCases {
            let capable = BackgroundTracking.pausesWhenLocked(status: status, backgroundCapable: true)
            let incapable = BackgroundTracking.pausesWhenLocked(status: status, backgroundCapable: false)
            switch status {
            case .denied, .restricted: #expect(capable && incapable, "\(status)")
            case .notDetermined: #expect(!capable && !incapable, "\(status)")
            case .authorized, .reducedAccuracy: #expect(!capable && incapable, "\(status)")
            }
        }
    }

    @Test func theBackgroundModeIsReadFromTheInfoDictionaryAndNothingElse() {
        #expect(BackgroundTracking.declaresLocationMode(["UIBackgroundModes": ["location"]]))
        #expect(BackgroundTracking.declaresLocationMode(["UIBackgroundModes": ["audio", "location"]]))
        #expect(!BackgroundTracking.declaresLocationMode(nil))
        #expect(!BackgroundTracking.declaresLocationMode([:]))
        #expect(!BackgroundTracking.declaresLocationMode(["UIBackgroundModes": "location"]), "the wrong type is not a yes")
        #expect(!BackgroundTracking.declaresLocationMode(["UIBackgroundModes": ["fetch"]]))
    }

    @Test func theAppDeclaresBackgroundLocationAndNeverAsksForAlways() throws {
        let data = try Data(contentsOf: SourceTree.url("App/Info.plist"))
        let plist = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        #expect(BackgroundTracking.declaresLocationMode(plist))
        #expect(plist["NSLocationAlwaysAndWhenInUseUsageDescription"] == nil, "Always is never asked for")
        #expect(plist["NSLocationAlwaysUsageDescription"] == nil)
        #expect((plist["NSLocationWhenInUseUsageDescription"] as? String)?.isEmpty == false)
    }

    @Test func setActiveReachesABuiltTripAndNeverBuildsOne() {
        let defaults = UserDefaults(suiteName: "c236-\(UUID().uuidString)") ?? .standard
        let labs = LabsFlags(defaults: defaults, launch: DebugLaunch(arguments: ["-labs", "newTrip"]))
        var built = 0
        let base = URL(string: "https://broker.test") ?? URL(fileURLWithPath: "/")
        let s = AppServices(endpoint: BrokerEndpoint(baseURL: base, apiKeyHeader: "X-Test", apiKey: "t"), labs: labs) { _ in
            built += 1
            return TripSession(provider: ScriptedProvider(), now: { T.t0 }, location: FakeLocation(), store: MemoryStore(), autoPoll: false, railNetwork: { RailNetwork.shared }, railCallsScheduler: GCDDeadlineScheduler(qos: .userInitiated))
        }
        s.setActive(false)
        #expect(built == 0, "the scene phase never builds a trip")
        let trip = s.trip
        s.setActive(false)
        #expect(trip?.isForeground == false)
        s.setActive(true)
        #expect(trip?.isForeground == true)
    }

    // MARK: Change 240 (review of 236: M1-M4)

    @Test func backstopIsScheduledAndReplacedEachPoll() async throws {
        let r = ride()
        r.session.start(TripStartRequest(plan: TripBridge.plan(station: Self.board, departure: Self.row, lineID: "486", origin: .legacyImOnThis,
                                                                now: T.t0, id: "p", alight: StopRef(id: "HUB5", name: "Stop 5", pointKind: .stopLetter)),
                                         alreadyOnBoard: true))
        #expect(r.alerts.backstop == nil, "no ETA yet: nothing scheduled")
        r.clock.set(T.t0)
        await r.session.tick()
        let first = try #require(r.alerts.backstop, "an ETA: a backstop is set")
        #expect(first.fireAt > T.t0)
        #expect(first.body.contains("Stop 5"))
        r.calls.calls = T.busCalls(from: 2, first: T.at(3))
        r.clock.set(T.at(0.5))
        await r.session.tick()
        let second = try #require(r.alerts.backstop)
        #expect(second.fireAt > first.fireAt, "the newer ETA replaces the old one")
        #expect(second.id == first.id, "one pending backstop, replaced in place")
        r.session.end()
        #expect(r.alerts.backstop == nil, "the trip's end takes it down")
    }

    @Test func aResumedTripSaysTrackingWasInterrupted() async {
        let snap = TripSnapshot(savedAt: T.t0, plan: T.plan([T.busLeg()]), legIndex: 0,
                                legs: [LegMemory(legID: "leg-bus", phase: .onBoard)])
        let r = ride(store: MemoryStore(snap.encoded()))
        #expect(r.session.trackingInterruptedAt == nil)
        await r.session.resumeIfNeeded()
        #expect(r.session.trackingInterruptedAt == T.t0)
        r.session.end()
        #expect(r.session.trackingInterruptedAt == nil)
    }

    @Test func deniedNotificationsShowAlertsOffNote() async {
        for (allowed, off) in [(false as Bool?, true), (true, false), (nil, false)] {
            let r = ride(location: BackgroundFakeLocation(status: .authorized, tracksInBackground: true))
            r.alerts.notificationsAllowed = allowed
            await startOnBoard(r)
            #expect(r.session.alertsAreOff == off, "allowed: \(String(describing: allowed))")
        }
        let none = ride()
        none.alerts.notificationsAllowed = false
        #expect(!none.session.alertsAreOff, "no trip, nothing to say")
    }

    @Test func locationTurnedOffMidTripIsNoticedWithoutAPoll() async {
        let r = ride(location: BackgroundFakeLocation(status: .authorized, tracksInBackground: true))
        await startOnBoard(r)
        #expect(!r.session.trackingPausesWhenLocked)
        r.session.setForeground(false)
        r.location.change(to: .denied)
        #expect(r.session.trackingPausesWhenLocked, "re-published at once, no poll needed")
        #expect(r.alerts.notices.count == 1, "backgrounded: told by notification")
        r.location.change(to: .denied)
        #expect(r.alerts.notices.count == 1, "once")
    }

    @Test func deniedErrorStopsTheSourceAndTellsTheSession() {
        let m = FakeManager()
        let source = SystemLocationSource(manager: m, tracksInBackground: true)
        var fired = 0
        source.setStateChangeHandler { fired += 1 }
        source.start()
        #expect(source.status == .authorized)
        m.authorizationStatus = .denied
        source.failed(CLError(.denied))
        #expect(source.status == .denied)
        #expect(fired == 1)
        m.authorizationStatus = .authorizedAlways
        source.authorizationChanged()
        #expect(source.status == .authorized)
        #expect(fired == 2, "an authorization change is announced too")
        source.failed(CLError(.locationUnknown))
        #expect(fired == 2, "no signal is not a state change")
    }

    // MARK: Change 240 M5/M6

    @Test func plannedWithoutDepartureIsCoarse() {
        for phase in [LegPhase.planned, .walking, .interchange] {
            #expect(LocationPolicy.for(phase: phase, departure: nil, now: T.t0) == .coarse)
            #expect(LocationPolicy.for(phase: phase, departure: .distantFuture, now: T.t0) == .coarse)
        }
        #expect(LocationPolicy.for(phase: .walking, departure: nil, now: T.t0, nearBoard: true) == .precise)
        #expect(LocationPolicy.for(phase: .planned, departure: T.t0.addingTimeInterval(3600), now: T.t0, nearBoard: true) == .coarse,
                "a known far departure still waits for the 10 minute window")
        #expect(LocationPolicy.for(phase: .atStop, departure: nil, now: T.t0) == .precise, "at the stop the fix still decides")
    }

    @Test func stationaryFixOlderThan25sIsRefreshedByPoll() {
        let clock = Clock0(T.t0)
        let m = FakeManager()
        let source = SystemLocationSource(manager: m, tracksInBackground: true, now: { MainActor.assumeIsolated { clock.value } })
        source.start()
        source.apply(.precise)
        #expect(m.oneShots == 0, "no fix yet and nothing running late: no poke before the first fix is overdue")
        source.received(RiderFixGate.fix(latitude: 51.5, longitude: -0.1, accuracy: 10, at: clock.value))
        clock.value = clock.value.addingTimeInterval(20)
        source.apply(.precise)
        #expect(m.oneShots == 0, "a 20 s old fix is fresh enough")
        clock.value = clock.value.addingTimeInterval(6)
        source.apply(.precise)
        #expect(m.oneShots == 1, "26 s old: ask for a fresh one before the gate's 30 s")
        source.stop()
        source.apply(.precise)
        #expect(m.oneShots == 1, "a stopped source asks for nothing")
    }

    @Test func aCoarsePolicyNeverPokesAnAgeingFix() {
        let clock = Clock0(T.t0)
        let m = FakeManager()
        let source = SystemLocationSource(manager: m, tracksInBackground: true, now: { MainActor.assumeIsolated { clock.value } })
        source.start()
        source.received(RiderFixGate.fix(latitude: 51.5, longitude: -0.1, accuracy: 10, at: clock.value))
        clock.value = clock.value.addingTimeInterval(26)
        source.apply(.coarse)
        #expect(m.oneShots == 0, "coarse is the battery policy: no GPS wake-ups for a fix nothing needs")
        source.apply(.riding)
        #expect(m.oneShots == 1)
    }

    @Test func ourOwnPokeTimingOutIsNotALostSignal() {
        let clock = Clock0(T.t0)
        let m = FakeManager()
        let source = SystemLocationSource(manager: m, tracksInBackground: true, now: { MainActor.assumeIsolated { clock.value } })
        source.start()
        source.received(RiderFixGate.fix(latitude: 51.5, longitude: -0.1, accuracy: 10, at: clock.value))
        clock.value = clock.value.addingTimeInterval(26)
        source.apply(.precise)
        #expect(m.oneShots == 1)
        source.failed(CLError(.locationUnknown))
        #expect(source.lastFailure == nil, "the poke found nothing new: the map must not hold the bus (R321)")
        source.failed(CLError(.locationUnknown))
        #expect(source.lastFailure == clock.value, "a failure we did not ask for is a real one, stamped with the injected clock")
    }

    @Test func aPlannedLegWithNoKnownDepartureGoesPreciseNearItsStop() async {
        let loc = FakeLocation(status: .authorized)
        let rig = Rig(location: loc)
        rig.provider.arrivals = { _ in .refused(Reason("none")) }
        rig.provider.sequence = { _, _ in .refused(Reason("none")) }
        rig.provider.vehicle = { _, _ in .refused(Reason("none")) }
        let clock = rig.clock
        _ = clock
        rig.session.start(TripStartRequest(plan: T.plan([T.busLeg(walk: nil, departure: nil)]), alreadyOnBoard: false))
        await rig.at(T.t0)
        #expect(loc.policy == .coarse, "far from the stop and no time known: battery first")
        let later = T.t0.addingTimeInterval(60)
        loc.put(T.busStops[1].lat, T.busStops[1].lon, accuracy: 100, at: later)
        await rig.at(later)
        #expect(loc.policy == .precise, "a coarse fix near the stop asks for the precise one that at-the-stop needs")
    }

    @Test func aFutureStampedFixIsAlsoRefreshed() {
        let clock = Clock0(T.t0)
        let m = FakeManager()
        let source = SystemLocationSource(manager: m, tracksInBackground: true, now: { MainActor.assumeIsolated { clock.value } })
        source.start()
        source.received(RiderFixGate.fix(latitude: 51.5, longitude: -0.1, accuracy: 10, at: clock.value.addingTimeInterval(120)))
        source.apply(.precise)
        #expect(m.oneShots == 1)
    }

    @Test func reducedAccuracyTripSaysSo() async {
        let reduced = ride(location: BackgroundFakeLocation(status: .reducedAccuracy, tracksInBackground: true))
        await startOnBoard(reduced)
        #expect(reduced.session.locationIsApproximate)
        let precise = ride(location: BackgroundFakeLocation(status: .authorized, tracksInBackground: true))
        await startOnBoard(precise)
        #expect(!precise.session.locationIsApproximate)
        let denied = ride()
        await startOnBoard(denied)
        #expect(!denied.session.locationIsApproximate, "denied has its own note")
    }

    @Test func reducedAccuracyAsksForFullAccuracyForTheTripOnce() {
        let m = FakeManager()
        m.accuracyAuthorization = .reducedAccuracy
        let source = SystemLocationSource(manager: m, tracksInBackground: true)
        #expect(source.status == .reducedAccuracy)
        source.start()
        #expect(m.temporaryRequests == [SystemLocationSource.fullAccuracyPurposeKey])
        source.authorizationChanged()
        #expect(m.temporaryRequests.count == 1, "asked once per trip")
        let precise = FakeManager()
        SystemLocationSource(manager: precise, tracksInBackground: true).start()
        #expect(precise.temporaryRequests.isEmpty)
    }

    @Test func theAppDeclaresThePurposeForTemporaryFullAccuracy() throws {
        let data = try Data(contentsOf: SourceTree.url("App/Info.plist"))
        let plist = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let dict = try #require(plist["NSLocationTemporaryUsageDescriptionDictionary"] as? [String: String])
        #expect(dict[SystemLocationSource.fullAccuracyPurposeKey]?.isEmpty == false)
    }
}

@MainActor
final class Clock0 {
    var value: Date
    init(_ d: Date) { value = d }
}
