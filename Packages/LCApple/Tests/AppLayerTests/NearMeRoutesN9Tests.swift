@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
import Foundation
import Testing

// Lane N9 (K24): a Saved row, and a stop restored from an old cache, say their routes ("380 · 486") when the latest nearby
// answer knows them, and never invent them; a long list shows at most six routes and counts the rest ("+18").

@Suite("N9: routes on Saved rows and a capped route list", .timeLimit(.minutes(5)))
@MainActor
struct NearMeRoutesN9Tests {
    private let now = Date(timeIntervalSince1970: 1_791_000_000)

    private func loaded(buses: [Station], stations: [Station] = []) async -> (NearMeStore, NearMeProvider) {
        let provider = NearMeProvider()
        provider.handler = { call in .success(call.types == "bus" ? buses : stations) }
        let defaults = UserDefaults(suiteName: "n9.\(UUID().uuidString)")!
        let find = FindBoardStore(provider: provider, favourites: [], search: nil, now: { Date() })
        let store = NearMeStore(provider: provider, find: find, cache: NearbyCacheStore(defaults: defaults),
                                settings: .init(radiusM: 1500, includeBus: true, stationTypes: "rail,underground,interchange"),
                                timing: NearMeStoreTests.timing, now: { Date(timeIntervalSince1970: 1_791_000_000) })
        store.updateLocation(.fix(NearMeStoreTests.here))
        await waitForLookup(store)
        #expect(store.status == .loaded, "load ended as \(store.status)")
        return (store, provider)
    }

    private func build(_ s: NearMeStore, saved: [Station] = []) -> NearMeModel {
        NearMeModelBuilder.build(s, .init(saved: saved, now: now, gazetteer: StationGazetteer.bundled))
    }

    private func stop(_ id: String, _ name: String, lines: [String]? = nil, lat: Double = 51.4870, lon: Double = 0.0316) -> Station {
        var b = NearMeStoreTests.st(id, name, d: 100, kind: "bus-stop", lat: lat, lon: lon, modes: ["bus"])
        b.stopLetter = "M"
        b.lines = lines
        return b
    }

    // MARK: Saved rows fill their routes from the latest answer

    @Test func aSavedStopStoredBeforeRoutesExistedTakesTheRoutesOfTheLatestNearbyAnswer() async {
        let (s, _) = await loaded(buses: [stop("490M", "Nadine Street", lines: ["380", "486"])])
        let savedCopy = stop("490M", "Nadine Street", lines: nil)
        let saved = build(s, saved: [savedCopy]).sections.first { $0.kind == .saved }?.rows.first
        #expect(saved?.isSaved == true)
        #expect(saved?.lines?.value == "380 · 486", "the Saved row reads like the live row, not 'Bus'")
    }

    @Test func aSavedStopTheAnswerDoesNotKnowKeepsTodaysWording() async {
        let (s, _) = await loaded(buses: [stop("490M", "Nadine Street", lines: ["380", "486"])])
        let other = stop("490Z", "Park Road", lines: nil)
        let saved = build(s, saved: [other]).sections.first { $0.kind == .saved }?.rows.first
        #expect(saved?.lines?.value == "Bus", "no routes known: never invent them")
    }

    // W (K24, JB 20 Oct "GO WITH A"): a bus stop the latest answer lists with NO routes says "No regular buses", but only when the
    // answer carries route data (a neighbour has routes, or the list is explicitly empty). Routes merely UNKNOWN stay "Bus" (K32 review).
    private func row(_ s: NearMeStore, _ id: String) -> NearMeListRow? { build(s).sections.last?.rows.first { $0.id == id } }

    @Test func aStopTheAnswerListsWithNoRoutesSaysNoRegularBusesWhenTheAnswerCarriesRoutes() async {
        let (s, _) = await loaded(buses: [stop("490F", "Charlton Athletic Football Club", lines: nil),
                                          stop("490M", "Nadine Street", lines: ["380", "486"])])
        #expect(row(s, "490F")?.lines?.value == "No regular buses", "Near me row")
        #expect(row(s, "490M")?.lines?.value == "380 · 486")
        let saved = build(s, saved: [stop("490F", "Charlton Athletic Football Club", lines: nil)]).sections.first { $0.kind == .saved }?.rows.first
        #expect(saved?.lines?.value == "No regular buses", "saved row the answer lists empty")
    }

    @Test func anExplicitEmptyRoutesListIsKnownEmptyEvenAlone() async {
        let (s, _) = await loaded(buses: [stop("490F", "Charlton Athletic Football Club", lines: [])])
        #expect(row(s, "490F")?.lines?.value == "No regular buses")
    }

