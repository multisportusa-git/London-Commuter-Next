@testable import Application
@testable import Device
@testable import Domain
@testable import TestSupport
import Foundation
import Testing

// The fetching and the rules that sat in the views' target until 12 Dec 2026, each asked what the screens ask.

private let now = C237.london("08:00")
private func ride(_ line: String, at date: Date, minutes: Int = 10, walkFirst: Int = 0) -> JourneyRoute {
    let board = date.addingTimeInterval(Double(walkFirst) * 60)
    var legs = [C237.ride(line, "tube", C237.home, C237.work, at: board, minutes: minutes)]
    if walkFirst > 0 { legs.insert(JourneyLeg(label: "Walk", color: "", mode: "walking", durationMinutes: walkFirst, departureTime: C237.stamp(date)), at: 0) }
    return JourneyRoute(durationMinutes: minutes + walkFirst, departureTime: C237.stamp(date),
                        arrivalTime: C237.stamp(board.addingTimeInterval(Double(minutes) * 60)), legs: legs, transferNote: "")
}
private func line(_ route: JourneyRoute) -> String { route.legs.first { !$0.isWalking }?.label ?? "" }

// MARK: Choose journey

@MainActor
struct JourneyChooserStoreTests {
    let trip = Trip(origin: C237.home, destination: C237.work, direction: .toWork, reason: "Morning")
    func store(_ broker: ScriptedBroker, walk: Bool = true) -> JourneyChooserStore {
        JourneyChooserStore(broker: broker, defaults: MemoryKeyValueStore(["includeWalkTime": walk]), now: { now })
    }

    @Test func theCommutesOwnChooserAsksWithoutModesOrPriority() async {
        let broker = ScriptedBroker(journeys: { _, _, _, _ in [ride("Jubilee", at: now)] })
        let s = store(broker)
        #expect(s.loading)
        await s.load(trip, preference: nil, modes: nil, followed: { nil })
        #expect(broker.asks == ["journey CTN 940GZZLUCYF - - - -"])
        #expect(s.options.map(line) == ["Jubilee"] && !s.loading)
    }

    @Test func thePlannerAsksByThePillsElseByTheSettings() async {
        let broker = ScriptedBroker(journeys: { _, _, _, _ in [] })
        let byMode = PlannerPreference(enabledModes: "tube,bus", priority: "preferredMode", byPreferredMode: true)
        let fastest = PlannerPreference(enabledModes: "tube,bus", priority: "fastest", byPreferredMode: false)
        for (preference, modes) in [(byMode, nil), (byMode, "dlr"), (fastest, nil), (fastest, "dlr")] as [(PlannerPreference, String?)] {
            await store(broker).load(trip, preference: preference, modes: modes, followed: { nil })
        }
        #expect(broker.asks.map { $0.split(separator: " ")[3...4].joined(separator: " ") } == ["tube,bus -", "dlr -", "- fastest", "dlr fastest"])
        let silent = ScriptedBroker()
        await store(silent).load(trip, preference: fastest, modes: "none", followed: { nil })
        #expect(silent.asks.isEmpty, "every mode off is never sent: the broker would read it as no filter")
    }

    @Test func theFollowedRouteIsOfferedFirstWhenThePlannerDidNot() async {
        let broker = ScriptedBroker(journeys: { _, _, modes, _ in [ride(modes == "dlr" ? "DLR" : "Jubilee", at: now)] })
        let followed = CommuteRoute(legs: [CommuteLeg(from: C237.home, to: C237.work, mode: "dlr", line: "DLR")])
        let s = store(broker)
        await s.load(trip, preference: nil, modes: nil, followed: { followed })
        #expect(s.options.map(line) == ["DLR", "Jubilee"])
        let same = CommuteRoute(legs: [CommuteLeg(from: C237.home, to: C237.work, mode: "tube", line: "Jubilee")])
        await s.load(trip, preference: nil, modes: nil, followed: { same })
        #expect(s.options.map(line) == ["Jubilee"], "not twice")
    }

