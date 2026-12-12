@testable import Domain
@testable import Application
@testable import Device
@testable import Presentation
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// Change 252a (lane N): the state behind the new Near me tab, with the legacy Stations screen's reach and its failure
// modes (NearbyView.swift lines 737-910). A failed fetch says so with the last good age; countdowns count from the
// fetch time; a list that is not near the rider is never called "near you" (R284, R285).

/// Scripted broker: `handler` answers every nearby call, `arrivals` every arrivals call; both are logged.
final class NearMeProvider: TransitProvider, @unchecked Sendable {
    struct Call: Equatable { let lat: Double; let lon: Double; let radius: Int?; let types: String? }
    private let lock = NSLock()
    private let _calls = Watched<[Call]>([]), _arrivalCalls = Watched<[String]>([])
    private var _handler: @Sendable (Call) async -> Result<[Station], ProviderError> = { _ in .success([]) }
    private var _arrivals: @Sendable (String) async -> FetchResult<[Departure]> = { _ in .fresh([], asOf: Date()) }
    // The test swaps these on the main actor while the store's tasks read them: both go through the lock.
    var handler: @Sendable (Call) async -> Result<[Station], ProviderError> {
        get { lock.withLock { _handler } }
        set { lock.withLock { _handler = newValue } }
    }
    var arrivals: @Sendable (String) async -> FetchResult<[Departure]> {
        get { lock.withLock { _arrivals } }
        set { lock.withLock { _arrivals = newValue } }
    }

    var calls: [Call] { _calls.value }
    var wideCalls: [Call] { calls.filter { $0.types != "bus" } }
    var busCalls: [Call] { calls.filter { $0.types == "bus" } }
    var arrivalCalls: [String] { _arrivalCalls.value }

    func nearbyStations(lat: Double, lon: Double) async throws(ProviderError) -> [Station] {
        try await nearbyStations(lat: lat, lon: lon, radius: nil, types: nil)
    }
    func nearbyStations(lat: Double, lon: Double, radius: Int?, types: String?) async throws(ProviderError) -> [Station] {
        let call = Call(lat: lat, lon: lon, radius: radius, types: types)
        _calls.update { $0.append(call) }
        await letTheQuestionBeSeen()
        return try await handler(call).get()
    }
    func stationArrivals(stationID: String, modes: String?) async -> FetchResult<[Departure]> {
        _arrivalCalls.update { $0.append(stationID) }
        await letTheQuestionBeSeen()
        return await arrivals(stationID)
    }
    func searchStations(_ query: String) async throws(ProviderError) -> [Station] { [] }
    func capabilities() async -> BrokerStatus { BrokerStatus.baseline }
    func board(_ request: BoardRequest) async throws(ProviderError) -> Sourced<BoardWire> { throw .notFound }
    func invalidate(_ request: BoardRequest) async {}
    func vehicleCalls(vehicleID: String, line: String) async -> FetchResult<[VehicleCall]> { .refused(Reason("unscripted")) }
    func railCalls(rid: String, upcoming: [String], passed: [String]) async -> FetchResult<[RailCall]> { .refused(Reason("unscripted")) }
    func lineSequence(lineID: String, stationID: String, towards: String?) async -> FetchResult<LineSequence> { .refused(Reason("unscripted")) }
}

final class Clock252: @unchecked Sendable {
    private let lock = NSLock()
    private var t = Date(timeIntervalSince1970: 1_791_000_000)
    var now: Date { lock.withLock { t } }
    func advance(_ s: Double) { lock.withLock { t = t.addingTimeInterval(s) } }
}

@Suite("Change 252a: Near me store", .endsAHang)
@MainActor
struct NearMeStoreTests {
    nonisolated static let timing = NearMeStore.Timing(wideRetry: .milliseconds(1), busRetry: .milliseconds(1),
                                           emptyRetry: .milliseconds(8), poll: .milliseconds(40))
    /// The store's retries come at once; its departures poll comes when the test fires it.
    nonisolated static func deadlines() -> HeldDeadlines { HeldDeadlines(atOnce: [timing.wideRetry, timing.emptyRetry]) }
    // Charlton (51.4865, 0.0316); ~0.0018 deg of latitude is ~200 m.
    nonisolated static let here = NearMeStore.Fix(lat: 51.4865, lon: 0.0316, accuracy: 10, at: nil)
    nonisolated static let near = NearMeStore.Fix(lat: 51.4871, lon: 0.0316, accuracy: 10, at: nil)   // ~67 m
    nonisolated static let far = NearMeStore.Fix(lat: 51.4905, lon: 0.0316, accuracy: 10, at: nil)    // ~445 m

    nonisolated static func st(_ id: String, _ name: String, d: Int, kind: String? = "station", lat: Double = 51.4865, lon: Double = 0.0316,
                   modes: [String]? = nil) -> Station {
        Station(id: id, name: name, modes: modes, lat: lat, lon: lon, distanceM: d, kind: kind)
    }
    nonisolated static func bus(_ id: String, d: Int) -> Station { st(id, "Bus \(id)", d: d, kind: "bus-stop", modes: ["bus"]) }

