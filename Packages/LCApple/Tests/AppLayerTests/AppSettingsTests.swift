@testable import Application
@testable import Domain
@testable import TestSupport
import Foundation
import Testing

// The rider's settings, moved from the views' target (11 Dec 2026): every key, its default and its stored shape are v4's
// and may never change (tree CLAUDE.md). A value is written as it changes and read back by the next launch.

@MainActor
struct AppSettingsTests {
    static let home = Station(id: "CTN", name: "Charlton", lat: 51.4866, lon: 0.0314)

    /// One setting: its key, a change, and what the store then holds.
    struct Setting: Sendable {
        let key: String
        let change: @MainActor @Sendable (AppSettings) -> Void
        let stored: String
        let read: @MainActor @Sendable (AppSettings) -> String
        init<V>(_ key: String, _ path: ReferenceWritableKeyPath<AppSettings, V> & Sendable, _ value: V, _ stored: String) where V: Sendable {
            self.key = key; self.stored = stored
            change = { $0[keyPath: path] = value }
            read = { "\($0[keyPath: path])" }
        }
    }

    nonisolated static let settings: [Setting] = [
        .init("appearance.theme", \.theme, .highContrast, "highContrast"),
        .init("appearance.font", \.font, .atkinson, "atkinson"),
        .init("appearance.textScale", \.textScale, 115, "115.0"),
        .init("lastStation.id", \.lastStationId, "CTN", "CTN"),
        .init("lastStation.name", \.lastStationName, "Charlton", "Charlton"),
        .init("lastStation.lat", \.lastStationLat, 51.5, "51.5"),
        .init("lastStation.lon", \.lastStationLon, 0.5, "0.5"),
        .init("route.destination.id", \.destinationStationId, "LBG", "LBG"),
        .init("route.destination.name", \.destinationStationName, "London Bridge", "London Bridge"),
        .init("route.destination.lat", \.destinationStationLat, 51.25, "51.25"),
        .init("route.destination.lon", \.destinationStationLon, -0.25, "-0.25"),
        .init("route.commutePeriod", \.commutePeriod, .evening, "evening"),
        .init("board.contentMode", \.boardContentMode, .routeOnly, "routeOnly"),
        .init("board.highlightRouteBold", \.highlightRouteBold, false, "false"),
        .init("board.dimNonRouteGray", \.dimNonRouteGray, false, "false"),
        .init("display.boardStyle.v1", \.boardStyle, .splitFlap, "splitFlap"),
        .init("route.selectedLine", \.selectedLineName, "Jubilee", "Jubilee"),
        .init("transit.enabledModes", \.enabledModes, [.rail], "rail"),
        .init("journey.priority", \.journeyPriority, .leastTransfers, "leastTransfers"),
        .init("nearby.radiusM", \.nearbyRadiusM, 800, "800"),
        .init("nearby.includeRail", \.nearbyIncludeRail, false, "false"),
        .init("nearby.includeUnderground", \.nearbyIncludeUnderground, false, "false"),
        .init("nearby.includeBus", \.nearbyIncludeBus, false, "false"),
        .init("nearby.includeNationalRail", \.nearbyIncludeNationalRail, false, "false"),
        .init("nearby.includeRiver", \.nearbyIncludeRiver, false, "false"),
        .init("route.labelsAllStops", \.routeLabelsAllStops, false, "false"),
        .init("map.stationMarkers", \.mapMarkerStyle, .walkPills, "walkPills"),
        .init("map.appleTransit", \.mapAppleTransit, false, "false"),
        .init("display.showFares.v1", \.showFares, true, "true"),
    ]

    @Test(arguments: settings.indices) func eachSettingIsKeptUnderItsKeyAndReadBack(_ i: Int) throws {
        let one = Self.settings[i]
        let defaults = RecordingKeyValueStore(["nearby.busDefaultOn.v1": true])
        let s = AppSettings(defaults: defaults)
        let before = one.read(s)
        one.change(s)
        #expect(defaults.writes == [one.key])
        #expect("\(try #require(defaults.object(forKey: one.key)))" == one.stored)
        let next = AppSettings(defaults: defaults)
        #expect(one.read(next) == one.read(s) && one.read(next) != before, "\(one.key)")
        #expect(defaults.writes == [one.key], "reading writes nothing")
    }

    @Test func aFreshPhoneHasV4sDefaults() {
        let defaults = RecordingKeyValueStore()
        let s = AppSettings(defaults: defaults)
        #expect(defaults.writes == ["nearby.includeBus", "nearby.busDefaultOn.v1"], "the one-time switch-on of bus stops (Change 17), nothing else")
        #expect(s.theme == .auto && s.font == .system && s.textScale == 100)
        #expect(s.lastStationId == "940GZZLUEUS" && s.lastStationName == "Euston" && s.lastStationLat == nil && s.route.destination == nil)
        #expect(s.commutePeriod == .morning && s.boardContentMode == .all && s.highlightRouteBold && s.dimNonRouteGray && s.boardStyle == .theme)
        #expect(s.enabledModes == Set(TransitMode.allCases) && s.enabledModesQueryParam == nil && s.journeyPriority == .fastest)
        #expect(s.nearbyRadiusM == 1500 && s.nearbyTypesQueryParam == "rail,underground,bus,national-rail,interchange,bus-station,river")
        #expect(s.nearbyStationTypesQueryParam == "rail,underground,national-rail,interchange,bus-station,river")
        #expect(s.routeLabelsAllStops && s.mapMarkerStyle == .glyphs && s.mapAppleTransit && !s.showFares && !s.isLocked)
        #expect(s.savedStations.isEmpty && s.savedRoutes.isEmpty && !s.hasSavedRoute)
    }

