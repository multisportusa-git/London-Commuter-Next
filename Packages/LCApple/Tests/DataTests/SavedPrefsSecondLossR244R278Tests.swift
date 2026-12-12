@testable import Domain
@testable import Application
@testable import Device
import Foundation
import Testing

// R244, R278 (L0 phase 3, lane D). `.unreadable` and `.backup` were written once and never again: a second loss (a second
// unreadable value, a list that lost entries again) was not kept, and nothing read a backup back. The first copy stays
// (the original loss); the newest distinct one is kept beside it; a list can be restored from them.

@Suite("A second loss of saved places is kept too (R244, R278)")
struct SavedPrefsSecondLossR244R278Tests {
    private func fresh() -> UserDefaults {
        let name = "SavedPrefsSecondLoss.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    /// F1: a later unreadable value is kept beside the first, which is never replaced.
    @Test func aSecondUnreadableValueIsAlsoKept() {
        let d = fresh()
        SavedPrefs.keepUnreadable("{bad", key: "commute.home", in: d)
        SavedPrefs.keepUnreadable("{worse", key: "commute.home", in: d)
        #expect(d.string(forKey: "commute.home.unreadable") == "{bad", "the first copy is never overwritten")
        #expect(d.string(forKey: "commute.home.unreadable.latest") == "{worse", "the newest is kept too")
        SavedPrefs.keepUnreadable("{worst", key: "commute.home", in: d)
        #expect(d.string(forKey: "commute.home.unreadable.latest") == "{worst", "the newest replaces the previous newest")
        #expect(d.string(forKey: "commute.home.unreadable") == "{bad")
    }

    @Test func theSameValueTwiceWritesNothingNew() {
        let d = fresh()
        SavedPrefs.keepUnreadable("{bad", key: "commute.home", in: d)
        SavedPrefs.keepUnreadable("{bad", key: "commute.home", in: d)
        #expect(d.object(forKey: "commute.home.unreadable.latest") == nil)
    }

    private func list(_ stations: [String], plusBad: Int = 0) -> Data {
        let good = stations.map { #"{"id":"\#($0)","name":"\#($0)"}"# }
        let bad = Array(repeating: #"{"id":5}"#, count: plusBad)
        return Data("[\((good + bad).joined(separator: ","))]".utf8)
    }

    /// F2: a list that loses entries a second time (different data) keeps that data as the newest backup.
    @Test func aListThatLosesEntriesAgainKeepsTheNewestBackup() {
        let d = fresh()
        d.set(list(["A", "B"], plusBad: 1), forKey: "savedStations")
        _ = SavedPrefs.readList(Station.self, key: "savedStations", in: d)
        let first = d.data(forKey: "savedStations.backup")
        #expect(first != nil)
        d.set(list(["A", "B", "C"], plusBad: 1), forKey: "savedStations")
        _ = SavedPrefs.readList(Station.self, key: "savedStations", in: d)
        #expect(d.data(forKey: "savedStations.backup") == first, "the first backup is never replaced")
        #expect(d.data(forKey: "savedStations.backup.latest") == list(["A", "B", "C"], plusBad: 1))
    }

    @Test func readingTheSameLossAgainWritesNothingNew() {
        let d = fresh()
        d.set(list(["A"], plusBad: 1), forKey: "savedStations")
        _ = SavedPrefs.readList(Station.self, key: "savedStations", in: d)
        _ = SavedPrefs.readList(Station.self, key: "savedStations", in: d)
        #expect(d.object(forKey: "savedStations.backup.latest") == nil)
    }

    /// F3: the restore path: the newest backup's readable entries, nil when there is no backup or nothing readable in it.
    @Test func aBackupCanBeRestored() {
        let d = fresh()
        #expect(SavedPrefs.restoreList(Station.self, key: "savedStations", in: d) == nil)
        d.set(list(["A", "B"], plusBad: 1), forKey: "savedStations")
        _ = SavedPrefs.readList(Station.self, key: "savedStations", in: d)
        d.set(list(["A", "B", "C"], plusBad: 1), forKey: "savedStations")
        _ = SavedPrefs.readList(Station.self, key: "savedStations", in: d)
        let restored = SavedPrefs.restoreList(Station.self, key: "savedStations", in: d)
        #expect(restored?.map(\.id) == ["A", "B", "C"], "the newest backup")
        d.set(Data("garbage".utf8), forKey: "savedStations.backup.latest")
        #expect(SavedPrefs.restoreList(Station.self, key: "savedStations", in: d)?.map(\.id) == ["A", "B"], "the first when the newest is unreadable")
    }

    @Test func restoringNeverTouchesTheStoredList() {
        let d = fresh()
        d.set(list(["A"], plusBad: 1), forKey: "savedStations")
        _ = SavedPrefs.readList(Station.self, key: "savedStations", in: d)
        let before = d.data(forKey: "savedStations")
        _ = SavedPrefs.restoreList(Station.self, key: "savedStations", in: d)
        #expect(d.data(forKey: "savedStations") == before, "the caller decides what to write")
    }
}