    nonisolated static func dep(_ line: String, _ dest: String, secs: Int, op: String? = nil, base: Date = Date()) -> Departure {
        let o = op.map { #","operator":"\#($0)""# } ?? ""
        let at = ISO8601DateFormatter().string(from: base.addingTimeInterval(Double(secs)))
        let json = #"{"line":"\#(line)","mode":"bus","platform":"","direction":"","destination":"\#(dest)","expectedAt":"\#(at)","scheduledAt":"\#(at)","secondsToArrive":\#(secs)\#(o)}"#
        return try! JSONDecoder().decode(Departure.self, from: Data(json.utf8))
    }

    struct Rig {
        let store: NearMeStore
        let provider: NearMeProvider
        let clock: Clock252
        let cache: NearbyCacheStore
        let deadlines: HeldDeadlines
    }

    func rig(settings: NearMeStore.Settings = .init(radiusM: 1500, includeBus: true, stationTypes: "rail,underground,interchange"),
             saved: NearbyCache? = nil, suite: String = UUID().uuidString) -> Rig {
        let provider = NearMeProvider()
        let clock = Clock252()
        let defaults = UserDefaults(suiteName: "n252a.\(suite)")!
        defaults.removePersistentDomain(forName: "n252a.\(suite)")
        let cache = NearbyCacheStore(defaults: defaults)
        if let saved { cache.save(saved) }
        let find = FindBoardStore(provider: provider, favourites: [], search: nil, deadlines: ImmediateDeadlines(), now: { Date() })
        let deadlines = Self.deadlines()
        let store = NearMeStore(provider: provider, find: find, cache: cache, settings: settings, timing: Self.timing, deadlines: deadlines, now: { clock.now })
        return Rig(store: store, provider: provider, clock: clock, cache: cache, deadlines: deadlines)
    }

    /// Wide answers `stations`, buses answer `buses`.
    func answer(_ p: NearMeProvider, stations: [Station], buses: [Station] = []) {
        p.handler = { call in .success(call.types == "bus" ? buses : stations) }
    }

    // MARK: reach (G8)

    @Test func aroundYouAsksWideAtThreeKmAndBusesAtSixHundredMetres() async {
        let r = rig()
        answer(r.provider, stations: [Self.st("CTN", "Charlton", d: 300)], buses: [Self.bus("490A", d: 50)])
        r.store.updateLocation(.fix(Self.here))
        await waitUntil { r.store.status == .loaded }
        #expect(r.provider.wideCalls.map(\.radius) == [3000])
        #expect(r.provider.wideCalls.first?.types == "rail,underground,interchange")
        #expect(r.provider.busCalls.map(\.radius) == [600])
        #expect(r.provider.calls.allSatisfy { $0.radius != nil }, "nothing may use the old 5+2 two-argument call")
    }

    @Test func aroundAPinTheWideSearchIsOneAndAHalfKm() async {
        let r = rig()
        answer(r.provider, stations: [Self.st("CTN", "Charlton", d: 300)])
        r.store.dropPin(lat: 51.5, lon: 0.1)
        await waitUntil { r.store.status == .loaded }
        #expect(r.provider.wideCalls.map(\.radius) == [1500])
        let first = r.provider.wideCalls.first
        #expect(first?.lat == 51.5)
        #expect(first?.lon == 0.1)
    }

    @Test func busesOffAsksNoBusSearch() async {
        let r = rig(settings: .init(radiusM: 1500, includeBus: false, stationTypes: "rail"))
        answer(r.provider, stations: [Self.st("CTN", "Charlton", d: 300)])
        r.store.updateLocation(.fix(Self.here))
        await waitUntil { r.store.status == .loaded }
        #expect(r.provider.busCalls.isEmpty)
    }

    @Test func fortyStationsAndTwentyBusStopsAreOnTheMapWhateverIsFetched() async {
        let r = rig()
        answer(r.provider, stations: (0..<40).map { Self.st("S\($0)", "S\($0)", d: $0) },
               buses: (0..<30).map { Self.bus("490\($0)", d: 100 + $0) })
        r.store.updateLocation(.fix(Self.here))
        await waitUntil { r.store.status == .loaded }
        #expect(r.store.nearby.count == 70)
        #expect(r.store.pinned.count == 60)
    }

    @Test func busStopsDrawBeforeTheSlowWideSearchLands() async {
        let r = rig()
        let gate = Gate()
        r.provider.handler = { call in
            if call.types == "bus" { return .success([Self.bus("490A", d: 50)]) }
            await gate.wait()
            return .success([Self.st("CTN", "Charlton", d: 300)])
        }
        r.store.updateLocation(.fix(Self.here))
        await waitUntil { !r.store.nearby.isEmpty }
        #expect(r.store.nearby.map(\.id) == ["490A"])
        #expect(r.store.status == .loading)
        gate.open()
        await waitUntil { r.store.status == .loaded }
        #expect(r.store.nearby.map(\.id) == ["490A", "CTN"])
    }

    @Test func busStopsDrawnFirstCarryTheirPlaceAndAge() async {
        let r = rig()
        let gate = Gate()
        r.provider.handler = { call in
            if call.types == "bus" { return .success([Self.bus("490A", d: 50)]) }
            await gate.wait()
            return .success([Self.st("CTN", "Charlton", d: 300)])
        }
        r.store.updateLocation(.fix(Self.here))
        await waitUntil { !r.store.nearby.isEmpty }
        #expect(r.store.title == .nearYou)
        #expect(r.store.selected?.id == "490A")
        #expect(r.store.walkMinutes(for: Self.bus("490A", d: 50)) != nil)
        gate.open()
        await waitUntil { r.store.status == .loaded }
    }

    @Test func locationBackAtTheSameSpotLooksAgain() async {
        let r = rig()
        answer(r.provider, stations: [Self.st("CTN", "Charlton", d: 300)])
        r.store.updateLocation(.fix(Self.here))
        await waitUntil { r.store.status == .loaded }
        r.store.updateLocation(.denied)
        #expect(r.store.status == .noLocation)
        r.store.updateLocation(.fix(Self.here))
        #expect(r.store.status == .loading)
        await waitUntil { r.store.status == .loaded }
        #expect(r.store.title == .nearYou)
    }

    @Test func aHiddenRailTwinIsNeverTheFirstThingShown() {
        let tfl = Self.st("940GZZDLWWA", "Woolwich Arsenal", d: 120, lat: 51.4888, lon: 0.0692)
        let rail = Self.st("WWA", "Woolwich Arsenal", d: 100, lat: 51.4905, lon: 0.0690, modes: ["national-rail"])
        #expect(NearMeReach.defaultSelection([rail, tfl])?.id == tfl.id)
    }

    @Test func stopsAloneAreNotAnAnswerSoTheStationSearchIsTriedAgain() async {
        let r = rig()
        let n = Counter()
        r.provider.handler = { call in
            if call.types == "bus" { return .success([Self.bus("490A", d: 50)]) }
            return n.next() <= 2 ? .failure(.offline) : .success([Self.st("CTN", "Charlton", d: 300)])
        }
        r.store.updateLocation(.fix(Self.here))
        await waitUntil { r.store.status == .loaded }
        #expect(r.store.nearby.map(\.id) == ["490A", "CTN"])
    }

    @Test func aSlowWideSearchIsAskedAgainOnceBeforeGivingUp() async {
        let r = rig()
        let n = Counter()
        r.provider.handler = { call in
            if call.types == "bus" { return .success([]) }
            return n.next() == 1 ? .failure(.timedOut) : .success([Self.st("CTN", "Charlton", d: 300)])
        }
        r.store.updateLocation(.fix(Self.here))
        await waitUntil { r.store.status == .loaded }
        #expect(r.store.status == .loaded)
        #expect(r.provider.wideCalls.count == 2)
    }

    @Test func busesAlreadyOnTheMapSurviveAFailedBusSearch() async {
        let r = rig()
        answer(r.provider, stations: [Self.st("CTN", "Charlton", d: 300)], buses: [Self.bus("490A", d: 50)])
        r.store.updateLocation(.fix(Self.here))
        await waitUntil { r.store.status == .loaded }
        r.provider.handler = { call in call.types == "bus" ? .failure(.timedOut) : .success([Self.st("CTN", "Charlton", d: 300)]) }
        r.store.updateLocation(.fix(Self.far))
        await waitUntil { r.provider.busCalls.count >= 3 }
        await waitUntil { r.store.status == .loaded }
        #expect(r.store.nearby.contains { $0.id == "490A" })
    }

    @Test func noStationsWithinTheRadiusSaysSo() async {
        let r = rig()
        answer(r.provider, stations: [])
        r.store.updateLocation(.fix(Self.here))
        await waitUntil { r.store.status != .loading && r.store.status != .idle }
        #expect(r.store.status == .empty(radiusM: 3000))
    }

    // MARK: failure keeps the last list, said to be old (G14)

    @Test func aFailedLookupKeepsTheRowsAndSaysHowOldTheyAre() async {
        let r = rig()
        answer(r.provider, stations: [Self.st("CTN", "Charlton", d: 300)])
        r.store.updateLocation(.fix(Self.here))
        await waitUntil { r.store.status == .loaded }
        let loadedAt = r.clock.now
        r.clock.advance(120)
        r.provider.handler = { _ in .failure(.offline) }
        r.store.updateLocation(.fix(Self.far))
        await waitUntil { r.store.status != .loaded }
        await waitUntil { r.store.status == .offline(since: loadedAt) }
        #expect(r.store.status == .offline(since: loadedAt))
        #expect(r.store.nearby.map(\.id) == ["CTN"])
        #expect(r.store.needsRetry)
    }

    @Test func aBrokerErrorIsFailedNotOfflineAndKeepsRows() async {
        let r = rig()
        answer(r.provider, stations: [Self.st("CTN", "Charlton", d: 300)])
        r.store.updateLocation(.fix(Self.here))
        await waitUntil { r.store.status == .loaded }
        r.provider.handler = { _ in .failure(.upstream(status: 502)) }
        r.store.updateLocation(.fix(Self.far))
        await waitUntil { if case .failed = r.store.status { true } else { false } }
        guard case .failed(let why) = r.store.status else { Issue.record("expected failed, got \(r.store.status)"); return }
        #expect(why.code == "upstream")
        #expect(r.store.nearby.map(\.id) == ["CTN"])
        #expect(r.store.needsRetry)
    }

    @Test func withNothingOnScreenAFailureIsTriedOnceMoreByItself() async {
        let r = rig()
        let n = Counter()
        r.provider.handler = { call in
            if call.types == "bus" { return .success([]) }
            // Two failures (the ask and its retry), then the empty-screen retry succeeds.
            return n.next() <= 2 ? .failure(.timedOut) : .success([Self.st("CTN", "Charlton", d: 300)])
        }
        r.store.updateLocation(.fix(Self.here))
        await waitUntil { r.store.status == .loaded }
        #expect(r.store.status == .loaded)
        #expect(r.provider.wideCalls.count == 3)
    }

    @Test func aNewerFixSupersedesAnOlderSlowLoad() async {
        let r = rig()
        let slow = Gate()
        r.provider.handler = { call in
            if call.types == "bus" { return .success(call.lat == Self.here.lat ? [Self.bus("490A", d: 50)] : []) }
            if call.lat == Self.here.lat {
                await slow.wait(endsOnCancel: false)
                return .success([Self.st("OLD", "Old", d: 10)])
            }
            return .success([Self.st("NEW", "New", d: 10)])
        }
        r.store.updateLocation(.fix(Self.here))
        await waitUntil { !r.store.nearby.isEmpty }   // its bus stops are drawn; only its slow search is out
        let older = r.store.loadTask
        r.store.updateLocation(.fix(Self.far))
        await waitUntil { r.store.nearby.map(\.id) == ["NEW"] }
        slow.open()
        await older?.value   // the older load has had its late answer
        #expect(r.store.nearby.map(\.id) == ["NEW"])
        #expect(r.store.status == .loaded)
    }

    @Test func aFixUnder150MetresFromTheLastLookupAsksNothing() async {
        let r = rig()
        answer(r.provider, stations: [Self.st("CTN", "Charlton", d: 300)])
        r.store.updateLocation(.fix(Self.here))
        await waitUntil { r.store.status == .loaded }
        let before = r.provider.calls.count
        r.store.updateLocation(.fix(Self.near))
        await r.store.loadTask?.value   // the first load, or one this fix (wrongly) began
        #expect(r.provider.calls.count == before)
        r.store.updateLocation(.fix(Self.far))
        await waitUntil { r.provider.calls.count > before }
        #expect(r.provider.calls.count > before)
    }

    @Test func afterAFailureEvenASmallMoveAsksAgain() async {
        let r = rig()
        r.provider.handler = { _ in .failure(.offline) }
        r.store.updateLocation(.fix(Self.here))
        await waitUntil { r.store.needsRetry }
        r.provider.handler = { call in .success(call.types == "bus" ? [] : [Self.st("CTN", "Charlton", d: 300)]) }
        r.store.updateLocation(.fix(Self.near))
        await waitUntil { r.store.status == .loaded }
        #expect(r.store.status == .loaded)
        #expect(!r.store.needsRetry)
    }

    @Test func aFixThatIsNotAPlaceIsIgnored() async {
        let r = rig()
        r.store.updateLocation(.fix(.init(lat: .nan, lon: 0.03, accuracy: nil, at: nil)))
        r.store.updateLocation(.fix(.init(lat: 0, lon: 0, accuracy: nil, at: nil)))
        await r.store.loadTask?.value   // none, or one these (wrongly) began
        #expect(r.provider.calls.isEmpty)
        #expect(r.store.fix == nil)
    }

    // MARK: what is shown first (G4)

    @Test func theNearestRailOrTubeStationIsSelectedAndTheMapAskedToFrameIt() async {
        let r = rig()
        answer(r.provider, stations: [Self.st("CTN", "Charlton", d: 300)], buses: [Self.bus("490A", d: 50)])
        let revision = r.store.framingRevision
        r.store.updateLocation(.fix(Self.here))
        await waitUntil { r.store.status == .loaded }
        #expect(r.store.selected?.id == "CTN")
        #expect(r.store.framingRevision > revision)
    }

    @Test func aStationYouPickedStaysPickedWhenTheListRefreshes() async {
        let r = rig()
        let stations = [Self.st("CTN", "Charlton", d: 300), Self.st("WWA", "Woolwich", d: 900)]
        answer(r.provider, stations: stations)
        r.store.updateLocation(.fix(Self.here))
        await waitUntil { r.store.status == .loaded }
        r.store.select(stations[1])
        r.store.updateLocation(.fix(Self.far))
        // The second lookup has landed (not just been asked): a loaded runner cannot pass or fail this early (KN).
        await waitUntil { r.provider.wideCalls.count >= 2 && r.store.status == .loaded }
        #expect(r.store.selected?.id == "WWA")
    }

    @Test func aPickedBusStopThatLeavesTheListIsReplaced() async {
        let r = rig()
        answer(r.provider, stations: [Self.st("CTN", "Charlton", d: 300)], buses: [Self.bus("490A", d: 50)])
        r.store.updateLocation(.fix(Self.here))
        await waitUntil { r.store.status == .loaded }
        r.store.select(Self.bus("490A", d: 50))
        answer(r.provider, stations: [Self.st("CTN", "Charlton", d: 300)], buses: [])
        r.store.updateLocation(.fix(Self.far))
        await waitUntil { r.provider.wideCalls.count >= 2 && r.store.status == .loaded }
        #expect(r.store.selected?.id == "CTN")
    }

    // MARK: pin (G6)

    @Test func droppingAPinClearsThePinsOldStationsAndSelection() async {
        let r = rig()
        answer(r.provider, stations: [Self.st("CTN", "Charlton", d: 300)])
        r.store.updateLocation(.fix(Self.here))
        await waitUntil { r.store.status == .loaded }
        let slow = Gate()
        defer { slow.open() }
        r.provider.handler = { _ in await slow.wait(); return .success([]) }
        r.store.dropPin(lat: 51.5, lon: 0.1)
        #expect(r.store.pin != nil)
        #expect(r.store.nearby.isEmpty && r.store.selected == nil)
        #expect(r.store.departures.rows.isEmpty)
        if case .nearPin = r.store.title {} else { Issue.record("title must say pin, got \(r.store.title)") }
    }

    @Test func backToYouClearsThePinShowsTheSavedListAtOnceThenRefreshes() async {
        let saved = NearbyCache(lat: Self.here.lat, lon: Self.here.lon, fetchedAt: Date(timeIntervalSince1970: 1_790_999_000),
                                stations: [Self.st("CTN", "Charlton", d: 300)])
        let r = rig(saved: saved)
        r.store.updateLocation(.fix(Self.here))
        r.store.dropPin(lat: 51.5, lon: 0.1)
        answer(r.provider, stations: [Self.st("CTN", "Charlton", d: 310)])
        r.store.backToYou()
        #expect(r.store.pin == nil)
        #expect(r.store.nearby.map(\.id) == ["CTN"], "the saved list is drawn at once")
        await waitUntil { r.store.status == .loaded }
        #expect(r.store.title == .nearYou)
    }

    @Test func anAroundYouListIsSavedAPinsIsNot() async {
        let r = rig()
        answer(r.provider, stations: [Self.st("CTN", "Charlton", d: 300)])
        #expect(r.cache.load() == nil)
        r.store.dropPin(lat: 51.5, lon: 0.1)
        await waitUntil { r.store.status == .loaded }
        #expect(r.cache.load() == nil, "stations around a dropped pin are not 'near you'")
        r.store.backToYou()
        r.store.updateLocation(.fix(Self.here))
        await waitUntil { r.store.status == .loaded }
        #expect(r.cache.load()?.stations.map(\.id) == ["CTN"])
    }

    // MARK: not "near you" when it is not (G7, G11; R284, R285)

    @Test func aSavedListWithNoFixIsLastFoundWithNoWalkMinutes() {
        let saved = NearbyCache(lat: Self.here.lat, lon: Self.here.lon, fetchedAt: Date(timeIntervalSince1970: 1_790_999_000),
                                stations: [Self.st("CTN", "Charlton", d: 300)])
        let r = rig(saved: saved)
        #expect(r.store.nearby.map(\.id) == ["CTN"])
        guard case .lastFound(let words) = r.store.title else { Issue.record("expected last found, got \(r.store.title)"); return }
        #expect(words.hasPrefix("Last found near Charlton"))
        #expect(r.store.walkMinutes(for: saved.stations[0]) == nil)
        #expect(r.store.selected?.id == "CTN")
    }

    @Test func aSavedListNearYourFixIsNearYouWithWalkMinutes() {
        let saved = NearbyCache(lat: Self.here.lat, lon: Self.here.lon, fetchedAt: Date(timeIntervalSince1970: 1_790_999_000),
                                stations: [Self.st("CTN", "Charlton", d: 300)])
        let r = rig(saved: saved)
        r.store.updateLocation(.fix(Self.near))
        #expect(r.store.title == .nearYou)
        #expect(r.store.walkMinutes(for: saved.stations[0]) == 4)
    }

    @Test func aSavedListFarFromYourFixIsLastFound() {
        let saved = NearbyCache(lat: 51.60, lon: 0.0, fetchedAt: Date(timeIntervalSince1970: 1_790_999_000),
                                stations: [Self.st("CTN", "Charlton", d: 300)])
        let r = rig(saved: saved)
        r.store.updateLocation(.fix(Self.here))
        if case .lastFound = r.store.title {} else { Issue.record("a list from 12 km away is not near you") }
    }

    @Test func locationTakenAwayStopsCallingTheListNearYouAndDropsTheWalks() async {
        let r = rig()
        answer(r.provider, stations: [Self.st("CTN", "Charlton", d: 300)])
        r.store.updateLocation(.fix(Self.here))
        await waitUntil { r.store.status == .loaded }
        #expect(r.store.title == .nearYou)
        r.store.updateLocation(.denied)
        #expect(r.store.status == .noLocation)
        #expect(r.store.fix == nil)
        if case .lastFound = r.store.title {} else { Issue.record("denied must not leave 'near you', got \(r.store.title)") }
        #expect(r.store.walkMinutes(for: Self.st("CTN", "Charlton", d: 300)) == nil)
    }

    @Test func walkMinutesNearYouComeFromTheBrokersDistance() async {
        let r = rig()
        answer(r.provider, stations: [Self.st("CTN", "Charlton", d: 300)])
        r.store.updateLocation(.fix(Self.here))
        await waitUntil { r.store.status == .loaded }
        #expect(r.store.walkMinutes(for: r.store.nearby[0]) == 4)
    }

    @Test func waitingForAFixIsLoadingNotEmpty() {
        let r = rig()
        r.store.updateLocation(.waiting)
        #expect(r.store.status == .loading)
    }

    @Test func theSearchBehindItIsRankedFromTheFixWithoutAskingTheBrokerAgain() async {
        let r = rig()
        answer(r.provider, stations: [Self.st("CTN", "Charlton", d: 300)])
        r.store.updateLocation(.fix(Self.here))
        await waitUntil { r.store.status == .loaded }
        await r.store.find.lookupTask?.value   // none, or Find's own (wrongly) begun
        #expect(r.provider.calls.allSatisfy { $0.radius != nil }, "Find's own nearby lookup must not run alongside")
    }

    // MARK: departures (G9)

    func selectedRig() async -> Rig {
        let r = rig()
        answer(r.provider, stations: [Self.st("CTN", "Charlton", d: 300)])
        r.store.updateLocation(.fix(Self.here))
        await waitUntil { r.store.status == .loaded }
        return r
    }

    @Test func activeAndSelectedFetchesAndStampsTheFetchTime() async {
        let r = await selectedRig()
        r.provider.arrivals = { _ in .fresh([Self.dep("486", "North Greenwich", secs: 120)], asOf: Date(timeIntervalSince1970: 1_791_000_005)) }
        r.store.setActive(true)
        await waitUntil { r.store.departures.freshness == .live }
        #expect(r.store.departures.stationID == "CTN")
        #expect(r.store.departures.rows.count == 1)
        #expect(r.store.departures.fetchedAt == Date(timeIntervalSince1970: 1_791_000_005), "countdowns count from the fetch time")
    }

    @Test func aFailedRefreshKeepsTheLastListSaysSoAndDoesNotBecomeNoDepartures() async {
        let r = await selectedRig()
        let first = Date(timeIntervalSince1970: 1_791_000_005)
        r.provider.arrivals = { _ in .fresh([Self.dep("486", "North Greenwich", secs: 120)], asOf: first) }
        r.store.setActive(true)
        await waitUntil { r.store.departures.freshness == .live }
        r.provider.arrivals = { _ in .offline(lastGood: nil, since: nil) }
        await r.deadlines.fireWhenAsked()
        await waitUntil { r.store.departures.freshness != .live }
        #expect(r.store.departures.freshness == .old(offline: true))
        #expect(r.store.departures.rows.count == 1)
        #expect(r.store.departures.fetchedAt == first, "the age is the last good fetch's, not now")
    }

    @Test func aBrokerFailureIsOldNotOffline() async {
        let r = await selectedRig()
        r.provider.arrivals = { _ in .stale([Self.dep("486", "North Greenwich", secs: 120)], age: .seconds(90), because: Reason("upstream")) }
        r.store.setActive(true)
        await waitUntil { r.store.departures.freshness != .loading }
        #expect(r.store.departures.freshness == .old(offline: false))
        #expect(r.store.departures.fetchedAt == r.clock.now.addingTimeInterval(-90))
    }

    @Test func nothingEverLoadedIsUnavailableNotNoDepartures() async {
        let r = await selectedRig()
        r.provider.arrivals = { _ in .refused(Reason("upstream")) }
        r.store.setActive(true)
        await waitUntil { r.store.departures.freshness != .loading }
        #expect(r.store.departures.freshness == .unavailable(offline: false))
        #expect(r.store.departures.rows.isEmpty)
    }

    @Test func anEmptyAnswerFromTheBrokerIsLiveAndEmpty() async {
        let r = await selectedRig()
        r.provider.arrivals = { _ in .fresh([], asOf: Date()) }
        r.store.setActive(true)
        await waitUntil { r.store.departures.freshness == .live }
        #expect(r.store.departures.rows.isEmpty)
        #expect(r.store.departures.notice == nil)
    }

    @Test func aPartialAnswerCarriesItsNoticeAndIsNeverTakenForComplete() async {
        let r = await selectedRig()
        r.provider.arrivals = { _ in .refused(Reason("partial", detail: "DLR times unavailable")) }
        r.store.setActive(true)
        await waitUntil { r.store.departures.freshness != .loading }
        #expect(r.store.departures.notice == "DLR times unavailable")
        #expect(r.store.departures.freshness != .live)
    }

    @Test func inactiveStopsPollingAndComingBackFetchesAtOnce() async {
        let r = await selectedRig()
        r.store.setActive(true)
        await r.deadlines.fireWhenAsked()
        await waitUntil { r.provider.arrivalCalls.count >= 2 }
        let poll = r.store.pollTask
        r.store.setActive(false)
        await poll?.value   // the poll itself has ended
        let stopped = r.provider.arrivalCalls.count
        #expect(r.store.pollTask == nil && r.deadlines.pending.isEmpty, "nothing is left that could ask")
        #expect(r.provider.arrivalCalls.count == stopped, "no fetching while the tab is away or the app is in the background")
        r.store.setActive(true)
        await waitUntil { r.provider.arrivalCalls.count > stopped }
        #expect(r.provider.arrivalCalls.count > stopped)
    }

    @Test func noSelectionNoFetching() async {
        let r = rig()
        r.store.setActive(true)
        #expect(r.store.pollTask == nil && r.deadlines.pending.isEmpty, "no poll was begun")
        #expect(r.provider.arrivalCalls.isEmpty)
    }

    @Test func pickingAnotherStationDropsTheOldRowsAtOnce() async {
        let r = await selectedRig()
        let slow = Gate()
        defer { slow.open() }
        r.provider.arrivals = { id in
            if id == "WWA" { await slow.wait() }
            return .fresh([Self.dep("486", "North Greenwich", secs: 120)], asOf: Date())
        }
        r.store.setActive(true)
        await waitUntil { r.store.departures.freshness == .live }
        r.store.select(Self.st("WWA", "Woolwich", d: 900))
        #expect(r.store.departures.stationID == "WWA")
        #expect(r.store.departures.freshness == .loading)
        #expect(r.store.departures.rows.isEmpty, "another station's buses are never shown under this name")
    }

    @Test func aLinkedNationalRailStationIsMergedIntoOneList() async {
        let r = rig()
        let tfl = Self.st("940GZZDLWWA", "Woolwich Arsenal", d: 100, lat: 51.4888, lon: 0.0692)
        let rail = Self.st("WWA", "Woolwich Arsenal", d: 120, lat: 51.4905, lon: 0.0690, modes: ["national-rail"])
        answer(r.provider, stations: [tfl, rail])
        r.store.updateLocation(.fix(.init(lat: 51.4888, lon: 0.0692, accuracy: 5, at: nil)))
        await waitUntil { r.store.status == .loaded }
        #expect(r.store.linked[tfl.id]?.id == "WWA")
        #expect(!r.store.pinned.contains { $0.id == "WWA" })
        r.provider.arrivals = { id in
            id == "WWA" ? .fresh([Self.dep("Southeastern", "Cannon Street", secs: 100, op: "Southeastern")], asOf: Date())
                        : .fresh([Self.dep("DLR", "Bank", secs: 300), Self.dep("DLR", "Lewisham", secs: 60)], asOf: Date())
        }
        r.store.setActive(true)
        await waitUntil { r.store.departures.rows.count == 3 }
        #expect(r.store.departures.rows.map(\.secondsToArrive) == [60, 100, 300])
    }

    // Review of #354, finding 1: a twin that is not fresh is never merged in as if live and complete.
    static let twinPrimaryAsOf = Date(timeIntervalSince1970: 1_791_000_005)

    /// Woolwich Arsenal: the DLR answers fresh, the linked Southeastern board answers `twin`.
    func linkedRigWith(twin: FetchResult<[Departure]>) async -> Rig {
        let r = rig()
        let tfl = Self.st("940GZZDLWWA", "Woolwich Arsenal", d: 100, lat: 51.4888, lon: 0.0692)
        let rail = Self.st("WWA", "Woolwich Arsenal", d: 120, lat: 51.4905, lon: 0.0690, modes: ["national-rail"])
        answer(r.provider, stations: [tfl, rail])
        r.store.updateLocation(.fix(.init(lat: 51.4888, lon: 0.0692, accuracy: 5, at: nil)))
        await waitUntil { r.store.status == .loaded }
        let asOf = Self.twinPrimaryAsOf
        r.provider.arrivals = { id in
            id == "WWA" ? twin : .fresh([Self.dep("DLR", "Bank", secs: 300), Self.dep("DLR", "Lewisham", secs: 60)], asOf: asOf)
        }
        r.store.setActive(true)
        await waitUntil { r.store.departures.stationID == tfl.id && r.store.departures.freshness != .loading }
        return r
    }

    func expectOnlyThePrimaryAndSaidSo(_ r: Rig, sourceLocation: SourceLocation = #_sourceLocation) {
        let d = r.store.departures
        #expect(d.rows.map(\.secondsToArrive) == [60, 300], "old twin trains are not mixed into a live list", sourceLocation: sourceLocation)
        #expect(d.linkedRailMissing, "the card says the National Rail trains are missing", sourceLocation: sourceLocation)
        #expect(d.freshness == .live, sourceLocation: sourceLocation)
        #expect(d.fetchedAt == Self.twinPrimaryAsOf, "countdowns count from the primary's own fetch, not moved by the twin's age", sourceLocation: sourceLocation)
    }

    @Test func aStaleLinkedRailTwinIsNotMergedAsLiveAndIsSaidMissing() async {
        let r = await linkedRigWith(twin: .stale([Self.dep("Southeastern", "Cannon Street", secs: 100)], age: .seconds(360),
                                                  because: Reason("upstream")))
        expectOnlyThePrimaryAndSaidSo(r)
    }

    @Test func anOfflineLinkedRailTwinIsNotMergedAsLiveAndIsSaidMissing() async {
        let r = await linkedRigWith(twin: .offline(lastGood: [Self.dep("Southeastern", "Cannon Street", secs: 100)],
                                                   since: Date(timeIntervalSince1970: 1_790_999_600)))
        expectOnlyThePrimaryAndSaidSo(r)
    }

    @Test func aRefusedLinkedRailTwinIsSaidMissing() async {
        let r = await linkedRigWith(twin: .refused(Reason("upstream")))
        expectOnlyThePrimaryAndSaidSo(r)
    }

    @Test func aLinkedRailTwinsPartialNoticeIsKept() async {
        let r = await linkedRigWith(twin: .stale([Self.dep("Southeastern", "Cannon Street", secs: 100)], age: .seconds(5),
                                                  because: Reason("partial", detail: "Southeastern times unavailable")))
        expectOnlyThePrimaryAndSaidSo(r)
        #expect(r.store.departures.notice == "Southeastern times unavailable")
    }

    // Review of #354, finding 2: the rider's earlier pick does not outlive the selection it belonged to.
    @Test func aPickBeforeAPinDoesNotKeepTheBusStopOutsideTheDoorOnceBackToYou() async {
        let r = rig()
        let ctn = Self.st("CTN", "Charlton", d: 300), wwa = Self.st("WWA", "Woolwich", d: 900)
        answer(r.provider, stations: [ctn, wwa], buses: [Self.bus("490A", d: 50)])
        r.store.updateLocation(.fix(Self.here))
        await waitUntil { r.store.status == .loaded }
        r.store.select(wwa)
        // What was saved is bus stops alone, so coming back selects the bus stop first.
        r.cache.save(NearbyCache(lat: Self.here.lat, lon: Self.here.lon, fetchedAt: Date(timeIntervalSince1970: 1_790_999_900),
                                 stations: [Self.bus("490A", d: 50)]))
        let gate = Gate()
        r.provider.handler = { call in
            if call.types == "bus" { return .success([Self.bus("490A", d: 50)]) }
            await gate.wait()
            return .success([ctn, wwa])
        }
        r.store.dropPin(lat: 51.5, lon: 0.1)
        r.store.backToYou()
        await waitUntil { r.store.selected?.id == "490A" }
        #expect(r.store.selected?.id == "490A")
        gate.open()
        await waitUntil { r.store.status == .loaded }
        #expect(r.store.selected.map(NearMeReach.isBusStop) == false, "the station beats the bus stop; the old pick was cleared with the pin")
    }

    // MARK: RV354 entry conditions for 252b (findings 3, 5, 6 and the r2 P2)

    @Test func finding3_fixesCloseToTheLoadStillRunningMakeOneWideCall() async {
        let r = rig()
        let gate = Gate()
        r.provider.handler = { call in
            if call.types == "bus" { return .success([Self.bus("490A", d: 50)]) }
            await gate.wait()
            return .success([Self.st("CTN", "Charlton", d: 300)])
        }
        r.store.updateLocation(.fix(Self.here))
        await waitUntil { !r.store.nearby.isEmpty && !r.provider.wideCalls.isEmpty }
        r.store.updateLocation(.fix(.init(lat: 51.4866, lon: 0.0316, accuracy: 10, at: nil)))   // ~11 m on
        r.store.updateLocation(.fix(Self.near))                                                  // ~67 m on
        gate.open()
        await waitUntil { r.store.status == .loaded }
        #expect(r.provider.wideCalls.count == 1, "a slow search must not restart on every settling GPS fix")
    }

    @Test func finding5_anEmptyAnswerNearTheLastListKeepsTheRowsAndAsksOnceMore() async {
        let r = rig()
        let ctn = Self.st("CTN", "Charlton", d: 300)
        answer(r.provider, stations: [ctn])
        r.store.updateLocation(.fix(Self.here))
        await waitUntil { r.store.status == .loaded }
        let before = r.provider.wideCalls.count
        let seen = Counter()
        r.provider.handler = { call in
            if call.types == "bus" { return .success([]) }
            return .success(seen.next() == 1 ? [] : [ctn])   // a glitch, then the truth
        }
        r.store.updateLocation(.fix(.init(lat: 51.4883, lon: 0.0316, accuracy: 10, at: nil)))   // ~200 m on
        await waitUntil { r.provider.wideCalls.count >= before + 2 && r.store.status == .loaded }
        #expect(r.store.nearby.map(\.id) == ["CTN"], "a glitch must not blank a good list")
        #expect(r.store.status == .loaded)
    }

    @Test func finding5_anEmptyAnswerThatRepeatsIsTheTruthAndNamesTheRadiusSearched() async {
        let r = rig()
        answer(r.provider, stations: [Self.st("CTN", "Charlton", d: 300)])
        r.store.updateLocation(.fix(Self.here))
        await waitUntil { r.store.status == .loaded }
        answer(r.provider, stations: [])
        r.store.updateLocation(.fix(.init(lat: 51.4883, lon: 0.0316, accuracy: 10, at: nil)))
        await waitUntil { if case .empty = r.store.status { return true } else { return false } }
        #expect(r.store.status == .empty(radiusM: 3000), "the station search reached 3000 m, not the setting")
        #expect(r.store.nearby.isEmpty)
    }

    @Test func finding5b_aStationSearchThatGlitchesEmptyWhileBusStopsAnswerKeepsTheStationsAndAsksOnceMore() async {
        // RV364 finding 1: bus stops almost always answer in London, so the glitch cannot be judged on the merged list.
        let r = rig()
        let ctn = Self.st("CTN", "Charlton", d: 300)
        let buses = [Self.bus("490A", d: 50)]
        answer(r.provider, stations: [ctn], buses: buses)
        r.store.updateLocation(.fix(Self.here))
        await waitUntil { r.store.status == .loaded }
        let before = r.provider.wideCalls.count
        let seen = Counter()
        r.provider.handler = { call in
            if call.types == "bus" { return .success(buses) }
            return .success(seen.next() == 1 ? [] : [ctn])   // a glitch, then the truth
        }
        r.store.updateLocation(.fix(.init(lat: 51.4883, lon: 0.0316, accuracy: 10, at: nil)))   // ~200 m on
        await waitUntil { r.provider.wideCalls.count >= before + 2 && r.store.status == .loaded }
        #expect(r.store.nearby.contains { $0.id == "CTN" }, "a glitch must not leave a bus-only list")
        #expect(r.cache.load()?.stations.contains { $0.id == "CTN" } == true, "and a bus-only list is never what is saved")
        #expect(r.store.selected.map { sel in r.store.nearby.contains { $0.id == sel.id } } ?? true,
                "the selection is never a station that is no longer listed")
    }

