import Foundation
import Testing
import TestSupport
@testable import Domain
@testable import Application
@testable import Device

/// The rider's saved places (Home, Work, saved stations and routes) survive
/// anything the app does on its own: an unreadable value, a failed write,
/// a one-time migration, a coordinate lookup (robustness ledger R18, R19).
@Suite("Saved places are never lost (R18, R19)")
struct SavedPrefsTests {
    private func fresh() -> UserDefaults {
        let name = "SavedPrefsTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private let home = Station(id: "490010146N", name: "Nadine Street", lat: 51.4881, lon: 0.0399)

    @Test func anUnreadableHomeIsKeptNotReplaced() {
        let d = fresh()
        d.set("{bad", forKey: "commute.home")
        guard case .unreadable(let raw) = SavedPrefs.read(Station.self, key: "commute.home", in: d) else {
            Issue.record("an unreadable value must not read as absent"); return
        }
        SavedPrefs.keepUnreadable(raw, key: "commute.home", in: d)
        #expect(d.string(forKey: "commute.home") == "{bad", "the stored value is left alone")
        #expect(d.string(forKey: "commute.home.unreadable") == "{bad", "and a copy is kept")
        SavedPrefs.keepUnreadable("{worse", key: "commute.home", in: d)
        #expect(d.string(forKey: "commute.home.unreadable") == "{bad", "the first copy is never overwritten")
    }

    @Test func theBuild10MigrationNeverRunsOverAnUnreadableHomeOrWork() {
        let d = fresh()
        d.set("{bad", forKey: "commute.home")
        d.set("{bad", forKey: "commute.work")
        d.set("490X", forKey: "lastStation.id")
        #expect(!SavedPrefs.shouldRunBuild10Migration(in: d))
    }

    @Test func theBuild10MigrationRunsOnceOnlyWhenNothingWasEverSaved() {
        let d = fresh()
        #expect(SavedPrefs.shouldRunBuild10Migration(in: d))
        #expect(!SavedPrefs.shouldRunBuild10Migration(in: d), "once: clearing Home later must not bring it back")
        let saved = fresh()
        saved.set("{\"id\":\"1\",\"name\":\"A\"}", forKey: "commute.work")
        #expect(!SavedPrefs.shouldRunBuild10Migration(in: saved))
    }

    @Test func clearingRemovesButAFailedWriteKeepsWhatWasSaved() {
        let d = fresh()
        #expect(SavedPrefs.write(home, key: "commute.home", in: d))
        let stored = d.string(forKey: "commute.home")
        #expect(stored != nil)
        #expect(!SavedPrefs.write(Unencodable(), key: "commute.home", in: d))
        #expect(d.string(forKey: "commute.home") == stored, "a value that won't encode never deletes the saved one")
        #expect(SavedPrefs.write(Station?.none, key: "commute.home", in: d))
        #expect(d.object(forKey: "commute.home") == nil, "the rider clearing it does")
    }

    @Test func aQALaunchValueIsNeverWrittenOverTheSavedOne() {
        let d = fresh()
        #expect(SavedPrefs.write(home, key: "commute.home", in: d))
        let stored = d.string(forKey: "commute.home")
        let qa = Station(id: "CTN", name: "Charlton")
        #expect(!SavedPrefs.write(qa, key: "commute.home", in: d, launchOverride: true))
        #expect(!SavedPrefs.write(Station?.none, key: "commute.home", in: d, launchOverride: true))
        #expect(d.string(forKey: "commute.home") == stored, "a -qa.commute.home session never touches JB's real Home")
    }

    @Test func oneBadSavedStationDoesNotWipeTheOthers() throws {
        let d = fresh()
        let good = try JSONEncoder().encode([home, Station(id: "940GZZLUNGW", name: "North Greenwich")])
        var array = try #require(JSONSerialization.jsonObject(with: good) as? [Any])
        array.insert(["id": 7], at: 1)
        let mixed = try JSONSerialization.data(withJSONObject: array)
        d.set(mixed, forKey: "savedStations")
        let list = SavedPrefs.readList(Station.self, key: "savedStations", in: d)
        #expect(list.map(\.id) == ["490010146N", "940GZZLUNGW"])
        #expect(d.data(forKey: "savedStations.backup") == mixed, "the original is kept before any write")
    }

    @Test func aWhollyUnreadableListIsBackedUpBeforeTheNextAdd() {
        let d = fresh()
        let junk = Data("not json".utf8)
        d.set(junk, forKey: "savedStations")
        #expect(SavedPrefs.readList(Station.self, key: "savedStations", in: d).isEmpty)
        #expect(d.data(forKey: "savedStations.backup") == junk)
    }

    @Test func aCleanListMakesNoBackup() throws {
        let d = fresh()
        d.set(try JSONEncoder().encode([home]), forKey: "savedStations")
        #expect(SavedPrefs.readList(Station.self, key: "savedStations", in: d).count == 1)
        #expect(d.object(forKey: "savedStations.backup") == nil)
    }
}

private struct Unencodable: Encodable {
    func encode(to encoder: Encoder) throws {
        throw EncodingError.invalidValue(0, .init(codingPath: [], debugDescription: "test"))
    }
}