    /// SR-84: with the walk not counted, a second look from the walk earlier, and the walk to the stop dropped.
    @Test func walkTimeOffLooksAgainFromTheWalkEarlier() async {
        let broker = ScriptedBroker(journeys: { _, _, _, time in
            time == nil ? [ride("Jubilee", at: now, walkFirst: 8)] : [ride("DLR", at: now.addingTimeInterval(-300), walkFirst: 8)]
        })
        let s = store(broker, walk: false)
        await s.load(trip, preference: nil, modes: nil, followed: { nil })
        #expect(broker.asks.last == "journey CTN 940GZZLUCYF - - 0752 20261015")
        #expect(s.options.map(line) == ["DLR", "Jubilee"] && s.options.allSatisfy { !$0.legs[0].isWalking })
    }
}

// MARK: A saved route, planned leg by leg

struct CommuteRouteResolverTests {
    let change = C237.northGreenwich

    @Test func eachLegIsPlannedFromWhereTheLastGetsInAndTheWholeTripPriced() async throws {
        let broker = ScriptedBroker(journeys: { from, _, _, _ in
            [ride(from == "CTN" ? "486" : "Jubilee", at: from == "CTN" ? now : now.addingTimeInterval(900))]
        }, fare: JourneyFare(totalPence: 280, display: "£2.80"))
        let route = CommuteRoute(legs: [CommuteLeg(from: C237.home, to: change, mode: "national-rail"), CommuteLeg(from: change, to: C237.work)])
        let planned = try #require(await CommuteRouteResolver(broker: broker).resolve(route, departing: now))
        #expect(broker.asks[0] == "journey CTN 940GZZLUNGW rail - 0800 20261015")
        #expect(broker.asks[1] == "journey 940GZZLUNGW 940GZZLUCYF tube - 0810 20261015")
        #expect(broker.asks[2].hasPrefix("fare CTN 940GZZLUCYF 486+Jubilee tube,51.4866,0.0314,51.5035,-0.0187,202610150800,CTN,940GZZLUCYF,486|tube,"))
        #expect(broker.asks[2].hasSuffix(" 0800 20261015"))
        #expect(planned.durationMinutes == 25 && planned.transferNote == "1 change" && planned.fare?.totalPence == 280)
    }

    @Test func theTypedLineComesFirstAndAnyModeIsTriedWhenItsOwnHasNone() async {
        let broker = ScriptedBroker(journeys: { _, _, modes, _ in modes == nil ? [ride("Jubilee", at: now), ride("DLR", at: now)] : [] })
        let leg = CommuteLeg(from: C237.home, to: C237.work, mode: "dlr", line: "dlr")
        #expect(await CommuteRouteResolver(broker: broker).options(for: leg, at: now).map(line) == ["DLR", "Jubilee"])
        #expect(broker.asks.count == 2)
        #expect(await CommuteRouteResolver(broker: broker).linesRunning(on: leg, at: now) == ["Jubilee", "DLR"], "as the planner orders them")
        #expect(await CommuteRouteResolver(broker: broker).linesRunning(on: CommuteLeg(from: C237.home), at: now).isEmpty)
    }

    @Test func aLinesNameSaysItsMode() {
        #expect(CommuteLeg.mode(forLine: "Victoria") == "tube" && CommuteLeg.mode(forLine: "Windrush") == "overground")
        #expect(CommuteLeg.mode(forLine: "180") == "bus" && CommuteLeg.mode(forLine: "SL3") == "bus" && CommuteLeg.mode(forLine: "Southeastern") == nil)
        #expect(TfLLine.id(for: "Hammersmith & City") == "hammersmith-city" && TfLLine.id(for: "Southeastern") == nil)
        #expect(TfLLine.id(for: C237.departure("N1", to: "X", at: now)) == "n1")
    }
}

// MARK: The board's journeys (the Watch's)

@MainActor
struct BoardJourneysTests {
    let fastest = PlannerPreference(enabledModes: "tube", priority: "fastest", byPreferredMode: false)

