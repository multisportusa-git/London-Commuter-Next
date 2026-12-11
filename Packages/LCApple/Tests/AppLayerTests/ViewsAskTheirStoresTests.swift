@testable import Application
@testable import Device
@testable import Domain
@testable import TestSupport
import Foundation
import Testing

// 11 Dec 2026 (views that decide, job A): the Weather tab, the app's tabs (ContentView) and the root view drew AND decided:
// the F6 retry loop, the hours shown, the journey projection's poll, the DEBUG QA board pin, the direction fix and its clock,
// the ride recorder's auto-start setting and the launch prune. Each now lives in an Application store; the views send.

/// Holds each deadline until the test fires it (no wall-clock wait).
final class HeldDeadlines: DeadlineScheduler, @unchecked Sendable {
    final class Entry: @unchecked Sendable {
        let wait: Duration, fire: @Sendable () -> Void
        var cancelled = false, fired = false
        init(wait: Duration, fire: @escaping @Sendable () -> Void) { self.wait = wait; self.fire = fire }
    }
    private let lock = NSLock()
    private var entries: [Entry] = []
    func schedule(after wait: Duration, _ fire: @escaping @Sendable () -> Void) -> DeadlineHandle {
        let entry = Entry(wait: wait, fire: fire)
        lock.withLock { entries.append(entry) }
        return DeadlineHandle { [lock] in lock.withLock { entry.cancelled = true } }
    }
    /// The deadlines neither cancelled nor fired, oldest first.
    var pending: [Duration] { lock.withLock { entries.filter { !$0.cancelled && !$0.fired }.map(\.wait) } }
    /// Fires the oldest pending deadline, as the adapter would when its time came.
    func fireNext() {
        let next: Entry? = lock.withLock {
            let e = entries.first { !$0.cancelled && !$0.fired }
            e?.fired = true
            return e
        }
        next?.fire()
    }
}

/// Apple Weather, scripted (calls counted; fails while `error` is set).
private final class Weather: WeatherSource, @unchecked Sendable {
    var error: (any Error)?, calls = 0, hours: [WeatherReport.Hour] = []
    func report(at place: Coordinate) async throws -> WeatherReport {
        calls += 1
        if let error { throw error }
        return WeatherReport(symbol: "sun.max", celsius: 14, apparentCelsius: 12, condition: "Clear", hours: hours, days: [])
    }
    func credit() async -> WeatherCredit? { nil }
    func lastSaved() -> SavedWeather? { nil }
    func save(_ saved: SavedWeather) {}
}

private let eight = C237.london("08:00")

// MARK: Weather (WeatherView.swift:67-76, :146)

@MainActor
@Suite("The Weather tab asks its store (11 Dec 2026)", .timeLimit(.minutes(5)))
struct ForecastScheduleTests {
    let time = C237Clock(eight)
    let place = ForecastStore.place(location: nil, home: C237.home)

    @Test func whileShownTheStoreTriesAFailedCallAgainOnItsOwnSchedule() async {
        let source = Weather(), deadlines = HeldDeadlines()
        source.error = URLError(.notConnectedToInternet)
        var lines: [String] = []
        let s = ForecastStore(source: source, deadlines: deadlines, verify: { lines.append($0) }, now: { [time] in time.now })
        let place = place
        await s.shown { place }
        #expect(source.calls == 1 && s.failures == 1 && deadlines.pending == [.seconds(15)], "F6: 15 s after the first failure")
        time.advance(15)
        deadlines.fireNext()
        await boundedWait { source.calls < 2 }
        await boundedWait { deadlines.pending.isEmpty }
        #expect(s.failures == 2 && deadlines.pending == [.seconds(30)], "then 30 s")
        source.error = nil
        time.advance(30)
        deadlines.fireNext()
        await boundedWait { source.calls < 3 }
        #expect(s.failures == 0 && s.weather != nil && deadlines.pending.isEmpty, "loaded: nothing more to try")
        #expect(lines.contains("[LC-VERIFY] weather OK") && lines.contains { $0.hasPrefix("[LC-VERIFY] weather FAILED 1 ") })
    }

    @Test func leavingTheTabStopsTheTries() async {
        let source = Weather(), deadlines = HeldDeadlines()
        source.error = URLError(.notConnectedToInternet)
        let s = ForecastStore(source: source, deadlines: deadlines, now: { [time] in time.now })
        let place = place
        await s.shown { place }
        #expect(deadlines.pending.count == 1)
        s.hidden()
        #expect(deadlines.pending.isEmpty && source.calls == 1)
    }

