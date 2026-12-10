import Foundation
import Testing
@testable import Domain

// Change 252a (lane N): the new Near me tab reaches as far as the legacy Stations screen did. These are the rules
// NearbyView.swift kept inline (what is a bus stop, how far each search reaches, how the two searches merge, which
// stations are pinned on the map, which pairs are one place, the walk minutes), as plain functions with failing-first
// tests. Legacy: NearbyView.swift lines 179-238, 737-826.

@Suite("Change 252a: Near me reach")
struct NearMeReachTests {
    static func station(_ id: String, _ name: String, kind: String? = "station", modes: [String]? = nil,
                        d: Int? = nil, lat: Double? = 51.5, lon: Double? = 0.0) -> Station {
        var s = Station(id: id, name: name, modes: modes, lat: lat, lon: lon, distanceM: d, kind: kind)
        s.distanceM = d
        return s
    }

    // MARK: what is a bus stop

    @Test func busStopByKindModesAndId() {
        #expect(NearMeReach.isBusStop(Self.station("490A", "Stop", kind: "bus-stop")))
        #expect(!NearMeReach.isBusStop(Self.station("940GZZLUBNK", "Bank", kind: "station", modes: ["bus"])))
        #expect(NearMeReach.isBusStop(Self.station("X", "Stop", kind: nil, modes: ["bus"])))
        #expect(NearMeReach.isBusStop(Self.station("490000159B", "Stop", kind: nil, modes: nil)))
        #expect(!NearMeReach.isBusStop(Self.station("CTN", "Charlton", kind: nil, modes: ["national-rail"])))
        // A bus station is a place, not a bus stop.
        #expect(!NearMeReach.isBusStop(Self.station("490G", "Bus station", kind: "bus-station")))
    }

    // MARK: how far each search reaches

    @Test func radii() {
        // Stations are sparse: at least 3 km around you (so Woolwich shows from Charlton), 1.5 km around a pin.
        #expect(NearMeReach.wideRadius(setting: 1500, aroundYou: true) == 3000)
        #expect(NearMeReach.wideRadius(setting: 4000, aroundYou: true) == 4000)
        #expect(NearMeReach.wideRadius(setting: 800, aroundYou: false) == 1500)
        #expect(NearMeReach.wideRadius(setting: 2500, aroundYou: false) == 2500)
        // Bus stops are dense: your radius, never past 600 m.
        #expect(NearMeReach.busRadius(setting: 1500) == 600)
        #expect(NearMeReach.busRadius(setting: 300) == 300)
        #expect(NearMeReach.maxStations == 40 && NearMeReach.maxBusStops == 20)
    }

    // MARK: merge

    @Test func mergeKeepsStationsFromTheWideSearchAndBusesFromTheBusSearchSortedByDistance() {
        let wide = [Self.station("A", "A", d: 900), Self.station("490W", "wide bus", kind: "bus-stop", d: 100),
                    Self.station("B", "B", d: 300)]
        let buses = [Self.station("490X", "bus x", kind: "bus-stop", d: 200), Self.station("490W", "wide bus", kind: "bus-stop", d: 100)]
        let merged = NearMeReach.merge(wide: wide, buses: buses)
        // The wide search's own bus stops are dropped (it is not the dense bus search); a bus is listed once.
        #expect(merged.map(\.id) == ["490W", "490X", "B", "A"])
    }

    @Test func mergeWithNoBusSearchResultKeepsNothingExtra() {
        let wide = [Self.station("A", "A", d: 10)]
        #expect(NearMeReach.merge(wide: wide, buses: []).map(\.id) == ["A"])
    }

    @Test func rowsWithNoDistanceSortLast() {
        let merged = NearMeReach.merge(wide: [Self.station("N", "none", d: nil), Self.station("A", "A", d: 5)], buses: [])
        #expect(merged.map(\.id) == ["A", "N"])
    }

    // MARK: pinned on the map

    @Test func pinnedCapsStationsAtFortyAndBusStopsAtTwentyAndDrawsBusesFirst() {
        var all: [Station] = []
        for i in 0..<45 { all.append(Self.station("S\(i)", "S\(i)", d: i)) }
        for i in 0..<30 { all.append(Self.station("490\(i)", "B\(i)", kind: "bus-stop", d: 50 + i)) }
        let pinned = NearMeReach.pinned(nearby: all, links: [:], selected: nil)
        #expect(pinned.filter { !NearMeReach.isBusStop($0) }.count == 40)
        #expect(pinned.filter(NearMeReach.isBusStop).count == 20)
        // Buses first, so stations draw on top of them.
        let firstStation = pinned.firstIndex { !NearMeReach.isBusStop($0) } ?? 0
        #expect(pinned[..<firstStation].allSatisfy(NearMeReach.isBusStop))
        #expect(pinned[firstStation...].allSatisfy { !NearMeReach.isBusStop($0) })
        // The nearest are the ones kept.
        #expect(pinned.contains { $0.id == "S39" } && !pinned.contains { $0.id == "S40" })
    }

    @Test func pinnedAddsTheSelectedStationEvenBeyondTheCaps() {
        var all: [Station] = []
        for i in 0..<45 { all.append(Self.station("S\(i)", "S\(i)", d: i)) }
        let far = all[44]
        let pinned = NearMeReach.pinned(nearby: all, links: [:], selected: far)
        #expect(pinned.contains { $0.id == far.id })
        #expect(pinned.filter { $0.id == far.id }.count == 1)
    }

