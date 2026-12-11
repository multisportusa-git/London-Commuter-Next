@testable import Application
@testable import Device
@testable import Domain
@testable import TestSupport
import Foundation
import Testing

// The rider's commute, moved from the views' target (12 Dec 2026): what it saves and under which keys, and which trip it
// makes. The keys and the JSON are v4's and may never change (tree CLAUDE.md).

@MainActor
struct CommuteStoreTests {
    /// Thursday 15 Oct 2026, 08:00 London: a morning. `nonisolated`: read by the clocks.
    nonisolated static let morning = Date(timeIntervalSince1970: 1_792_047_600)
    let time = C237Clock(CommuteStoreTests.morning)
    let home = Station(id: "CTN", name: "Charlton", lat: 51.4866, lon: 0.0314)
    let work = Station(id: "940GZZLUCYF", name: "Canary Wharf", lat: 51.5035, lon: -0.0187)
    let pub = Station(id: "940GZZLUEPK", name: "Epping", lat: 51.6937, lon: 0.1139)
    static let homeJSON = #"{"id":"CTN","lat":51.4866,"lon":0.0314,"name":"Charlton"}"#
    static let workJSON = #"{"id":"940GZZLUCYF","lat":51.5035,"lon":-0.0187,"name":"Canary Wharf"}"#

    /// The rider's location the store reads (allowed, precise; no fix until a test gives one).
    func rider(at fix: LocationFix? = nil) -> RiderLocation {
        RiderLocation(status: .authorizedWhenInUse, isPrecise: true, location: fix, request: {})
    }
    func store(_ defaults: any KeyValueStore, _ arguments: [String] = [], direction: Clock? = nil, location: RiderLocation? = nil) -> CommuteStore {
        let time = time
        let wall = Clock(source: { time.now })
        return CommuteStore(defaults: defaults, launch: DebugLaunch(arguments: arguments), gazetteer: .bundled, location: location ?? rider(),
                            clock: direction ?? wall, wallClock: wall)
    }
    func route(_ from: Station, _ to: Station, line: String = "") -> CommuteRoute {
        CommuteRoute(legs: [CommuteLeg(from: from, to: to, mode: "tube", line: line)])
    }
    /// A phone with Home and Work saved, as v4 wrote them.
    func saved(_ more: [String: Any] = [:]) -> RecordingKeyValueStore {
        RecordingKeyValueStore(["commute.build10Migrated": true, "commute.home": Self.homeJSON, "commute.work": Self.workJSON].merging(more) { $1 })
    }

    // MARK: Loading