    @Test func noRouteDataAnywhereInTheAnswerMeansUnknownSoItStaysBus() async {
        // An old broker (or an old cache restored at launch) sends no routes for any stop: that is "don't know", not "none".
        let (s, _) = await loaded(buses: [stop("490F", "Charlton Athletic Football Club", lines: nil), stop("490M", "Nadine Street", lines: nil)])
        #expect(row(s, "490F")?.lines?.value == "Bus")
        #expect(row(s, "490M")?.lines?.value == "Bus")
        let saved = build(s, saved: [stop("490F", "Charlton Athletic Football Club", lines: nil)]).sections.first { $0.kind == .saved }?.rows.first
        #expect(saved?.lines?.value == "Bus")
    }

    @Test func theNoRegularBusesRowIsKeptAndVoiceOverSaysTheSameWords() async {
        let (s, _) = await loaded(buses: [stop("490F", "Charlton Athletic Football Club", lines: nil), stop("490M", "Nadine Street", lines: ["380"])])
        let r = row(s, "490F")
        #expect(r != nil)
        #expect(r?.accessibilityLabel.contains("No regular buses") == true)
    }

    @Test func aBusStationNeverSaysNoRegularBuses() async {
        var station = NearMeStoreTests.st("490G", "Some Bus Station", d: 100, kind: "bus-station", modes: ["bus"])
        station.lines = nil
        var empty = station
        empty.lines = []
        let (s, _) = await loaded(buses: [stop("490M", "Nadine Street", lines: ["380"])], stations: [station])
        #expect(row(s, "490G")?.lines?.value == "Bus")
        let (t, _) = await loaded(buses: [], stations: [empty])
        #expect(row(t, "490G")?.lines?.value == "Bus", "even an explicit empty list: a station is not a stop")
    }

    @Test func theLatestEmptyAnswerBeatsRoutesSeenEarlierInTheRun() async {
        let (s, provider) = await loaded(buses: [stop("490F", "Charlton Athletic Football Club", lines: ["99"]), stop("490M", "Nadine Street", lines: ["380"])])
        let latest = [stop("490F", "Charlton Athletic Football Club", lines: nil), stop("490M", "Nadine Street", lines: ["380"])]
        provider.handler = { call in .success(call.types == "bus" ? latest : []) }
        s.dropPin(lat: 51.4871, lon: 0.0317)
        await boundedWait { !s.nearby.contains(where: { $0.id == "490F" && $0.lines == nil }) }
        #expect(row(s, "490F")?.lines?.value == "No regular buses", "the event-day stop's newest answer wins over an older '99'")
    }

    @Test func aStopTheAnswerDoesNotListStaysBusNotNoRegularBuses() async {
        let (s, _) = await loaded(buses: [stop("490M", "Nadine Street", lines: ["380"])])
        let saved = build(s, saved: [stop("490F", "Charlton Athletic Football Club", lines: nil)]).sections.first { $0.kind == .saved }?.rows.first
        #expect(saved?.lines?.value == "Bus", "unknown routes are not 'no regular buses'")
    }

    @Test func noRegularBusesNeverAppliesToAStation() async {
        let (s, _) = await loaded(buses: [], stations: [NearMeStoreTests.st("940GZZA", "Somewhere", d: 100, kind: "station", modes: ["tube"])])
        #expect(build(s).sections.last?.rows.first?.lines?.value == "Underground")
    }

    @Test func noRegularBusesCopyHasShortAndSpokenWording() {
        #expect(CopyKey.nearMeNoRegularBuses.text() == "No regular buses")
        #expect(CopyKey.nearMeNoRegularBuses.text(.short) == "No regular buses")
        #expect(CopyKey.nearMeNoRegularBuses.text(.spoken) == "No regular buses")
    }

    @Test func theLatestAnswerWinsOverRoutesSavedLongAgo() async {
        let (s, _) = await loaded(buses: [stop("490M", "Nadine Street", lines: ["380", "486"])])
        let saved = build(s, saved: [stop("490M", "Nadine Street", lines: ["53"])]).sections.first { $0.kind == .saved }?.rows.first
        #expect(saved?.lines?.value == "380 · 486")
    }

    @Test func aSavedStopKeepsItsOwnRoutesWhenTheAnswerHasNone() async {
        let (s, _) = await loaded(buses: [stop("490M", "Nadine Street", lines: nil)])
        let saved = build(s, saved: [stop("490M", "Nadine Street", lines: ["53"])]).sections.first { $0.kind == .saved }?.rows.first
        #expect(saved?.lines?.value == "53")
    }

