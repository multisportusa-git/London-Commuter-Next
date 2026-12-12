@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
import Foundation
import Testing
import TestSupport

// Lane N8 (K13 a-d): the new Near me list reaches what the legacy Stations screen reaches and says what it says.
// (a) stations out to 3 km and the buses within 600 m are one list, nearest first; (b) a row carries its stop letter, its
// flag or heading and its modes, so two stops of one name differ; (c) a Saved row has a walk time from the rider's fix;
// (d) the list ends clear of the floating tab bar.

@Suite("N8: Near me parity with the legacy Stations screen", .endsAHang)
@MainActor
struct NearMeParityN8Tests {
    private let now = Date(timeIntervalSince1970: 1_791_000_000)

    private func loaded(_ stations: [Station], buses: [Station] = [], fix: NearMeStore.Fix = NearMeStoreTests.here) async -> NearMeStore {
        let provider = NearMeProvider()
        provider.handler = { call in .success(call.types == "bus" ? buses : stations) }
        let defaults = UserDefaults(suiteName: "n8.\(UUID().uuidString)")!
        let find = FindBoardStore(provider: provider, favourites: [], search: nil, deadlines: ImmediateDeadlines(), now: { Date() })
        let store = NearMeStore(provider: provider, find: find, cache: NearbyCacheStore(defaults: defaults),
                                settings: .init(radiusM: 1500, includeBus: true, stationTypes: "rail,underground,interchange"),
                                timing: NearMeStoreTests.timing, deadlines: NearMeStoreTests.deadlines(), now: { Date(timeIntervalSince1970: 1_791_000_000) })
        store.updateLocation(.fix(fix))
        await waitForLookup(store)
        return store
    }

    private func build(_ s: NearMeStore, saved: [Station] = []) -> NearMeModel {
        NearMeModelBuilder.build(s, .init(saved: saved, now: now, gazetteer: StationGazetteer.bundled))
    }

    private func stop(_ id: String, _ name: String, d: Int, letter: String?, towards: String?, heading: String?) -> Station {
        var b = NearMeStoreTests.st(id, name, d: d, kind: "bus-stop", modes: ["bus"])
        b.stopLetter = letter; b.towards = towards; b.heading = heading
        return b
    }

    // MARK: (a) reach

    @Test func stationsOutToThreeKmAndBusesWithinSixHundredMetresAreOneListNearestFirst() async {
        let far = [NearMeStoreTests.st("940GZZDLNGW", "North Greenwich", d: 2900, lat: 51.5005, lon: 0.0036, modes: ["tube"]),
                   NearMeStoreTests.st("940GZZDLCUS", "Custom House", d: 2400, lat: 51.5095, lon: 0.0276, modes: ["dlr"]),
                   NearMeStoreTests.st("CTN", "Charlton", d: 478, lat: 51.4865, lon: 0.0316, modes: ["national-rail"])]
        let buses = [NearMeStoreTests.bus("490A", d: 205), NearMeStoreTests.bus("490B", d: 590)]
        let s = await loaded(far, buses: buses)
        let rows = build(s).sections.last?.rows.map(\.id)
        #expect(rows == ["490A", "CTN", "490B", "940GZZDLCUS", "940GZZDLNGW"])
    }