    @Test func anUnknownValueReadsAsTheDefaultAndIsLeftAsItIs() {
        let defaults = RecordingKeyValueStore(["nearby.busDefaultOn.v1": true, "appearance.theme": "sepia", "journey.priority": 3, "appearance.font": ""])
        let s = AppSettings(defaults: defaults)
        #expect(s.theme == .auto && s.journeyPriority == .fastest && s.font == .system && defaults.writes.isEmpty)
    }

    @Test func eustonsOldWrongNameIsCorrectedOnce() {
        let defaults = RecordingKeyValueStore(["nearby.busDefaultOn.v1": true, "lastStation.id": "940GZZLUEUS", "lastStation.name": "Ealing Broadway"])
        #expect(AppSettings(defaults: defaults).lastStationName == "Euston")
        #expect(defaults.writes == ["lastStation.name"] && defaults.string(forKey: "lastStation.name") == "Euston")
    }

    @Test func savedStationsAndRoutesAreJSONDataAndAnUnreadableEntryLosesOnlyItself() throws {
        let defaults = RecordingKeyValueStore(["nearby.busDefaultOn.v1": true])
        let s = AppSettings(defaults: defaults)
        s.savedStations = [Self.home, Station(id: "LBG", name: "London Bridge"), Station(id: "EUS", name: "Euston")]
        s.removeSavedStations(at: IndexSet([0, 2]))
        #expect(s.savedStations.map(\.id) == ["LBG"])
        #expect(String(decoding: try #require(defaults.data(forKey: "savedStations")), as: UTF8.self) .contains(#""id":"LBG""#))
        let id = try #require(UUID(uuidString: "3F2504E0-4F89-41D3-9A0C-0305E82C3301"))
        s.addSavedRoute(SavedRoute(id: id, name: "Mum", route: CommuteRoute(legs: []), createdAt: Date(timeIntervalSinceReferenceDate: 5)))
        s.renameSavedRoute(id, to: "Mum's")
        #expect(sortedJSON(String(decoding: try #require(defaults.data(forKey: "savedRoutes")), as: UTF8.self))
                == #"[{"createdAt":5,"id":"3F2504E0-4F89-41D3-9A0C-0305E82C3301","name":"Mum's","route":{"legs":[]}}]"#)
        #expect(AppSettings(defaults: defaults).savedRoutes.first?.name == "Mum's")
        s.removeSavedRoutes(at: IndexSet(integer: 0))
        #expect(s.savedRoutes.isEmpty)
        let broken = Data(#"[{"id":"LBG","name":"London Bridge"},{"nonsense":1}]"#.utf8)
        defaults.set(broken, forKey: "savedStations")
        #expect(AppSettings(defaults: defaults).savedStations.map(\.id) == ["LBG"])
        #expect(defaults.data(forKey: "savedStations.backup") == broken)
    }

    @Test func theModesParamSaysNoneWhenEveryModeIsOffAndNeverEmptiesABoardOpenedOnPurpose() {
        let defaults = MemoryKeyValueStore(["transit.enabledModes": ""])
        let s = AppSettings(defaults: defaults)
        #expect(s.enabledModes.isEmpty && s.enabledModesQueryParam == "none" && s.nearMeModesQueryParam == "none")
        s.enabledModes = [.underground]
        #expect(s.boardModesQueryParam(for: Station(id: "940GZZLUEUS", name: "Euston", modes: ["tube", "overground"])) == "tube")
        #expect(s.boardModesQueryParam(for: Station(id: "490000001A", name: "Stop", modes: ["bus"])) == nil)
        #expect(s.boardModesQueryParam(for: Station(id: "X", name: "X", modes: ["dlr"])) == nil)
        s.nearbyIncludeUnderground = false
        #expect(s.nearMeModesQueryParam == "none" && s.enabledModesQueryParam == "tube")
        #expect(s.plannerPreference == PlannerPreference(enabledModes: "tube", priority: "fastest", byPreferredMode: false))
    }

    @Test func aDepartureIsOnTheRouteByItsDestinationItsLineOrBoth() {
        let s = AppSettings(defaults: MemoryKeyValueStore())
        let row = C237.departure("Jubilee", to: "Stanmore via London Bridge", at: C237.london("08:00"), mode: "tube")
        #expect(s.isOnRoute(row), "no route, nothing to judge by")
        s.route = Route(origin: Self.home, destination: Station(id: "LBG", name: "London bridge", lat: 1, lon: 2))
        #expect(s.isOnRoute(row) && s.hasSavedRoute && !s.hasSavedLine && s.route.destination?.lat == 1)
        s.selectedLineName = "jubilee"
        #expect(s.isOnRoute(row) && s.isOnSavedLine(row))
        s.selectedLineName = "DLR"
        #expect(!s.isOnRoute(row) && !s.isOnSavedLine(row))
    }
}