    @Test func aSilentFailureKeepsThemAndAFullLoadClearsThem() async {
        let up = C237Flag()
        let broker = ScriptedBroker(journeys: { _, _, _, _ in if up.isSet { throw URLError(.timedOut) }; return [ride("Jubilee", at: now)] })
        let s = BoardJourneys(broker: broker, deadlines: HeldDeadlines())
        await s.load(from: C237.home, to: C237.work, preference: fastest, silent: false)
        #expect(s.routes.count == 1 && broker.asks == ["journey CTN 940GZZLUCYF - fastest - -"])
        up.set()
        await s.load(from: C237.home, to: C237.work, preference: fastest, silent: true)
        #expect(s.routes.count == 1)
        await s.load(from: C237.home, to: C237.work, preference: fastest, silent: false)
        #expect(s.routes.isEmpty)
        await s.load(from: C237.home, to: nil, preference: fastest, silent: false)
        #expect(broker.asks.count == 3, "no destination, no question")
    }
}

// MARK: Find a Station

@MainActor
struct StationSearchStoreTests {
    let all: Set<String> = ["tube", "overground", "dlr", "elizabeth-line", "tram", "bus", "rail"]
    let epping = Station(id: "940GZZLUEPG", name: "Epping Underground Station", modes: ["tube"])
    func store(_ broker: ScriptedBroker, _ defaults: MemoryKeyValueStore = .init()) -> StationSearchStore {
        StationSearchStore(broker: broker, search: nil, recents: RecentStations(defaults: defaults))
    }

    @Test func theBrokersRowsAreTidiedAndCutToTheModesLeftOn() async throws {
        let stop = Station(id: "490000073X", name: "Epping", modes: ["bus"])
        let broker = ScriptedBroker(search: { _ in [epping, stop] })
        let s = store(broker)
        let ask = try #require(s.begin(" epping ", favourites: [], here: nil, enabledModes: all))
        #expect(s.isLoading && s.results.isEmpty)
        await s.finish(ask, enabledModes: ["tube"])
        #expect(broker.asks == ["search epping"] && s.results.map(\.name) == ["Epping"] && !s.isLoading)
        #expect(s.begin("e", favourites: [], here: nil, enabledModes: all) == nil && s.results.isEmpty, "from two letters")
    }

    @Test func aFailureWithNothingToShowSaysWhy() async throws {
        let s = store(ScriptedBroker(search: { _ in throw BrokerError.unauthorized }))
        await s.finish(try #require(s.begin("epping", favourites: [], here: nil, enabledModes: all)), enabledModes: all)
        #expect(s.errorMessage == "API key is missing or invalid" && !s.isLoading)
    }

    @Test func offlineTheAppsOwnStationsStayAndAreSaidToBeAllThereIs() async throws {
        let gazetteer = try #require(StationGazetteer.bundled)
        let s = StationSearchStore(broker: ScriptedBroker(), search: StationSearch(gazetteer: gazetteer), recents: RecentStations(defaults: MemoryKeyValueStore()))
        let ask = try #require(s.begin("charlton", favourites: [], here: nil, enabledModes: all))
        let local = s.results
        #expect(!local.isEmpty && !s.isLoading, "at once, before the broker")
        await s.finish(ask, enabledModes: all)
        #expect(s.results == local && s.errorMessage == nil && s.listNotice == CopyKey.stateOfflineStationsOnly.text())
    }

    @Test func aPickedStationIsRememberedAndAFailedNearbyLookupKeepsThePins() async {
        let defaults = MemoryKeyValueStore(), down = C237Flag()
        let s = store(ScriptedBroker(nearby: { _ in if down.isSet { throw URLError(.timedOut) }; return [C237.home] }), defaults)
        s.picked(epping)
        #expect(RecentStations(defaults: defaults).load().map(\.id) == [epping.id])
        let fix = LocationFix(latitude: 51.48, longitude: 0.03)
        await s.loadNearby(fix, radius: 1500, types: "rail")
        down.set()
        await s.loadNearby(fix, radius: 1500, types: "rail")
        #expect(s.nearby == [C237.home])
    }

    @Test func aModeSwitchedOffHidesItsStationsAndOneWithNoModesIsNeverHidden() {
        func shown(_ s: Station, _ modes: Set<String>) -> Bool { StationSearchCleanup.matches(s, enabledModes: modes) }
        #expect(shown(Station(id: "LBG", name: "London Bridge"), ["rail"]) && !shown(Station(id: "LBG", name: "London Bridge"), ["tube"]))
        #expect(shown(Station(id: "A", name: "A", modes: ["national-rail"]), ["rail"]) && !shown(epping, ["dlr"]))
        #expect(shown(Station(id: "940GZZLUEPG", name: "Epping"), ["dlr"]))
    }
}

// MARK: Smart start

@MainActor
struct SmartStartStoreTests {
    let fix = LocationFix(coordinate: Coordinate(latitude: 51.4866, longitude: 0.0314), altitude: 0, horizontalAccuracy: 10, verticalAccuracy: -1,
                          course: -1, speed: 0, timestamp: now)
    let free = SmartStartStore.Rider(enabled: true, locked: false, onBoard: false, sheetOpen: false)