    @Test func theHoursShownStartAnHourAgoAndAreTwelve() {
        let s = ForecastStore(source: Weather(), deadlines: HeldDeadlines(), now: { [time] in time.now })
        let hours = (-3...14).map { WeatherReport.Hour(date: eight.addingTimeInterval(Double($0) * 1800), symbol: "", celsius: 0, chance: 0, condition: "") }
        let report = WeatherReport(symbol: "", celsius: 0, apparentCelsius: 0, condition: "", hours: hours, days: [])
        let shown = s.hours(report)
        #expect(shown.count == 12 && shown.first?.date == eight.addingTimeInterval(-1800), "after an hour ago (not at it), twelve")
    }
}

// MARK: The journey projection's poll (ContentView.swift:285-291)

@MainActor
@Suite("The board's journeys keep themselves live (11 Dec 2026)", .timeLimit(.minutes(5)))
struct BoardJourneysPollTests {
    let fastest = PlannerPreference(enabledModes: "tube", priority: "fastest", byPreferredMode: false)

    @Test func everyEightSecondsWhileShownAndActiveOnceTheBoardHasStarted() async {
        let broker = ScriptedBroker(journeys: { _, _, _, _ in [] })
        let deadlines = HeldDeadlines()
        let s = BoardJourneys(broker: broker, deadlines: deadlines)
        s.boardShown(true)
        #expect(deadlines.pending == [.seconds(8)])
        deadlines.fireNext()
        await boundedWait { deadlines.pending.isEmpty }
        #expect(broker.asks.isEmpty && deadlines.pending == [.seconds(8)], "not started: no question, still polling")
        let fastest = fastest
        s.keepLive { .init(from: C237.home, to: C237.work, preference: fastest) }
        deadlines.fireNext()
        await boundedWait { broker.asks.isEmpty }
        #expect(broker.asks == ["journey CTN 940GZZLUCYF - fastest - -"] && deadlines.pending == [.seconds(8)])
        s.setActive(false)
        deadlines.fireNext()
        await boundedWait { deadlines.pending.isEmpty }
        #expect(broker.asks.count == 1, "in the background: no question")
        s.setActive(true)
        await boundedWait { broker.asks.count < 2 }
        #expect(broker.asks.count == 2, "back in front: at once")
        s.boardShown(false)
        #expect(deadlines.pending.isEmpty, "the board left the screen: the poll stops")
    }
}

// MARK: The DEBUG QA board pin (ContentView.swift:371-375, 384-388, 402-405)

@MainActor
@Suite("A QA run's board pin is the store's (11 Dec 2026)", .timeLimit(.minutes(5)))
struct BoardPinTests {
    @Test func theLaunchArgumentsMakeThePin() {
        let pin = BoardPin.qa(DebugLaunch(arguments: ["-qaBoardId", "LBG", "-qaBoardName", "London Bridge", "-qaBoardLat", "51.5", "-qaBoardLon", "-0.08"]))
        #expect(pin == BoardPin(id: "LBG", name: "London Bridge", lat: 51.5, lon: -0.08))
        #expect(BoardPin.qa(DebugLaunch(arguments: ["-qaBoardId", "LBG"])) == BoardPin(id: "LBG", name: "LBG", lat: nil, lon: nil))
        #expect(BoardPin.qa(DebugLaunch(arguments: [])) == nil)
    }

