@testable import TestSupport
@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
import Foundation
import Testing

// M0-FIX3 (Change 300, M0-P2-S-1): Stations > Map with a mode filter whose nearest place is beyond the map said "Search for a
// station above, or turn on Location." although Location was on (the blue dot was drawn) and List mode listed the place. The
// empty map panel must say what is true: with Location on it never says "turn on Location"; when the selected modes have no place
// on the map it says so and offers the nearest one (a tap shows it); only a denied/off Location says "turn on Location".

@Suite("M0-FIX3: empty Stations map panel", .endsAHang)
@MainActor
struct NearMeEmptyMapM0Fix3Tests {
    private let now = Date(timeIntervalSince1970: 1_791_000_000)
    typealias St = NearMeStoreTests

    private func store(_ stations: [Station] = [], buses: [Station] = []) async -> (NearMeStore, NearMeProvider) {
        let provider = NearMeProvider()
        provider.handler = { call in .success(call.types == "bus" ? buses : stations) }
        let defaults = UserDefaults(suiteName: "m0f3.\(UUID().uuidString)")!
        let find = FindBoardStore(provider: provider, favourites: [], search: nil, deadlines: ImmediateDeadlines(), now: { Date() })
        let s = NearMeStore(provider: provider, find: find, cache: NearbyCacheStore(defaults: defaults),
                            settings: .init(radiusM: 1500, includeBus: true, stationTypes: "rail"),
                            timing: St.timing, deadlines: NearMeStoreTests.deadlines(), now: { Date(timeIntervalSince1970: 1_791_000_000) })
        return (s, provider)
    }

    private func loaded(_ stations: [Station], buses: [Station] = []) async -> NearMeStore {
        let (s, _) = await store(stations, buses: buses)
        s.updateLocation(.fix(St.here))
        await waitForLookup(s)
        return s
    }

    private func build(_ s: NearMeStore) -> NearMeModel { NearMeModelBuilder.build(s, .init(now: now, gazetteer: StationGazetteer.bundled)) }

    /// The rider stands at Charlton (St.here). North Greenwich is ~1.6 km north: beyond the 400 m the map frames around the rider.
    private let charlton = St.st("CTN", "Charlton", d: 10, modes: ["national-rail"])
    private func northGreenwich(d: Int = 1560) -> Station { St.st("940GZZLUNGW", "North Greenwich", d: d, lat: 51.5005, modes: ["tube"]) }
    private func other(_ id: String, _ name: String, d: Int, lat: Double) -> Station { St.st(id, name, d: d, lat: lat, modes: ["tube"]) }

    private func mentionsLocation(_ p: Phrase?) -> Bool {
        guard let p else { return false }
        return [CopyVariant.full, .short, .spoken].contains { p.text($0).localizedCaseInsensitiveContains("location") }
    }

    // MARK: the defect

    @Test func withTheNearestOfTheModeBeyondTheMapThePanelSaysNoneOnTheMapAndNamesTheNearestWithItsWalk() async {
        let s = await loaded([charlton, northGreenwich()])
        s.toggleFilter(.tube)
        let m = build(s)
        #expect(m.card == nil)
        #expect(m.status == nil, "Location is on and the lookup worked: no status capsule")
        #expect(m.emptyCard?.key == .nearMeCardNoneOnMap)
        #expect(m.emptyCard?.text() == "No Underground stops on the map.")
        #expect(!mentionsLocation(m.emptyCard), "Location is on (the rider's dot is drawn): never 'turn on Location'")
        #expect(m.rider != nil)
        #expect(m.emptyNearest?.id == "940GZZLUNGW")
        #expect(m.emptyNearest?.label.key == .nearMeCardNearest)
        #expect(m.emptyNearest?.label.text().hasPrefix("Nearest: North Greenwich, ") == true)
        #expect(m.emptyNearest?.label.text().hasSuffix(" min") == true)
        #expect(m.emptyNearest?.label.text(.spoken).hasSuffix("minutes walk") == true)
    }