    @Test func itAsksAboutTheStopOnceInHalfAnHour() async {
        let time = C237Clock(now)
        let broker = ScriptedBroker(nearby: { _ in [C237.home] })
        let s = SmartStartStore(broker: broker, now: { time.now })
        #expect(await s.station(at: fix, rider: { free }) == C237.home)
        #expect(broker.asks == ["nearby 51.4866,0.0314 120 -"])
        #expect(await s.station(at: fix, rider: { free }) == nil)
        #expect(broker.asks.count == 1, "not even looked up again at once")
        time.advance(29 * 60)
        #expect(await s.station(at: fix, rider: { free }) == nil)
        time.advance(60)
        #expect(await s.station(at: fix, rider: { free }) == C237.home)
    }

    @Test func itNeverAsksWhenOffLockedRidingOrTooFar() async {
        let broker = ScriptedBroker(nearby: { _ in [C237.home] })
        for rider in [SmartStartStore.Rider(enabled: false, locked: false, onBoard: false, sheetOpen: false),
                      .init(enabled: true, locked: true, onBoard: false, sheetOpen: false), .init(enabled: true, locked: false, onBoard: true, sheetOpen: false)] {
            #expect(await SmartStartStore(broker: broker, now: { now }).station(at: fix, rider: { rider }) == nil)
        }
        #expect(broker.asks.isEmpty)
        let far = ScriptedBroker(nearby: { _ in [Station(id: "X", name: "X", lat: 51.4880, lon: 0.0314)] })
        #expect(await SmartStartStore(broker: far, now: { now }).station(at: fix, rider: { free }) == nil, "156 m away")
    }

    @Test func aRiderWhoBoardsDuringTheLookupIsNotAsked() async {
        var reads = 0
        let s = SmartStartStore(broker: ScriptedBroker(nearby: { _ in [C237.home] }), now: { now })
        let asked = await s.station(at: fix, rider: { reads += 1; return .init(enabled: true, locked: false, onBoard: reads > 1, sheetOpen: false) })
        #expect(asked == nil && reads == 2)
    }