    @Test func v4sSavedValuesLoadAndNothingIsWrittenBack() throws {
        let leg = #"{"from":\#(Self.homeJSON),"id":"3F2504E0-4F89-41D3-9A0C-0305E82C3301","line":"Jubilee","mode":"tube","to":\#(Self.workJSON)}"#
        let defaults = saved(["commute.morningRoute": #"{"legs":[\#(leg)]}"#, "commute.eveningReverses": false])
        let s = store(defaults)
        #expect(s.home == home && s.work == work)
        #expect(s.morningRoute?.legs.first?.line == "Jubilee")
        #expect(s.morningRoute?.legs.first?.id.uuidString == "3F2504E0-4F89-41D3-9A0C-0305E82C3301")
        #expect(s.eveningRoute == nil && !s.eveningReversesMorning)
        #expect(defaults.writes.isEmpty, "loading writes nothing: \(defaults.writes)")
    }

    @Test func anUnreadableHomeIsKeptAsideAndNotRebuilt() {
        let defaults = RecordingKeyValueStore(["commute.home": "{broken", "lastStation.id": "X", "lastStation.name": "X",
                                               "route.destination.id": "Y", "route.destination.name": "Y"])
        let s = store(defaults)
        #expect(s.home == nil && s.work == nil)
        #expect(defaults.string(forKey: "commute.home") == "{broken")
        #expect(defaults.string(forKey: "commute.home.unreadable") == "{broken")
    }

    @Test func build9sRouteBecomesHomeAndWorkOnce() {
        let defaults = RecordingKeyValueStore(["lastStation.id": "CTN", "lastStation.name": "Charlton", "lastStation.lat": 51.4866, "lastStation.lon": 0.0314,
                                               "route.destination.id": "940GZZLUCYF", "route.destination.name": "Canary Wharf",
                                               "route.destination.lat": 51.5035, "route.destination.lon": -0.0187])
        let s = store(defaults)
        #expect(s.home == home && s.work == work)
        #expect(defaults.writes == ["commute.build10Migrated", "commute.home", "commute.work"], "and they are saved")
        #expect(sortedJSON(defaults.string(forKey: "commute.home")) == sortedJSON(Self.homeJSON))
        s.home = nil
        #expect(store(defaults).home == nil, "once only")
    }

    @Test func aQALaunchValueIsUsedAndNeverSaved() {
        let other = #"{"id":"LBG","name":"London Bridge"}"#
        let defaults = saved()
        let s = store(defaults, ["-qa.commute.home", Data(other.utf8).base64EncodedString(), "-qaTab", "settings", "-qaSettings", "maps"])
        #expect(s.home?.id == "LBG")
        s.home = pub
        #expect(defaults.string(forKey: "commute.home") == Self.homeJSON, "the rider's own stays")
        #expect(s.selectedTab == .settings && s.settingsPath == [.maps])
    }

    @Test func aPinSavedBeforeItsIntentWasRecordedIsDropped() {
        let pin = #"{"route":{"legs":[]},"setAt":0,"tripKey":"a>b"}"#
        #expect(store(saved(["commute.pinned": pin])).commuteSaved.pin == nil)
        let known = #"{"oneOff":false,"route":{"legs":[]},"setAt":0,"tripKey":"a>b"}"#
        #expect(store(saved(["commute.pinned": known])).commuteSaved.pin?.tripKey == "a>b")
    }

    // MARK: Saving

    @Test func eachChangeIsWrittenUnderV4sKeyInV4sShape() throws {
        let defaults = saved()
        let s = store(defaults)
        s.setDetour(origin: home, destination: pub)
        #expect(sortedJSON(defaults.string(forKey: "commute.detour"))
                == sortedJSON(#"{"destination":{"id":"940GZZLUEPK","lat":51.6937,"lon":0.1139,"name":"Epping"},"origin":\#(Self.homeJSON),"setAt":\#(Int(Self.morning.timeIntervalSinceReferenceDate))}"#))
        s.clearDetour()
        #expect(defaults.object(forKey: "commute.detour") == nil)
        var route = route(home, work, line: "Jubilee")
        route.legs[0].id = try #require(UUID(uuidString: "3F2504E0-4F89-41D3-9A0C-0305E82C3301"))
        let routeJSON = #"{"legs":[{"from":\#(Self.homeJSON),"id":"3F2504E0-4F89-41D3-9A0C-0305E82C3301","line":"Jubilee","mode":"tube","to":\#(Self.workJSON)}]}"#
        #expect(s.saveMorning(route, eveningReverses: true) == nil)
        #expect(sortedJSON(defaults.string(forKey: "commute.morningRoute")) == sortedJSON(routeJSON))
        #expect(defaults.object(forKey: "commute.eveningReverses") as? Bool == true)
        let trip = try #require(s.trip())
        s.pin(route, for: trip, startAt: Self.morning)
        let seconds = Int(Self.morning.timeIntervalSinceReferenceDate)
        #expect(sortedJSON(defaults.string(forKey: "commute.pinned"))
                == sortedJSON(#"{"madeOnDetour":false,"oneOff":false,"route":\#(routeJSON),"setAt":\#(seconds),"startAt":\#(seconds),"tripKey":"charlton>canary wharf"}"#))
        #expect(Set(defaults.writes.map { $0.replacingOccurrences(of: "-", with: "") })
                == ["commute.detour", "commute.morningRoute", "commute.eveningRoute", "commute.eveningReverses", "commute.pinned"])
    }

    @Test func aFlipIsSavedWithItsTimeAndForgottenWhenItIsWhatTheAppWouldChoose() {
        let defaults = saved()
        let s = store(defaults)
        #expect(s.trip()?.direction == .toWork)
        s.flip()
        #expect(defaults.string(forKey: "commute.manualDirection") == CommuteDirection.toHome.rawValue)
        #expect(defaults.object(forKey: "commute.manualSetAt") as? Date == Self.morning)
        #expect(s.trip()?.reason == "Your pick")
        #expect(store(defaults).trip()?.direction == .toHome, "and survives a relaunch")
        s.flip()
        #expect(defaults.object(forKey: "commute.manualDirection") == nil && defaults.object(forKey: "commute.manualSetAt") == nil)
        #expect(s.trip()?.reason == "Morning")
    }

    // MARK: Which trip

    @Test func aFlipHoldsFourHoursAndADetourEight() {
        let s = store(saved())
        s.flip()
        time.advance(4 * 3600 - 1)
        #expect(s.trip()?.reason == "Your pick")
        time.advance(1)
        #expect(s.trip()?.reason != "Your pick")
        s.setDetour(origin: home, destination: pub)
        time.advance(8 * 3600 - 1)
        #expect(s.hasDetour && s.trip()?.destination == pub)
        time.advance(1)
        #expect(!s.hasDetour && s.trip()?.destination != pub)
    }

    /// `-qaHour` moves the direction only: how long ago something was set is real time.
    @Test func theAppClockSetsTheDirectionAndTheWallClockTheAges() {
        let s = store(saved(), direction: Clock(fixed: Self.morning, hourOverride: 18))
        #expect(s.trip()?.direction == .toHome)
        s.flip()
        time.advance(4 * 3600)
        #expect(s.trip()?.reason == "Evening")
    }

    @Test func theEveningFollowsItsOwnRouteElseTheMorningReversed() throws {
        let s = store(saved(), direction: Clock(fixed: Self.morning, hourOverride: 18))
        #expect(s.saveMorning(route(home, work, line: "Jubilee"), eveningReverses: true) == nil)
        var trip = try #require(s.trip())
        #expect(s.commuteRoute(for: trip)?.origin == work && s.commuteRoute(for: trip)?.destination == home)
        #expect(s.saveEvening(route(work, home, line: "DLR")) == nil)
        trip = try #require(s.trip())
        #expect(s.commuteRoute(for: trip)?.legs.first?.line == "DLR")
        #expect(!s.eveningReversesMorning)
    }

    @Test func legsTheWrongWayRoundAreRefusedAndChangeNothing() {
        let defaults = saved()
        let s = store(defaults)
        #expect(s.saveMorning(route(work, home), eveningReverses: true, builtByHand: true)?.contains("run from Work to Home") == true)
        #expect(defaults.writes.isEmpty && s.home == home && s.work == work)
    }

    @Test func aJourneyPickedForTheTripIsFollowedAndAOneOffNamesItsOwnPlaces() throws {
        let s = store(saved())
        let trip = try #require(s.trip())
        s.pin(route(home, work, line: "Elizabeth line"), for: trip)
        #expect(s.commuteRoute(for: try #require(s.trip()))?.legs.first?.line == "Elizabeth line")
        s.pin(route(pub, work), for: trip, oneOff: true)
        let oneOff = try #require(s.trip())
        #expect(oneOff.origin == pub && oneOff.isThisTripOnly && oneOff.isDetour)
        s.clearPinned()
        #expect(s.trip()?.origin == home)
        s.pin(route(home, work, line: "Elizabeth line"), for: trip)
        time.advance(4 * 3600)
        #expect(s.commuteRoute(for: try #require(s.trip())) == nil, "held four hours")
    }

    @Test func theBoardingStopIsOnlyForTheTripItWasSetFor() throws {
        let s = store(saved())
        let trip = try #require(s.trip())
        s.setBoardingStop(pub, for: trip)
        #expect(s.boardingStop(for: trip) == pub && s.boardingStopID == pub.id)
        s.flip()
        #expect(s.boardingStop(for: try #require(s.trip())) == nil)
    }

    @Test func toWorkAndToHomeEndADetourAndSetTheDirection() {
        let s = store(saved())
        s.setDetour(origin: home, destination: pub)
        s.choose(.toHome)
        #expect(!s.hasDetour && s.trip()?.direction == .toHome && s.selectedTab == .toHome)
        s.openCustomLegs()
        #expect(s.selectedTab == .toHome && s.wantsCustomLegs)
    }

    // MARK: A one-off trip from where the rider is

    @Test func aOneOffStartsAtTheStationTheRiderIsAtElseAtTheCommutesOrigin() async {
        let aldgate = Station(id: "940GZZLUALD", name: "Aldgate", lat: 51.5143, lon: -0.0755)
        let fix = LocationFix(coordinate: Coordinate(latitude: 51.5140, longitude: -0.0750), altitude: 0, horizontalAccuracy: 20, verticalAccuracy: -1, timestamp: Self.morning)
        let location = rider(at: fix)
        let near = ScriptedBroker(nearby: { _ in [Station(id: "490000001A", name: "Aldgate Station", lat: 51.5141, lon: -0.0751), aldgate] })
        let s = store(saved(), location: location)
        await s.startDetour(to: pub, nearest: NearestStation(broker: near))
        #expect(s.trip()?.origin == aldgate && s.trip()?.destination == pub)
        #expect(near.asks == ["nearby 51.514,-0.075 800 -"])
        s.clearDetour()
        await s.startDetour(to: pub, nearest: NearestStation(broker: ScriptedBroker()))
        #expect(s.trip()?.origin == work, "the lookup failed: the commute's own origin, and at this fix the rider is nearer Work (v4 CommuteView.swift:879)")
        s.clearDetour()
        let unasked = ScriptedBroker()
        location.update(location: nil)
        await s.startDetour(to: pub, nearest: NearestStation(broker: unasked))
        #expect(s.trip()?.origin == home && unasked.asks.isEmpty, "no fix, no question")
    }

    @Test func aNearMeCardOffersTheCommutesEndThatIsNotTheStationItself() {
        let s = store(saved())
        #expect(s.detours(from: pub) == [.work])
        #expect(s.detours(from: work) == [.home])
        s.flip()
        #expect(s.detours(from: pub) == [.home])
        s.setDetour(.home, from: pub)
        #expect(s.trip()?.origin == pub && s.trip()?.destination == home && s.selectedTab == .commute)
        #expect(store(RecordingKeyValueStore()).detours(from: pub).isEmpty, "no Home or Work, no offer")
    }

    // MARK: A place saved without a position (11 Dec 2026)

    /// Standing at Canary Wharf in the morning. With either place unplaced the two distances cannot be compared, the clock
    /// answers "Morning, to work", and the rider at work is sent to work.
    private var atWork: LocationFix {
        LocationFix(coordinate: Coordinate(latitude: 51.5035, longitude: -0.0187), altitude: 0, horizontalAccuracy: 20, verticalAccuracy: -1, timestamp: Self.morning)
    }

    @Test(arguments: [nil, 0.0]) func aPlacePickedWithoutAPositionTakesTheListsOwn(_ degrees: Double?) throws {
        let defaults = RecordingKeyValueStore(["commute.build10Migrated": true])
        let s = store(defaults, location: rider(at: atWork))
        s.home = Station(id: "CTN", name: "Charlton", lat: degrees, lon: degrees)
        s.work = Station(id: "940GZZLUCYF", name: "Canary Wharf", lat: degrees, lon: degrees)
        #expect(s.trip()?.direction == .toHome && s.trip()?.reason == "You're near work")
        let kept = try JSONDecoder().decode(Station.self, from: Data(#require(defaults.string(forKey: "commute.work")).utf8))
        #expect(kept.coordinate?.isUsablePlace == true, "and it is saved with it")
    }

    @Test(arguments: [#"{"id":"940GZZLUCYF","name":"Canary Wharf"}"#, #"{"id":"940GZZLUCYF","lat":0,"lon":0,"name":"Canary Wharf"}"#])
    func aPlaceAlreadySavedWithoutAPositionIsPlacedWhenLoaded(_ json: String) {
        let defaults = saved(["commute.work": json])
        let s = store(defaults, location: rider(at: atWork))
        #expect(s.trip()?.direction == .toHome)
        #expect(s.commuteSaved.work?.coordinate?.isUsablePlace == true, "the Commute tab reads the same place")
        #expect(defaults.writes.isEmpty)
    }

    @Test func aPositionThePickerGaveIsKept() {
        let s = store(saved())
        s.home = Station(id: "CTN", name: "Charlton", lat: 51.4, lon: 0.1)
        #expect(s.home?.lat == 51.4 && s.home?.lon == 0.1)
    }

    /// Not in the list: the clock answers and says so; 0/0 is not kept as if it were a place.
    @Test func aPlaceTheListDoesNotKnowLeavesTheDirectionToTheClock() {
        let s = store(saved(), location: rider(at: atWork))
        s.work = Station(id: "490000000ZZ", name: "Some Stop", lat: 0, lon: 0)
        #expect(s.trip()?.direction == .toWork && s.trip()?.reason == "Morning")
        #expect(s.work?.coordinate == nil && s.work?.name == "Some Stop")
    }
}