    @Test func theNearestOfSeveralPlacesOfTheModeIsTheClosestNotTheFirstListed() async {
        let s = await loaded([charlton, other("FARTUBE", "Far Tube", d: 2400, lat: 51.508), northGreenwich(d: 1560), other("MIDTUBE", "Mid Tube", d: 1900, lat: 51.503)])
        s.toggleFilter(.tube)
        #expect(build(s).emptyNearest?.id == "940GZZLUNGW")
    }

    @Test func theNearestIsOneThePillsLetThroughNotANearerPlaceOfAnotherMode() async {
        let s = await loaded([charlton, St.st("DLRNEAR", "Near DLR", d: 600, lat: 51.492, modes: ["dlr"]), northGreenwich()])
        s.toggleFilter(.tube)
        let m = build(s)
        #expect(m.emptyNearest?.id == "940GZZLUNGW")
        #expect(m.emptyCard?.text() == "No Underground stops on the map.")
    }

    @Test func tappingTheNearestShowsItItsCardOpensAndTheMapFramesTheRiderAndIt() async {
        let s = await loaded([charlton, northGreenwich()])
        s.toggleFilter(.tube)
        let before = s.framingRevision
        guard let id = build(s).emptyNearest?.id, let place = s.nearby.first(where: { $0.id == id }) else {
            Issue.record("no nearest offered"); return
        }
        s.show(place)   // what NearMeAction.showNearest(id) does in the host
        #expect(s.framingRevision > before, "the map is told to frame again")
        let after = build(s)
        #expect(after.card?.stationID == "940GZZLUNGW")
        #expect(after.emptyCard == nil)
        #expect(after.emptyNearest == nil)
        #expect(after.framing.points.contains { abs($0.latitude - 51.5005) < 0.0001 }, "the map frames the place it was asked to show")
        #expect(after.framing.points.contains { abs($0.latitude - St.here.lat) < 0.0001 }, "and the rider, so the way between is in view")
        #expect(after.rider != nil)
    }

    @Test func theMapGoesBackToTheRidersBoxWhenSomethingElseIsPickedOrTheFilterIsCleared() async {
        let s = await loaded([charlton, northGreenwich()])
        s.toggleFilter(.tube)
        s.show(northGreenwich())
        #expect(build(s).framing.riderCentred == false)
        s.select(charlton)   // another pick
        #expect(s.shownID == nil)
        #expect(build(s).framing.riderCentred == true)
    }

    // MARK: honest about what is on the map

    @Test func aPlaceOfTheModeThatIsOnTheMapIsNeverCalledOffTheMap() async {
        // 150 m north: inside the box the map frames around the rider. The panel says to tap it, and offers no "nearest".
        let s = await loaded([charlton, other("NEARTUBE", "Near Tube", d: 150, lat: 51.4878)])
        s.toggleFilter(.tube)
        let m = build(s)
        #expect(m.markers.map(\.id) == ["NEARTUBE"])
        #expect(m.card == nil)
        #expect(m.emptyCard?.key == .nearMeCardPick)
        #expect(m.emptyCard?.text() == "Tap a station on the map.")
        #expect(m.emptyNearest == nil)
    }

    @Test func aSelectedPlaceHasACardAndNoEmptyPanelAtAll() async {
        let s = await loaded([charlton, northGreenwich()])
        s.select(charlton)
        let m = build(s)
        #expect(m.card?.stationID == "CTN")
        #expect(m.emptyCard == nil)
        #expect(m.emptyNearest == nil)
    }

    // MARK: only a really-off Location says "turn on Location"