    @Test func theCommuteIsOfferedOnlyWhereItStarts() async {
        let trip = Trip(origin: C237.home, destination: C237.work, direction: .toWork, reason: "")
        #expect(SmartStartStore.knownDirection(trip, at: C237.home) == .toWork && SmartStartStore.knownDirection(trip, at: C237.work) == nil)
        let s = SmartStartStore(broker: ScriptedBroker(), now: { now })
        #expect(s.departures == nil)
        await s.loadDepartures(at: C237.home)
        #expect(s.departures?.isEmpty == true, "a failure reads as no services")
    }
}

// MARK: Landing page

@MainActor
struct LandingConfigTests {
    @Test func theGreetingAndBubblesAreKeptUnderV4sKeys() throws {
        let defaults = RecordingKeyValueStore()
        let c = LandingConfig(defaults: defaults)
        #expect(defaults.writes.isEmpty && c.greeting == "Heya" && c.bubbles == LandingRules.defaultBubbles())
        c.greeting = " "
        c.move(1, by: -1); c.move(0, by: -1)
        c.addPlace(" Bank ", to: "london-bridge"); c.addPlace("Bank", to: "london-bridge"); c.addPlace(" ", to: "london-bridge")
        c.rename("london-bridge", to: "The Bridge")
        #expect(defaults.string(forKey: "landing.greeting") == " " && c.shownGreeting == "Heya")
        let stored = try JSONDecoder().decode([LandingBubble].self, from: #require(defaults.data(forKey: "landing.bubbles")))
        #expect(stored.first == LandingBubble(id: "london-bridge", name: "The Bridge", places: ["London Bridge", "Bank"]))
        #expect(Set(defaults.writes) == ["landing.greeting", "landing.bubbles"])
        #expect(LandingConfig(defaults: defaults).bubbles == c.bubbles)
        c.resetToDefaults()
        #expect(c.greeting == "Heya" && c.bubbles == LandingRules.defaultBubbles())
    }

    @Test func aPlaceIsLeftForThePlannerWithItsStartOnlyWhenChosen() {
        let defaults = RecordingKeyValueStore()
        let c = LandingConfig(defaults: defaults)
        c.sendToPlanner("Holborn", from: "Bank")
        #expect(defaults.string(forKey: "planner.prefillDestination") == "Holborn" && defaults.string(forKey: "planner.prefillStart") == "Bank")
        c.sendToPlanner("Holborn", from: nil)
        #expect(defaults.object(forKey: "planner.prefillStart") == nil)
    }
}

// MARK: Weather

/// Apple Weather, scripted.
private final class FakeWeather: WeatherSource, @unchecked Sendable {
    var error: (any Error)?, kept: SavedWeather?, calls = 0
    static func report(_ hours: [WeatherReport.Hour] = []) -> WeatherReport {
        WeatherReport(symbol: "sun.max", celsius: 14, apparentCelsius: 12, condition: "Clear", hours: hours, days: [])
    }
    func report(at place: Coordinate) async throws -> WeatherReport { calls += 1; if let error { throw error }; return Self.report() }
    func credit() async -> WeatherCredit? { nil }
    func lastSaved() -> SavedWeather? { kept }
    func save(_ saved: SavedWeather) { kept = saved }
}
private struct Refusal: Error, CustomStringConvertible { let description = "Status Code: 401" }

@MainActor
struct ForecastStoreTests {
    let time = C237Clock(now)
    let place = ForecastStore.place(location: nil, home: C237.home)
    private func store(_ source: FakeWeather, qaFailures: Int = 0) -> ForecastStore { ForecastStore(source: source, deadlines: HeldDeadlines(), qaFailures: qaFailures, now: { [time] in time.now }) }

    @Test func theForecastIsForTheRiderElseHomeElseLondon() {
        #expect(ForecastStore.place(location: LocationFix(latitude: 51, longitude: 0), home: C237.home).name == "Where you are")
        #expect(place.name == "Charlton" && ForecastStore.place(location: nil, home: nil).name == "Central London")
    }

    @Test func itIsAskedAgainAfterTenMinutesAKilometreOrByHand() async {
        let source = FakeWeather(), s = store(source)
        await s.load(place, force: false)
        time.advance(599)
        await s.load(place, force: false)
        #expect(source.calls == 1 && s.weather?.celsius == 14 && source.kept?.name == "Charlton")
        await s.load(ForecastStore.place(location: nil, home: C237.work), force: false)
        #expect(source.calls == 2, "moved")
        await s.load(ForecastStore.place(location: nil, home: C237.work), force: true)
        time.advance(600)
        await s.load(ForecastStore.place(location: nil, home: C237.work), force: false)
        #expect(source.calls == 4)
    }