    @Test func finding5b_aRepeatedEmptyStationSearchWithBusStopsIsTheTruth() async {
        let r = rig()
        let buses = [Self.bus("490A", d: 50)]
        answer(r.provider, stations: [Self.st("CTN", "Charlton", d: 300)], buses: buses)
        r.store.updateLocation(.fix(Self.here))
        await waitUntil { r.store.status == .loaded }
        answer(r.provider, stations: [], buses: buses)
        r.store.updateLocation(.fix(.init(lat: 51.4883, lon: 0.0316, accuracy: 10, at: nil)))
        await waitUntil { r.store.status == .loaded && !r.store.nearby.contains { $0.id == "CTN" } }
        #expect(r.store.nearby.map(\.id) == ["490A"], "asked twice, the answer is the answer")
    }

    @Test func rv354_4_aStationThatLeavesTheListIsNoLongerSelectedOrPolled_busStopsOnly() async {
        // RV364-r2 P3: after two empty station searches the list is bus-only; the card and the polling follow the list.
        let r = rig()
        let buses = [Self.bus("490A", d: 50)]
        answer(r.provider, stations: [Self.st("CTN", "Charlton", d: 300)], buses: buses)
        r.store.updateLocation(.fix(Self.here))
        await waitUntil { r.store.status == .loaded }
        #expect(r.store.selected?.id == "CTN")
        answer(r.provider, stations: [], buses: buses)
        r.store.updateLocation(.fix(.init(lat: 51.4883, lon: 0.0316, accuracy: 10, at: nil)))
        await waitUntil { r.store.status == .loaded && !r.store.nearby.contains { $0.id == "CTN" } }
        #expect(r.store.selected?.id == "490A", "Charlton is no longer listed, so it is no longer the card")
        #expect(r.store.departures.stationID == "490A", "and its departures are no longer polled")
    }