    /// The whole path the phone takes: the store asks a real `BrokerProvider` (a stand-in for the network), which routes by the
    /// query the way the broker does. The wide answer's far stations and the bus answer's stops must both reach the list.
    @Test func throughTheRealProviderTheFarStationsAndTheBusesBothReachTheList() async {
        struct Routing: HTTPTransport {
            func data(for request: URLRequest) async throws -> (Data, URLResponse) {
                let q = request.url?.query ?? ""
                let json: String
                if q.contains("types=bus") && !q.contains("rail") {
                    json = #"[{"id":"490A","name":"Charlton Lane","modes":["bus"],"lat":51.4870,"lon":0.0330,"distanceM":205,"kind":"bus-stop","stopLetter":"F","towards":"Woolwich"}]"#
                } else {
                    json = #"[{"id":"CTN","name":"Charlton","modes":["national-rail"],"lat":51.4865,"lon":0.0316,"distanceM":478,"kind":"station"},"#
                        + #"{"id":"940GZZDLCUS","name":"Custom House","modes":["dlr"],"lat":51.5095,"lon":0.0276,"distanceM":2400,"kind":"station"},"#
                        + #"{"id":"940GZZDLNGW","name":"North Greenwich","modes":["tube"],"lat":51.5005,"lon":0.0036,"distanceM":2900,"kind":"interchange"}]"#
                }
                return (Data(json.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
        }
        let provider = BrokerProvider(endpoint: BrokerEndpoint(baseURL: URL(string: "https://broker.test")!, apiKeyHeader: "X-API-Key", apiKey: "k"),
                                      transport: Routing())
        let find = FindBoardStore(provider: provider, favourites: [], search: nil, deadlines: ImmediateDeadlines(), now: { Date() })
        let defaults = UserDefaults(suiteName: "n8.\(UUID().uuidString)")!
        let store = NearMeStore(provider: provider, find: find, cache: NearbyCacheStore(defaults: defaults),
                                settings: .init(radiusM: 1500, includeBus: true, stationTypes: "rail,underground,national-rail,interchange,bus-station,river"),
                                timing: NearMeStoreTests.timing, deadlines: NearMeStoreTests.deadlines(), now: { Date(timeIntervalSince1970: 1_791_000_000) })
        store.updateLocation(.fix(NearMeStoreTests.here))
        await waitForLookup(store)
        #expect(build(store).sections.last?.rows.map(\.id) == ["490A", "CTN", "940GZZDLCUS", "940GZZDLNGW"])
    }

    // MARK: (b) row content

    @Test func aBusRowSaysItsStopLetterAndFlagAndModeSoTwoStopsOfOneNameDiffer() async {
        let a = stop("490A", "Nadine Street", d: 100, letter: "M", towards: "Blackheath Village", heading: "N")
        let b = stop("490B", "Nadine Street", d: 110, letter: "K", towards: "Woolwich", heading: "S")
        let s = await loaded([], buses: [a, b])
        let rows = build(s).sections.last?.rows ?? []
        let m = rows.first { $0.id == "490A" }
        #expect(m?.stop?.text() == "Stop M")
        #expect(m?.direction?.sign?.text() == "towards Blackheath Village")
        #expect(m?.direction?.headingPoint == nil, "the flag is official signage: shown alone, never with the worked-out arrow")
        #expect(m?.lines?.value == "Bus")
        #expect(Set(rows.map(\.accessibilityLabel)).count == 2, "two stops of one name must sound and read differently")
        #expect(m?.accessibilityLabel.contains("Stop M") == true)
        #expect(m?.accessibilityLabel.contains("towards Blackheath Village") == true)
    }

    @Test func aStopWithNoFlagShowsTheHeadingAsTheWorkedOutBoundWithItsArrow() async {
        let a = stop("490A", "Nadine Street", d: 100, letter: "M", towards: nil, heading: "NE")
        let s = await loaded([], buses: [a])
        let row = build(s).sections.last?.rows.first
        #expect(row?.direction?.sign == nil)
        #expect(row?.direction?.headingPoint != nil)
    }

    @Test func aStationRowNamesItsModesAndHasNoStopLetter() async {
        let ctn = NearMeStoreTests.st("CTN", "Charlton", d: 478, modes: ["national-rail"])
        let s = await loaded([ctn])
        let row = build(s).sections.last?.rows.first { $0.id == "CTN" }
        #expect(row?.lines?.value == "National Rail")
        #expect(row?.stop == nil)
        #expect(row?.direction == nil)
    }

    @Test func aLinkedRailTwinsModesJoinItsStationsRow() async {
        let tfl = NearMeStoreTests.st("940GZZDLWWA", "Woolwich Arsenal", d: 100, lat: 51.4888, lon: 0.0692, modes: ["dlr"])
        let rail = NearMeStoreTests.st("WWA", "Woolwich Arsenal", d: 120, lat: 51.4905, lon: 0.0690, modes: ["national-rail"])
        let s = await loaded([tfl, rail])
        let row = build(s).sections.last?.rows.first
        #expect(row?.id == "940GZZDLWWA")
        #expect(row?.lines?.value == "DLR · National Rail")
    }

    // MARK: (c) Saved rows

    @Test func aSavedBusStopHasWalkMinutesFromTheRidersFixAndIgnoresItsOldDistance() async {
        let s = await loaded([NearMeStoreTests.st("CTN", "Charlton", d: 0)])
        // About 445 m north of the fix; the 5000 m it was saved with is not where the rider is now.
        var saved = NearMeStoreTests.st("490H", "Charlton House", d: 5000, kind: "bus-stop", lat: 51.4905, lon: 0.0316, modes: ["bus"])
        saved.stopLetter = "B"
        let rows = build(s, saved: [saved]).sections.first?.rows ?? []
        #expect(rows.first?.isSaved == true)
        // 445 m x 1.3 / 80 = 7.2 -> 8
        #expect(rows.first?.walk?.text() == "8 min")
        #expect(rows.first?.stop?.text() == "Stop B")
    }

    @Test func aSavedStationWithNoCoordinateHasNoWalkTime() async {
        let s = await loaded([NearMeStoreTests.st("CTN", "Charlton", d: 0)])
        let rows = build(s, saved: [Station(id: "WWA", name: "Woolwich Arsenal", modes: ["national-rail"])]).sections.first?.rows ?? []
        #expect(rows.first?.walk == nil)
    }

    @Test func aSavedRowClaimsNoWalkWhenTheListIsOnlyWhereStationsWereLastFoundOrRoundAPin() async {
        let saved = NearbyCache(lat: 51.0, lon: 0.5, fetchedAt: Date(timeIntervalSince1970: 1_790_999_000),
                                stations: [NearMeStoreTests.st("CTN", "Charlton", d: 300)])
        let provider = NearMeProvider()
        let defaults = UserDefaults(suiteName: "n8.\(UUID().uuidString)")!
        let cache = NearbyCacheStore(defaults: defaults)
        cache.save(saved)
        let find = FindBoardStore(provider: provider, favourites: [], search: nil, deadlines: ImmediateDeadlines(), now: { Date() })
        let s = NearMeStore(provider: provider, find: find, cache: cache, timing: NearMeStoreTests.timing, deadlines: NearMeStoreTests.deadlines(), now: { Date(timeIntervalSince1970: 1_791_000_000) })
        s.updateLocation(.fix(NearMeStoreTests.here))
        let home = NearMeStoreTests.st("490H", "Charlton House", d: 0, kind: "bus-stop", lat: 51.4905, lon: 0.0316, modes: ["bus"])
        #expect(build(s, saved: [home]).sections.first?.rows.first?.walk == nil)
    }

    @Test func aSavedRowAlsoInThisLookupUsesTheLookupsNumberNotItsOldOne() async {
        let s = await loaded([NearMeStoreTests.st("CTN", "Charlton", d: 478)])
        // Saved with a stale 5000 m and a coordinate at the fix: the lookup's 478 m (6 min) is the number, not the fix's 1 min.
        let saved = NearMeStoreTests.st("CTN", "Charlton", d: 5000)
        #expect(build(s, saved: [saved]).sections.first?.rows.first?.walk?.text() == "6 min")
    }

    @Test func aSavedRowClaimsNoWalkRoundADroppedPin() async {
        let s = await loaded([NearMeStoreTests.st("CTN", "Charlton", d: 300)])
        s.dropPin(lat: 51.4905, lon: 0.0316)
        await boundedWait { s.nearby.isEmpty }
        let home = NearMeStoreTests.st("490H", "Charlton House", d: 0, kind: "bus-stop", lat: 51.4905, lon: 0.0316, modes: ["bus"])
        let m = build(s, saved: [home])
        #expect(m.pinBanner)
        #expect(m.sections.first { $0.kind == .saved }?.rows.first?.walk == nil)
    }

    @Test func aSavedStationAcrossLondonClaimsNoWalk() async {
        let s = await loaded([NearMeStoreTests.st("CTN", "Charlton", d: 0)])
        // About 11 km north: not a walk, whatever the straight line says.
        let work = NearMeStoreTests.st("W", "Work", d: 0, kind: "station", lat: 51.5865, lon: 0.0316, modes: ["tube"])
        #expect(build(s, saved: [work]).sections.first?.rows.first?.walk == nil)
    }

    @Test func aSavedRowUsesNoFixOlderThanTheRidersDotDoes() async {
        let old = NearMeStore.Fix(lat: 51.4865, lon: 0.0316, accuracy: 10, at: now.addingTimeInterval(-600))
        let s = await loaded([NearMeStoreTests.st("CTN", "Charlton", d: 0)], fix: old)
        let home = NearMeStoreTests.st("490H", "Charlton House", d: 0, kind: "bus-stop", lat: 51.4905, lon: 0.0316, modes: ["bus"])
        #expect(build(s, saved: [home]).sections.first?.rows.first?.walk == nil)
    }

    @Test func aHeadingOnlyRowSaysItIsWorkedOutAndASignedOneSaysAsSigned() async {
        let worked = stop("490A", "Nadine Street", d: 100, letter: "M", towards: nil, heading: "NE")
        let signed = stop("490B", "Nadine Street", d: 110, letter: "K", towards: "Woolwich", heading: "S")
        let s = await loaded([], buses: [worked, signed])
        let rows = build(s).sections.last?.rows ?? []
        #expect(rows.first { $0.id == "490A" }?.accessibilityLabel.contains("worked out") == true)
        #expect(rows.first { $0.id == "490B" }?.accessibilityLabel.contains("worked out") == false)
    }

    // MARK: (d) bottom clearance

    @Test func theListEndsClearOfTheFloatingTabBarAtEveryTextSize() {
        for size in [DynamicTypeSizeProbe.large, .xxxLarge, .accessibility3, .accessibility5] {
            #expect(NearMeLayout.listBottomClearance(size.value) >= 96, "the last row must clear the tab bar at \(size)")
        }
    }

    /// The number only counts if the scrolling list applies it (and it is the real List, not the static stack, that has a tab bar under it).
    @Test func theScrollingListAppliesTheClearanceAsABottomContentMargin() throws {
        let source = try SourceTree.read("NearMeCardView.swift")
        #expect(source.contains(".contentMargins(.bottom, NearMeLayout.listBottomClearance(typeSize), for: .scrollContent)"))
    }
}

import SwiftUI

/// A DynamicTypeSize that prints (Testing shows it in the failure).
private struct DynamicTypeSizeProbe: CustomStringConvertible {
    let value: DynamicTypeSize
    let description: String
    static let large = DynamicTypeSizeProbe(value: .large, description: "large")
    static let xxxLarge = DynamicTypeSizeProbe(value: .xxxLarge, description: "xxxLarge")
    static let accessibility3 = DynamicTypeSizeProbe(value: .accessibility3, description: "accessibility3")
    static let accessibility5 = DynamicTypeSizeProbe(value: .accessibility5, description: "accessibility5")
}
