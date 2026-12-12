@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// Change 252b (lane N): the Near me card, markers, list and status lines, built from the store (NearMeModelBuilder).

@Suite("Change 252b: Near me model", .endsAHang)
@MainActor
struct NearMeModelBuilderTests {
    private let now = Date(timeIntervalSince1970: 1_791_000_000)

    private func store(saved: NearbyCache? = nil, _ stations: [Station] = [], buses: [Station] = []) async -> (NearMeStore, NearMeProvider) {
        let provider = NearMeProvider()
        provider.handler = { call in .success(call.types == "bus" ? buses : stations) }
        let defaults = UserDefaults(suiteName: "n252b.\(UUID().uuidString)")!
        let cache = NearbyCacheStore(defaults: defaults)
        if let saved { cache.save(saved) }
        let find = FindBoardStore(provider: provider, favourites: [], search: nil, deadlines: ImmediateDeadlines(), now: { Date() })
        let s = NearMeStore(provider: provider, find: find, cache: cache, settings: .init(radiusM: 1500, includeBus: true, stationTypes: "rail"),
                            timing: NearMeStoreTests.timing, deadlines: NearMeStoreTests.deadlines(), now: { Date(timeIntervalSince1970: 1_791_000_000) })
        return (s, provider)
    }

    private func loaded(_ stations: [Station], buses: [Station] = []) async -> (NearMeStore, NearMeProvider) {
        let (s, p) = await store(stations, buses: buses)
        s.updateLocation(.fix(NearMeStoreTests.here))
        await waitForLookup(s)
        return (s, p)
    }

    private func build(_ s: NearMeStore, _ i: NearMeModelBuilder.Inputs = .init(now: Date(timeIntervalSince1970: 0), gazetteer: StationGazetteer.bundled)) -> NearMeModel {
        var inputs = i; inputs.now = now
        return NearMeModelBuilder.build(s, inputs)
    }

    private func busStop() -> Station {
        var b = NearMeStoreTests.bus("490A", d: 50)
        b.stopLetter = "M"; b.towards = "North Greenwich"; b.heading = "N"
        return b
    }

    // MARK: glyph clusters

    @Test func aHubShowsItsModesInBadgeOrderAndDropsTheBus() {
        let hub = NearMeStoreTests.st("H", "Hub", d: 10, modes: ["bus", "dlr", "tube", "national-rail"])
        #expect(StationGlyph.cluster(for: hub) == [.tube, .dlr, .nationalRail])
    }

    @Test func aLoneBusStopKeepsItsBusGlyphAndALinkedRailTwinIsAdded() {
        #expect(StationGlyph.cluster(for: NearMeStoreTests.bus("490A", d: 10)) == [.bus])
        let tfl = NearMeStoreTests.st("940GZZDLWWA", "Woolwich Arsenal", d: 10, modes: ["dlr"])
        #expect(StationGlyph.cluster(for: tfl, extra: ["national-rail"]) == [.dlr, .nationalRail])
    }

    @Test func fourModesAreCappedAtThree() {
        let big = NearMeStoreTests.st("B", "Big", d: 10, modes: ["tube", "dlr", "overground", "national-rail"])
        #expect(StationGlyph.cluster(for: big).count == 3)
    }

    // MARK: card

    @Test func aBusStopCardSaysStopAndTheSignAloneNeverPlatformOrBothDirections() async {
        let (s, p) = await loaded([], buses: [busStop()])
        s.select(busStop())
        let t0 = Date(timeIntervalSince1970: 1_791_000_000)
        p.arrivals = { _ in .fresh([NearMeStoreTests.dep("486", "North Greenwich", secs: 120, base: t0)], asOf: t0) }
        s.setActive(true)
        await boundedWait { s.departures.freshness != .live }
        let card = build(s, .init(now: t0, gazetteer: StationGazetteer.bundled)).card
        #expect(card?.stop?.text() == "Stop M")
        #expect(card?.kind?.text() == "Bus stop")
        #expect(card?.direction?.sign?.text() == "towards North Greenwich")
        #expect(card?.direction?.heading == nil, "a flag is official signage: shown alone, no heading and no arrow")
        #expect(card?.direction?.headingPoint == nil)
        let point = card?.rows.first?.point?.text()
        #expect(point == nil || point?.hasPrefix("Platform") == false, "a bus row is never a Platform")
        #expect(card?.rows.first?.countdown.value == "2 min")
        #expect(card?.glyphs == [.bus])
    }

