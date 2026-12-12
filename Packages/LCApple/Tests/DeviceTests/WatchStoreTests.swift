@testable import Application
@testable import Domain
@testable import WatchDevice
import Foundation
import TestSupport
import Testing

// Review m7: what the Watch stores, under which keys, and that LC Next reads what v4's own code wrote.
// The fixtures are docs/qa/v4-watch-cache/*.json, written by make.sh there with v4's sources.

@Suite("Watch store: keys, App Group, and v4's bytes")
struct WatchStoreTests {
    private let t0 = Date(timeIntervalSince1970: 1_791_788_400)  // 2026-10-12T07:00:00Z

    /// A store of this test's own, never the app's.
    private func withStore(_ body: (UserDefaults) throws -> Void) throws {
        let name = "lcnext.test.watch.\(UUID().uuidString)"
        let store = try #require(UserDefaults(suiteName: name))
        defer { store.removePersistentDomain(forName: name) }
        try body(store)
    }

    private func v4(_ name: String) throws -> Data { try Data(contentsOf: TestFixtures.qa("v4-watch-cache/\(name).json")) }

    @Test func bothRecordsAreWrittenUnderV4sKeysAndReadBack() throws {
        try withStore { store in
            #expect(AppGroupStore.loadCache(from: store) == nil && AppGroupStore.loadComplication(from: store) == nil)
            let item = ComplicationSnapshot.Item(line: "L", destination: "D", platform: "1", expectedAt: "2026-10-12T07:06:00Z")
            let face = ComplicationSnapshot(stationName: "Charlton", upcoming: [item], dataAsOf: t0, savedAt: t0)
            AppGroupStore.store(face, in: store)
            AppGroupStore.saveCache(WatchSnapshot(stationName: "Charlton", tripLabel: "HOME", sentAt: t0), to: store)
            #expect(store.data(forKey: "widget.nextDeparture") != nil && store.data(forKey: "watch.snapshot.v1") != nil)
            #expect(AppGroupStore.loadComplication(from: store) == face)
            let cache = try #require(AppGroupStore.loadCache(from: store))
            #expect(cache.stationName == "Charlton" && cache.tripLabel == "HOME" && cache.sentAt == t0)
        }
    }

    /// The Watch app writes and the extension reads: both must be signed for the group the code names.
    @Test func theGroupIsTheOneInBothEntitlements() throws {
        let root = TestFixtures.qaRoot.deletingLastPathComponent().deletingLastPathComponent()
        for file in ["WatchResources/LondonCommuterWatch.entitlements", "Complications/LondonCommuterComplications.entitlements"] {
            let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: root.appendingPathComponent(file)), format: nil)
            let groups = (plist as? [String: Any])?["com.apple.security.application-groups"] as? [String]
            #expect(groups == [AppGroupStore.appGroupID], "\(file)")
        }
    }

    @Test func v4sWatchCacheReadsToTheSameValues() throws {
        try withStore { store in
            store.set(try v4("watch.snapshot.v1"), forKey: "watch.snapshot.v1")
            let cache = try #require(AppGroupStore.loadCache(from: store))
            #expect([cache.stationName, cache.tripLabel, cache.tripFrom, cache.tripTo] == ["Charlton", "TO WORK", "Charlton", "Euston"])
            #expect(cache.sentAt == t0)
            #expect(cache.journeys == [WatchJourneyPayload(departureTime: "2026-10-12T08:06:00+01:00", arrivalTime: "2026-10-12T08:49:00+01:00",
                                                           durationMinutes: 43, summary: "Southeastern › Northern",
                                                           changes: "1 change · at London Bridge")])
            try #require(cache.departures.count == 2)
            let late = cache.departures[0], bare = cache.departures[1]
            #expect([late.line, late.mode, late.platform, late.direction, late.destination]
                == ["Southeastern", "national-rail", "1", "outbound", "London Cannon Street"])
            #expect([late.expectedAt, late.scheduledAt] == ["2026-10-12T08:06:00+01:00", "2026-10-12T08:04:00+01:00"])
            #expect(late.secondsToArrive == 360)
            #expect([late.operatorName, late.status, late.currentLocation, late.vehicleId, late.serviceId, late.via]
                == ["Southeastern", "Delayed", "At Westcombe Park", "V1", "S1", "via Greenwich"])
            #expect(bare.destination == "Stanmore" && bare.expectedAt.isEmpty && bare.secondsToArrive == 60)
            #expect([bare.operatorName, bare.status, bare.currentLocation, bare.vehicleId, bare.serviceId, bare.via].allSatisfy { $0 == nil })
            store.set(try v4("watch.snapshot.v1-empty"), forKey: "watch.snapshot.v1")
            #expect(AppGroupStore.loadCache(from: store)?.hasNothing == true)
        }
    }

    @Test func v4sComplicationRecordReadsToTheSameValues() throws {
        try withStore { store in
            let first = ComplicationSnapshot.Item(line: "Southeastern", destination: "London Cannon Street", platform: "1", expectedAt: "2026-10-12T07:06:00Z")
            let second = ComplicationSnapshot.Item(line: "Thameslink", destination: "Luton", platform: "1", expectedAt: "2026-10-12T07:15:00Z")
            let saved = t0.addingTimeInterval(5)
            store.set(try v4("widget.nextDeparture"), forKey: "widget.nextDeparture")
            #expect(AppGroupStore.loadComplication(from: store)
                == ComplicationSnapshot(stationName: "Charlton", upcoming: [first, second], dataAsOf: t0, savedAt: saved))
            store.set(try v4("widget.nextDeparture-before-change-200"), forKey: "widget.nextDeparture")
            let old = try #require(AppGroupStore.loadComplication(from: store))
            #expect(old.upcoming == nil && old.dataAsOf == nil && old.items == [first] && old.savedAt == saved)
        }
    }
}