    @Test func aPinnedBoardFollowsNoOtherStationFeedsNoWatchAndOpensFromThePinsPlace() async throws {
        let caps = BrokerStatus(status: "ok", apiVersion: "1", capabilities: [.arrivals, .board, .arrivalsBoard])
        let p = StubProvider(boards: [.departures: try goldenBoard("board-rail")], caps: caps)
        let pin = BoardPin(id: "LBG", name: "London Bridge", lat: 51.5, lon: -0.08)
        let s = BoardStore(hub: BoardFeedHub(provider: p, now: { Date() }), provider: p, stationID: "CTN", stationName: "Charlton", modes: nil,
                           pin: pin, gazetteer: StationGazetteer.bundled, now: { Date() })
        #expect(s.request.stationID == "LBG")
        var watched: [String] = [], opened: [BoardOpenRequest] = []
        s.onLiveBoard = { _, name in watched.append(name) }
        s.onOpenDeparture = { opened.append($0) }
        s.start()
        await boundedWait { s.model.rows.count != 5 }
        #expect(watched.isEmpty, "a QA run pinned to another station must not change the rider's Watch")
        s.send(.openRow(id: try #require(s.model.rows.first?.id)))
        #expect(opened.first?.stationID == "LBG" && opened.first?.lat == 51.5 && opened.first?.lon == -0.08)
        s.follow(Station(id: "CTN", name: "Charlton", modes: ["bus"]), modes: nil)
        s.applyStation(id: "CTN", name: "Charlton", modes: nil)
        #expect(s.request.stationID == "LBG" && s.stationModes == nil, "pinned: the saved station is not followed")
        s.stop()
    }
}

// MARK: The direction fix (ContentView.swift:62-64, 144, 223-224, 433, 519)

@MainActor
@Suite("The commute reads its own fix and clock (11 Dec 2026)")
struct CommuteReadsItsFixTests {
    let time = C237Clock(CommuteStoreTests.morning)

    @Test func theCommuteAsksTheRidersLocationWithItsOwnClock() {
        let time = time
        let wall = Clock(source: { time.now })
        let location = RiderLocation(status: .authorizedWhenInUse, isPrecise: true, request: {})
        let defaults = RecordingKeyValueStore(["commute.build10Migrated": true,
                                               "commute.home": CommuteStoreTests.homeJSON, "commute.work": CommuteStoreTests.workJSON])
        let s = CommuteStore(defaults: defaults, launch: DebugLaunch(arguments: []), gazetteer: .bundled, location: location, clock: wall, wallClock: wall)
        #expect(s.trip()?.reason == "Morning")
        location.update(location: LocationFix(coordinate: Coordinate(latitude: 51.5035, longitude: -0.0187), altitude: 0,
                                              horizontalAccuracy: 20, verticalAccuracy: -1, timestamp: CommuteStoreTests.morning))
        #expect(s.trip()?.direction == .toHome && s.trip()?.reason == "You're near work", "standing at work")
        time.advance(15 * 60)
        #expect(s.trip()?.reason == "Morning", "a fix 15 minutes old no longer decides, by the store's clock")
    }
}

// MARK: The ride recorder's setting (AppRootView.swift:94, 110)

@MainActor
@Suite("The trip's ride recording reads its own setting (11 Dec 2026)")
struct TripRideRecordingReadsItsSettingTests {
    private final class Sink: RideFileSink {
        var opened = 0
        func open(name: String) -> String? { opened += 1; return name }
        func append(_ line: Data) {}
        func close() {}
        func prune(protecting open: String?) {}
        var build: String { "test" }
    }

    @Test func aTripStartsARecordingOnlyWhenTheRiderSwitchedAutoStartOn() {
        let sink = Sink(), store = MemoryKeyValueStore([:])
        let recorder = RideRecorder(sink: sink, store: store, now: { eight })
        let recording = TripRideRecording(recorder: recorder)
        recording.tripChanged(id: "trip-1", now: nil)
        #expect(!recorder.isRecording && sink.opened == 0, "off by default")
        recording.tripChanged(id: nil, now: nil)
        recorder.autoStart = true
        recording.tripChanged(id: "trip-2", now: nil)
        #expect(recorder.isRecording && sink.opened == 1)
    }
}

// MARK: The views name none of it

@Suite("Job A's views draw and send (11 Dec 2026)")
struct JobAViewsDrawOnlyTests {
    @Test func theWeatherTabNamesNoScheduleOrClock() throws {
        let view = try SourceTree.read("WeatherView.swift")
        for decision in ["retryIn", "Task.sleep", "while forecast.failures", "ambient.now().addingTimeInterval", "-3600"] {
            #expect(!view.contains(decision), "the view decides: \(decision)")
        }
        #expect(view.contains("forecast.shown") && view.contains("forecast.hidden()") && view.contains("forecast.hours("))
    }

    @Test func theTabsNameNoPollQAPinOrClockForTheFix() throws {
        let view = try SourceTree.read("ContentView.swift")
        for decision in ["refreshEvery", "Task.sleep", "qaBoardId", "qaBoardName", "qaBoardLat", "qaBoardLon", "qaBoardOverride",
                         "directionFix("] {
            #expect(!view.contains(decision), "the view decides: \(decision)")
        }
        #expect(view.contains("journeys.keepLive") && view.contains("journeys.boardShown("))
    }

    @Test func theRootViewNamesNoRecorderSetting() throws {
        let view = try SourceTree.read("AppRootView.swift")
        #expect(!view.contains("ambient.recorder"), "the view reads the recorder's setting or prunes its files")
        #expect(view.contains("ambient.tripRecording.tripChanged("))
    }

    @Test func noAppScreenReadsTheFixWithAClock() throws {
        for file in ["ContentView.swift", "LandingPage.swift", "CommuteTab.swift", "CommuteRoutes.swift"] {
            let view = try SourceTree.read(file)
            #expect(!view.contains("directionFix(now:") && !view.contains("trustedFix(now:"), "\(file) reads the fix with a clock")
        }
    }
}