    @Test func aBoardingPointIsAStopForBusAndTramAndAPlatformOnlyOnRail() {
        #expect(NearMePoint.phrase(mode: "bus", point: "M")?.text() == "Stop M")
        #expect(NearMePoint.phrase(mode: "tram", point: "2")?.text() == "Stop 2")
        #expect(NearMePoint.phrase(mode: "river-bus", point: "Greenwich Pier")?.text().hasPrefix("Platform") == false)
        #expect(NearMePoint.phrase(mode: "national-rail", point: "2")?.text() == "Platform 2")
        #expect(NearMePoint.phrase(mode: "bus", point: "")?.text() == nil)
    }

    @Test func theSignAloneOrTheWorkedOutBoundNeverBoth() {
        let signed = NearMePoint.direction(towards: "North Greenwich", heading: "N")
        #expect(signed?.sign != nil && signed?.heading == nil && signed?.headingPoint == nil)
        let worked = NearMePoint.direction(towards: nil, heading: "N")
        #expect(worked?.sign == nil && worked?.headingPoint == .n)
    }

    @Test func aStopWithOnlyAHeadingShowsTheWorkedOutBoundWithItsArrow() async {
        var b = busStop(); b.towards = nil
        let (s, _) = await loaded([], buses: [b])
        s.select(b)
        let card = build(s).card
        #expect(card?.direction?.sign == nil)
        #expect(card?.direction?.headingPoint == .n)
    }

    @Test func aDepartureSignIsShownAloneNeverBoth() async {
        let (s, p) = await loaded([NearMeStoreTests.st("CTN", "Charlton", d: 300)])
        s.select(NearMeStoreTests.st("CTN", "Charlton", d: 300))
        p.arrivals = { _ in .fresh([NearMeStoreTests.dep("Southeastern", "Cannon Street", secs: 100)], asOf: Date(timeIntervalSince1970: 1_791_000_000)) }
        s.setActive(true)
        await boundedWait { s.departures.freshness != .live }
        let rows = build(s).card?.rows ?? []
        #expect(rows.count == 1)
        #expect(rows.first?.direction == nil, "no sign from the broker and nothing worked out: no direction rather than a guess")
    }

    @Test func theCardNotesNeverFallSilentAndAnOldListSaysHowOld() async {
        let (s, p) = await loaded([NearMeStoreTests.st("CTN", "Charlton", d: 300)])
        s.select(NearMeStoreTests.st("CTN", "Charlton", d: 300))
        #expect(build(s).card?.notes.map { $0.key } == [.nearMeDeparturesLoading])
        p.arrivals = { _ in .fresh([], asOf: Date(timeIntervalSince1970: 1_791_000_000)) }
        s.setActive(true)
        await boundedWait { s.departures.freshness != .live }
        #expect(build(s).card?.notes.map { $0.key } == [.nearMeDeparturesNone])
    }

    @Test func theEmptyCardSaysWhatToDo() async {
        let (s, _) = await store()
        #expect(build(s).emptyCard?.key == .nearMeCardEmpty)
        #expect(build(s).card == nil)
    }

    // MARK: status

    @Test func noLocationOpensSettingsFromTheCapsule() async {
        let (s, _) = await store()
        s.updateLocation(.denied)
        let m = build(s)
        #expect(m.status?.text.key == .nearMeStatusNoLocation)
        #expect(m.status?.action == .openSettings)
        #expect(m.listNote?.key == .findNearbyNoLocation)
    }