    @Test func routesSeenOnceStillFillASavedRowAfterTheStopLeavesTheList() async {
        let (s, provider) = await loaded(buses: [stop("490M", "Nadine Street", lines: ["380", "486"])])
        provider.handler = { _ in .success([NearMeStoreTests.st("940GZZFAR", "Far Away", d: 900, kind: "station", modes: ["tube"])]) }
        s.dropPin(lat: 51.50, lon: 0.0)
        await boundedWait { s.nearby.first?.id != "940GZZFAR" }
        #expect(!s.nearby.contains { $0.id == "490M" })
        let saved = build(s, saved: [stop("490M", "Nadine Street", lines: nil)]).sections.first { $0.kind == .saved }?.rows.first
        #expect(saved?.lines?.value == "380 · 486", "the routes TfL listed for the stop are remembered while the app runs")
    }

    // MARK: Cap

    @Test func aStopWithTwentyFourRoutesShowsSixAndCountsTheRest() {
        var big = stop("490B", "Big Interchange")
        big.lines = (1...24).map { String($0 * 10) }
        #expect(FindBoardModel.linesText(big) == "10 · 20 · 30 · 40 · 50 · 60 · +18")
    }

    @Test func sixRoutesAreAllShownAndSevenShowsSixAndPlusOne() {
        var six = stop("490B", "Six")
        six.lines = ["1", "2", "3", "4", "5", "6"]
        #expect(FindBoardModel.linesText(six) == "1 · 2 · 3 · 4 · 5 · 6")
        var seven = six
        seven.lines = ["1", "2", "3", "4", "5", "6", "7"]
        #expect(FindBoardModel.linesText(seven) == "1 · 2 · 3 · 4 · 5 · 6 · +1")
    }

    @Test func aStationsOfficialLineNamesAreNeverCounted() {
        var hub = NearMeStoreTests.st("HUBSRA", "Stratford", d: 100, modes: ["tube", "dlr", "national-rail"])
        hub.lines = ["Central", "Jubilee", "DLR", "Elizabeth line", "Overground", "Lioness", "Mildmay", "Suffragette"]
        #expect(FindBoardModel.linesText(hub) == "Central · Jubilee · DLR · Elizabeth line · Overground · Lioness · Mildmay · Suffragette · National Rail")
    }

    @Test func theNearMeRowAppliesTheCapToo() async {
        var big = stop("490B", "Big Interchange")
        big.lines = (1...24).map { String($0 * 10) }
        let (s, _) = await loaded(buses: [big])
        #expect(build(s).sections.last?.rows.first?.lines?.value == "10 · 20 · 30 · 40 · 50 · 60 · +18")
    }
}

// MARK: C (K13): Near me is the default Stations tab

@Suite("N9: Near me is the default Stations tab")
@MainActor
struct NearMeDefaultN9Tests {
    private func fresh() throws -> UserDefaults {
        let name = "n9-default-\(UUID().uuidString)"
        let d = try #require(UserDefaults(suiteName: name))
        d.removePersistentDomain(forName: name)
        return d
    }
    private func flags(_ d: UserDefaults, _ a: String...) -> LabsFlags { LabsFlags(defaults: d, launch: DebugLaunch(arguments: ["app"] + a)) }

    @Test func aRiderWhoNeverChoseGetsNearMe() throws {
        let d = try fresh()
        #expect(LabsFlag.defaultOn.contains(.newNearMe) && LabsFlag.built.contains(.newNearMe))
        #expect(flags(d).isOn(.newNearMe))
        #expect(d.object(forKey: "labs.flags") == nil && d.object(forKey: LabsFlags.offKey) == nil, "reading the default writes nothing")
    }

    @Test func anExplicitOffIsKept() throws {
        let d = try fresh()
        d.set(["newNearMe"], forKey: LabsFlags.offKey)
        #expect(!flags(d).isOn(.newNearMe), "a rider who turned New Near me off keeps the original Stations screen")
    }

    @Test func anExplicitOnIsKeptAndClassicAndSafeModeKeepTheOriginal() throws {
        let d = try fresh()
        d.set(["newNearMe"], forKey: "labs.flags")
        #expect(flags(d).isOn(.newNearMe))
        let c = try fresh()
        c.set(["classic": true], forKey: LabsLook.key)
        #expect(!flags(c).isOn(.newNearMe), "Classic keeps the original Stations screen")
        let safe = try fresh()
        #expect(!flags(safe, "-themeSafeMode", "1").isOn(.newNearMe), "safe mode keeps the original Stations screen")
    }

    @Test func savedHomeAndWorkAreNotTouchedByTheDefault() throws {
        let d = try fresh()
        d.set(Data("home".utf8), forKey: "homeWork.stand-in")
        let before = d.dictionaryRepresentation().filter { $0.key.hasPrefix("homeWork") || $0.key.hasPrefix("labs") }.mapValues { "\($0)" }
        _ = flags(d).isOn(.newNearMe)
        let after = d.dictionaryRepresentation().filter { $0.key.hasPrefix("homeWork") || $0.key.hasPrefix("labs") }.mapValues { "\($0)" }
        #expect(before == after)
    }
}