    @Test func aFailureKeepsTheLastOneAndWaitsItsTurn() async {
        let source = FakeWeather(), s = store(source, qaFailures: 1)
        await s.load(place, force: false)
        #expect(source.calls == 0 && s.failures == 1 && s.retryIn == 15 && s.errorMessage?.hasPrefix("Apple Weather didn't respond") == true)
        await s.load(place, force: false)
        #expect(source.calls == 0, "before its turn")
        time.advance(15)
        await s.load(place, force: false)
        #expect(source.calls == 1 && s.failures == 0 && s.errorMessage == nil)
        source.error = Refusal()
        await s.load(place, force: true)
        #expect(s.weather != nil && s.failures == 1 && s.retryIn == 600, "Apple's refusal waits ten minutes")
    }

    @Test func theKeptForecastIsShownUntilItIsTooOld() async {
        let source = FakeWeather()
        source.kept = SavedWeather(savedAt: now, latitude: 51, longitude: 0, name: "Bank", report: FakeWeather.report())
        let s = store(source)
        #expect(s.restoreSaved() == now && s.loadedName == "Bank" && s.restoreSaved() == nil)
        time.advance(12 * 3600)
        #expect(store(source).restoreSaved() == nil)
    }

    @Test func theAdviceIsTheFirstLikelyWetHour() {
        func hour(_ h: Double, _ chance: Double) -> WeatherReport.Hour { .init(date: now.addingTimeInterval(h * 3600), symbol: "", celsius: 1, chance: chance, condition: "Rain") }
        let s = store(FakeWeather())
        #expect(s.advice(FakeWeather.report([hour(-1, 0.9), hour(0, 0.39), hour(1, 0.4)])) == .wet(hour(1, 0.4)))
        #expect(s.advice(FakeWeather.report([hour(-1, 0.9), hour(0, 0.1), hour(1, 0.1)])) == .dry(hours: 2))
    }
}

// MARK: The track a ride is drawn on

struct JourneyTracksTests {
    let points: [Coordinate?] = [Coordinate(latitude: 51.4866, longitude: 0.0314), Coordinate(latitude: 51.5035, longitude: -0.0187)]
    var track: [[Double]] { [[51.4866, 0.0314], [51.4920, 0.0150], [51.4980, -0.0010], [51.5035, -0.0187]] }

    @Test func aBusFollowsItsLinesRoad() async {
        let path = track
        let broker = ScriptedBroker(sequence: { LineSequence(lineId: $0, lineName: $0, direction: "", stations: [], stationIndex: 0, path: path) })
        let leg = C237.ride("486", "bus", C237.home, C237.work, at: now, minutes: 12)
        let tracks = JourneyTracks(broker: broker, network: nil)
        #expect(await tracks.fetched(leg, points: points)?.count == 4)
        #expect(broker.asks == ["sequence 486 CTN Canary Wharf"])
        #expect(tracks.shipped(leg, points: points) == nil)
        #expect(await JourneyTracks(broker: ScriptedBroker(), network: nil).fetched(leg, points: points) == nil)
    }

    @Test func aRailLegTakesAnyOperatorsTrackAndATubeLegOnlyItsOwn() async {
        let path = track
        let broker = ScriptedBroker(journeys: { _, _, _, _ in
            var other = C237.ride("Thameslink", "national-rail", C237.home, C237.work, at: now, minutes: 12)
            other.path = path
            return [JourneyRoute(durationMinutes: 12, departureTime: C237.stamp(now), arrivalTime: C237.stamp(now), legs: [other], transferNote: "")]
        })
        let tracks = JourneyTracks(broker: broker, network: nil)
        #expect(await tracks.fetched(C237.ride("Southeastern", "national-rail", C237.home, C237.work, at: now, minutes: 12), points: points)?.count == 4)
        #expect(await tracks.fetched(C237.ride("Jubilee", "tube", C237.home, C237.work, at: now, minutes: 12), points: points) == nil)
        #expect(broker.asks == ["journey CTN 940GZZLUCYF rail - - -", "journey CTN 940GZZLUCYF tube - - -"])
    }
}