    @Test func aPinLookupIsNamedAndBusyAndAnEmptyAnswerNamesTheRadius() async {
        let (s, _) = await store()
        s.dropPin(lat: 51.5, lon: 0.1)
        let m = build(s)
        #expect(m.pinBanner)
        #expect(m.status?.text.key == .nearMeStatusFindingPin)
        #expect(m.status?.busy == true)
        await boundedWait { s.status == .loading }
        let empty = build(s)
        #expect(empty.emptyCard?.text() == "No stations within 1500 m")
    }

    // MARK: list

    @Test func aListThatIsOnlyWhereStationsWereLastFoundIsNeverNearYouAndHasNoWalkMinutes() async {
        let saved = NearbyCache(lat: 51.0, lon: 0.5, fetchedAt: Date(timeIntervalSince1970: 1_790_999_000),
                                stations: [NearMeStoreTests.st("CTN", "Charlton", d: 300)])
        let (s, _) = await store(saved: saved)
        s.updateLocation(.fix(NearMeStoreTests.here))
        let m = build(s)
        let section = m.sections.first
        #expect(section?.kind == .lastFound)
        #expect(section?.rows.allSatisfy { $0.walk == nil } == true)
    }

    @Test func theCardSaysNoWalkDistanceForAListThatIsOnlyWhereStationsWereLastFound() async {
        // RV364 finding 2: a distance measured from where the list was found is not "walk" from the rider.
        let saved = NearbyCache(lat: 51.0, lon: 0.5, fetchedAt: Date(timeIntervalSince1970: 1_790_999_000),
                                stations: [NearMeStoreTests.st("CTN", "Charlton", d: 300)])
        let (s, _) = await store(saved: saved)
        s.updateLocation(.fix(NearMeStoreTests.here))
        let m = build(s)
        #expect(m.sections.first?.kind == .lastFound)
        #expect(m.card != nil, "the saved list opens with a card")
        #expect(m.card?.distance == nil, "no walk distance under a last-found list")
        #expect(m.card?.walk == nil)
    }

    @Test func savedStationsHeadTheListAndLinkedRailIsNotListedTwice() async {
        let tfl = NearMeStoreTests.st("940GZZDLWWA", "Woolwich Arsenal", d: 100, lat: 51.4888, lon: 0.0692)
        let rail = NearMeStoreTests.st("WWA", "Woolwich Arsenal", d: 120, lat: 51.4905, lon: 0.0690, modes: ["national-rail"])
        let (s, _) = await store([tfl, rail])
        s.updateLocation(.fix(.init(lat: 51.4888, lon: 0.0692, accuracy: 5, at: nil)))
        await waitForLookup(s)
        let m = build(s, .init(saved: [NearMeStoreTests.st("CTN", "Charlton", d: 0)], now: Date(), gazetteer: StationGazetteer.bundled))
        #expect(m.sections.map(\.kind) == [.saved, .near])
        #expect(m.sections.last?.rows.map(\.id) == ["940GZZDLWWA"])
        #expect(m.markers.map(\.id) == ["940GZZDLWWA"])
    }

    // MARK: map

    @Test func theRiderAtAStationGetsAHaloOnItAndAFarRiderDoesNot() async {
        let (s, _) = await loaded([NearMeStoreTests.st("CTN", "Charlton", d: 0)])
        #expect(build(s).rider?.atStationID == "CTN")
        s.updateLocation(.fix(NearMeStoreTests.far))
        #expect(build(s).rider?.atStationID == nil)
    }

    @Test func anUnknownAccuracyOrABusStopNeverPutsTheHaloOnAStation() async {
        let (s, _) = await loaded([NearMeStoreTests.st("CTN", "Charlton", d: 0)], buses: [NearMeStoreTests.bus("490A", d: 0)])
        s.updateLocation(.fix(.init(lat: 51.4865, lon: 0.0316, accuracy: nil, at: nil)))
        #expect(build(s).rider?.atStationID == nil)
        #expect(build(s).rider != nil)
    }