    @Test func pinnedSkipsPlacesWithNoCoordinateAndHidesLinkedRail() {
        let tfl = Self.station("940GZZDLWWA", "Woolwich Arsenal", d: 100)
        let rail = Self.station("WWA", "Woolwich Arsenal", modes: ["national-rail"], d: 120)
        let noPlace = Self.station("NP", "No place", d: 5, lat: nil, lon: nil)
        let pinned = NearMeReach.pinned(nearby: [noPlace, tfl, rail], links: [tfl.id: rail], selected: nil)
        #expect(pinned.map(\.id) == [tfl.id])
    }

    // MARK: linked rail

    @Test func aNationalRailEntryOnTheSameSpotAsATflStationOfTheSameNameIsOnePlace() {
        let tfl = Self.station("940GZZDLWWA", "Woolwich Arsenal", lat: 51.4888, lon: 0.0692)
        let near = Self.station("WWA", "Woolwich Arsenal", modes: ["national-rail"], lat: 51.4905, lon: 0.0690)
        let links = NearMeReach.linkedRail(in: [tfl, near])
        #expect(links[tfl.id]?.id == "WWA")
    }

    @Test func linkedRailNeedsTheSameNameAndUnder400Metres() {
        let tfl = Self.station("940GZZDLWWA", "Woolwich Arsenal", lat: 51.4888, lon: 0.0692)
        let farAway = Self.station("WWA", "Woolwich Arsenal", modes: ["national-rail"], lat: 51.5200, lon: 0.0692) // ~3.5 km
        let otherName = Self.station("PLU", "Plumstead", modes: ["national-rail"], lat: 51.4890, lon: 0.0692)
        #expect(NearMeReach.linkedRail(in: [tfl, farAway, otherName]).isEmpty)
    }

    @Test func aBusStopOrAStationWithoutACoordinateIsNeverLinked() {
        let bus = Self.station("490W", "Woolwich Arsenal", kind: "bus-stop")
        let rail = Self.station("WWA", "Woolwich Arsenal", modes: ["national-rail"])
        let blind = Self.station("940GZZDLWWA", "Woolwich Arsenal", lat: nil, lon: nil)
        #expect(NearMeReach.linkedRail(in: [bus, rail]).isEmpty)
        #expect(NearMeReach.linkedRail(in: [blind, rail]).isEmpty)
    }

    // MARK: first station shown

    @Test func theFirstThingShownIsARailOrTubeStationBeatingTheBusStopOutsideTheDoor() {
        let bus = Self.station("490A", "Bus", kind: "bus-stop", d: 20)
        let st = Self.station("CTN", "Charlton", d: 500)
        let noPlace = Self.station("NP", "No place", d: 1, lat: nil, lon: nil)
        #expect(NearMeReach.defaultSelection([noPlace, bus, st])?.id == "CTN")
        #expect(NearMeReach.defaultSelection([noPlace, bus])?.id == "490A")
        #expect(NearMeReach.defaultSelection([noPlace]) == nil)
        #expect(NearMeReach.defaultSelection([]) == nil)
    }
}

@Suite("Change 252a: Near me walk minutes")
struct NearMeWalkTests {
    static let fix = (lat: 51.4900, lon: 0.0300)

    @Test func theBrokersDistanceIsEightyMetresAMinuteRoundedUpAndNeverUnderOne() {
        #expect(NearMeWalk.minutes(for: NearMeReachTests.station("A", "A", d: 400), from: Self.fix, standing: .nearYou) == 5)
        #expect(NearMeWalk.minutes(for: NearMeReachTests.station("A", "A", d: 401), from: Self.fix, standing: .nearYou) == 6)
        #expect(NearMeWalk.minutes(for: NearMeReachTests.station("A", "A", d: 0), from: Self.fix, standing: .nearYou) == 1)
    }

    @Test func withNoDistanceItIsWorkedOutFromTheFixAtOnePointThreeTimesTheStraightLine() throws {
        // ~1,113 m due north: 1.3 x = 1,447 m = 18.09 -> 19 minutes.
        let s = NearMeReachTests.station("A", "A", d: nil, lat: 51.5000, lon: 0.0300)
        let minutes = try #require(NearMeWalk.minutes(for: s, from: Self.fix, standing: .nearYou))
        #expect((18...19).contains(minutes))
        #expect(NearMeWalk.minutes(for: NearMeReachTests.station("A", "A", d: nil, lat: Self.fix.lat, lon: Self.fix.lon), from: Self.fix, standing: .nearYou) == 1)
    }

    @Test func noFixAndNoDistanceIsNoMinutes() {
        #expect(NearMeWalk.minutes(for: NearMeReachTests.station("A", "A", d: nil), from: nil, standing: .nearYou) == nil)
        #expect(NearMeWalk.minutes(for: NearMeReachTests.station("A", "A", d: nil, lat: nil, lon: nil), from: Self.fix, standing: .nearYou) == nil)
    }

    // R284: a list that is only where stations were last found carries no walk minutes, from any source.
    @Test func lastFoundCarriesNoWalkMinutes() {
        let s = NearMeReachTests.station("A", "A", d: 400)
        #expect(NearMeWalk.minutes(for: s, from: Self.fix, standing: .lastFound) == nil)
    }
}