    @Test func rv354_4_aRidersPickThatLeftTheListDoesNotBlockTheLaterUpgradeToAStation() async {
        // RV365 P3-1: the flag "the rider picked this" belongs to the pick; once the pick is replaced it must not pin a bus-stop default.
        let r = rig()
        let buses = [Self.bus("490A", d: 50)]
        answer(r.provider, stations: [Self.st("CTN", "Charlton", d: 300)], buses: buses)
        r.store.updateLocation(.fix(Self.here))
        await waitUntil { r.store.status == .loaded }
        if let ctn = r.store.nearby.first(where: { $0.id == "CTN" }) { r.store.select(ctn) }
        answer(r.provider, stations: [], buses: buses)
        r.store.updateLocation(.fix(.init(lat: 51.4883, lon: 0.0316, accuracy: 10, at: nil)))   // ~200 m on
        await waitUntil { r.store.status == .loaded && !r.store.nearby.contains { $0.id == "CTN" } }
        #expect(r.store.selected?.id == "490A")
        answer(r.provider, stations: [Self.st("WWA", "Woolwich Arsenal", d: 200)], buses: buses)
        r.store.updateLocation(.fix(.init(lat: 51.4900, lon: 0.0316, accuracy: 10, at: nil)))   // ~190 m on
        await waitUntil { r.store.status == .loaded && r.store.nearby.contains { $0.id == "WWA" } }
        #expect(r.store.selected?.id == "WWA", "the bus stop was the store's default, so a station found later takes over")
    }