    @Test func aStaleFixIsNotDrawnAsWhereTheRiderIsNow() async {
        let (s, _) = await loaded([NearMeStoreTests.st("CTN", "Charlton", d: 0)])
        s.updateLocation(.fix(.init(lat: 51.4865, lon: 0.0316, accuracy: 10, at: now.addingTimeInterval(-60))))
        #expect(build(s).rider != nil)
        s.updateLocation(.fix(.init(lat: 51.4865, lon: 0.0316, accuracy: 10, at: now.addingTimeInterval(-600))))
        #expect(build(s).rider == nil)
    }

    @Test func roundADroppedPinNoWalkTimeIsClaimedForTheRider() async {
        let (s, _) = await loaded([NearMeStoreTests.st("CTN", "Charlton", d: 300)])
        #expect(build(s).markers.first?.walkMinutes != nil)
        s.dropPin(lat: 51.4905, lon: 0.0316)
        await boundedWait { s.nearby.isEmpty }
        let m = build(s)
        #expect(m.pinBanner)
        #expect(!m.markers.isEmpty)
        #expect(m.markers.allSatisfy { $0.walkMinutes == nil })
        #expect(m.sections.flatMap(\.rows).allSatisfy { $0.walk == nil })
        #expect(m.card?.walk == nil)
    }

    @Test func theMapFramesABoxAroundTheRiderNotTheStations() async {
        let (s, _) = await loaded([NearMeStoreTests.st("CTN", "Charlton", d: 300)])
        let framing = build(s).framing
        #expect(framing.riderCentred)
        #expect(framing.points.count == 5)
    }
}

// G15 (Change 252b): while the app is locked nothing on the Stations map acts: no "Search this area", no locate.
@Suite("Change 252b: Near me lock rule (G15)")
@MainActor
struct NearMeLockRuleTests {
    private let here = NearMeCoordinate(latitude: 51.4865, longitude: 0.0316)
    private let far = NearMeCoordinate(latitude: 51.4965, longitude: 0.0316)   // about 1.1 km north

    @Test func searchHereIsOfferedOnlyWhenTheRiderMovedTheMapAwayAndNothingIsBusy() {
        #expect(NearMeMapMode.searchHereOffered(userTookMap: true, locked: false, busy: false, centre: far, lookupOrigin: here))
        #expect(!NearMeMapMode.searchHereOffered(userTookMap: false, locked: false, busy: false, centre: far, lookupOrigin: here))
        #expect(!NearMeMapMode.searchHereOffered(userTookMap: true, locked: false, busy: true, centre: far, lookupOrigin: here))
        #expect(!NearMeMapMode.searchHereOffered(userTookMap: true, locked: false, busy: false, centre: here, lookupOrigin: here))
        #expect(!NearMeMapMode.searchHereOffered(userTookMap: true, locked: false, busy: false, centre: nil, lookupOrigin: here))
    }

    @Test func lockedNeitherOffersSearchHereNorAllowsLocate() {
        #expect(!NearMeMapMode.searchHereOffered(userTookMap: true, locked: true, busy: false, centre: far, lookupOrigin: here))
        #expect(!NearMeMapMode.searchHereOffered(userTookMap: true, locked: true, busy: false, centre: far, lookupOrigin: nil))
        #expect(!NearMeMapMode.locateAllowed(locked: true))
        #expect(NearMeMapMode.locateAllowed(locked: false))
    }

    @Test func lockedDropsEveryNearMeAction() {
        final class Box: @unchecked Sendable { var seen: [NearMeAction] = [] }
        let box = Box()
        let locked = ChassisLockGate.nearMeSend({ box.seen.append($0) }, lock: AppLockState(isLocked: true))
        locked(.locate); locked(.searchHere(far)); locked(.dropPin(far)); locked(.select("CTN"))
        #expect(box.seen.isEmpty)
        let open = ChassisLockGate.nearMeSend({ box.seen.append($0) }, lock: AppLockState(isLocked: false))
        open(.locate); open(.searchHere(far))
        #expect(box.seen == [.locate, .searchHere(far)])
    }
}