    @Test func aDeniedLocationStillSaysTurnOnLocationAndOffersNoNearest() async {
        let (s, _) = await store([northGreenwich()])
        s.updateLocation(.denied)
        let m = build(s)
        #expect(m.status?.text.key == .nearMeStatusNoLocation)
        #expect(m.emptyCard?.key == .nearMeCardEmpty)
        #expect(m.emptyCard?.text() == "Search for a station above, or turn on Location.")
        #expect(m.emptyNearest == nil)
    }

    @Test func aLocationNotYetKnownKeepsTheExistingWords() async {
        let (s, _) = await store([northGreenwich()])
        #expect(build(s).emptyCard?.key == .nearMeCardEmpty)
        #expect(build(s).emptyNearest == nil)
    }

    @Test func withAFixNoModePillEverSendsTheRiderToTurnOnLocation() async {
        let s = await loaded([charlton, northGreenwich(), St.st("EL", "Elizabeth Stop", d: 900, lat: 51.494, modes: ["elizabeth-line"])],
                             buses: [St.bus("490A", d: 50)])
        #expect(s.fix != nil)
        for mode in StationModeFilter.allCases {
            s.clearFilter(); s.toggleFilter(mode)
            let m = build(s)
            #expect(!mentionsLocation(m.emptyCard), "\(mode): \(m.emptyCard?.text() ?? "nil")")
            #expect(!mentionsLocation(m.emptyNearest?.label), "\(mode)")
            #expect(m.status?.text.key != .nearMeStatusNoLocation, "\(mode)")
        }
    }

    @Test func aModeWithNoPlaceAnywhereKeepsItsOwnEmptyStateAndNeverBlamesLocation() async {
        // Nothing nearby of the mode at all: the screen's own "No Cable car stops nearby" panel shows; the card slot never says "turn on Location".
        let s = await loaded([charlton, northGreenwich()])
        s.toggleFilter(.cableCar)
        let m = build(s)
        #expect(m.markers.isEmpty)
        #expect(m.filteredOutMarkers > 0)
        #expect(!mentionsLocation(m.emptyCard))
        #expect(m.emptyNearest == nil)
    }

    @Test func aDroppedPinNeverSaysTurnOnLocationEither() async {
        let (s, _) = await store([charlton, northGreenwich()])
        s.updateLocation(.denied)
        s.dropPin(lat: 51.4865, lon: 0.0316)
        await waitForLookup(s)
        s.toggleFilter(.dlr)
        let m = build(s)
        #expect(m.card == nil)
        #expect(!mentionsLocation(m.emptyCard), "a pin was dropped: places are looked up round it with Location off")
    }

    @Test func aFailedOrOfflineLookupWithAFixDoesNotBlameLocationInTheCardSlot() async {
        let (s, p) = await store()
        p.handler = { _ in .failure(.offline) }
        s.updateLocation(.fix(St.here))
        await waitForLookup(s)
        let m = build(s)
        #expect(s.fix != nil)
        #expect(!mentionsLocation(m.emptyCard), "\(s.status): \(m.emptyCard?.text() ?? "nil")")
    }

    // MARK: copy

    @Test func theNewWordsHaveShortAndSpokenFormsAndTheirPlaceholders() {
        let none = Phrase(.nearMeCardNoneOnMap, text: ["modes": "Bus or DLR"])
        #expect(none.text() == "No Bus or DLR stops on the map.")
        #expect(none.text(.spoken) == "No Bus or DLR stops on the map.")
        let nearest = Phrase(.nearMeCardNearest, text: ["name": "North Greenwich", "n": "36"])
        #expect(nearest.text() == "Nearest: North Greenwich, 36 min")
        #expect(nearest.text(.spoken) == "Nearest: North Greenwich, 36 minutes walk")
        #expect(Phrase(.nearMeCardNearestNoWalk, text: ["name": "North Greenwich"]).text() == "Nearest: North Greenwich")
        #expect(Phrase(.nearMeCardPick).text() == "Tap a station on the map.")
        #expect(Phrase(.nearMeCardSearchOnly).text() == "Search for a station above.")
    }
}