    @Test func rv354_4_anEmptyListLeavesNothingSelectedSoTheEmptyCardShows() async {
        let r = rig()
        answer(r.provider, stations: [Self.st("CTN", "Charlton", d: 300)])
        r.store.updateLocation(.fix(Self.here))
        await waitUntil { r.store.status == .loaded }
        answer(r.provider, stations: [])
        r.store.updateLocation(.fix(.init(lat: 51.4883, lon: 0.0316, accuracy: 10, at: nil)))
        await waitUntil { if case .empty = r.store.status { return true } else { return false } }
        #expect(r.store.selected == nil, "no station is listed, so none is selected")
        #expect(r.store.departures.stationID == nil)
    }

    @Test func finding6_theOldPlacesBusStopsAreNeitherReusedNorSavedAtTheNewPlace() async {
        let r = rig()
        answer(r.provider, stations: [Self.st("CTN", "Charlton", d: 300)], buses: [Self.bus("490A", d: 50)])
        r.store.updateLocation(.fix(Self.here))
        await waitUntil { r.store.status == .loaded }
        #expect(r.store.nearby.contains { $0.id == "490A" })
        let wwa = Self.st("WWA", "Woolwich", d: 200, lat: 51.4955, lon: 0.0316)
        r.provider.handler = { call in call.types == "bus" ? .failure(.offline) : .success([wwa]) }
        r.store.updateLocation(.fix(.init(lat: 51.4955, lon: 0.0316, accuracy: 10, at: nil)))   // ~1 km on
        await waitUntil { r.store.status == .loaded && r.store.nearby.contains { $0.id == "WWA" } }
        #expect(!r.store.nearby.contains { $0.id == "490A" }, "a bus stop a kilometre back is not near this place")
        #expect(r.cache.load()?.stations.contains { $0.id == "490A" } != true, "and is never saved as this place's list")
    }

    @Test func r2_underAPinTheRidersOwnBusStopPickSurvivesTheWideAnswer() async {
        let r = rig()
        let gate = Gate()
        let pickable = Self.bus("490B", d: 50)
        r.provider.handler = { call in
            if call.types == "bus" { return .success([pickable]) }
            await gate.wait()
            return .success([Self.st("CTN", "Charlton", d: 300)])
        }
        r.store.dropPin(lat: 51.5, lon: 0.1)
        await waitUntil { !r.store.nearby.isEmpty }
        r.store.select(pickable)
        gate.open()
        await waitUntil { r.store.status == .loaded }
        #expect(r.store.selected?.id == "490B", "the rider's own pick is never replaced by the wide answer")
    }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    func next() -> Int { lock.withLock { n += 1; return n } }
}

