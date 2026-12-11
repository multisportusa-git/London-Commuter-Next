@testable import Application
@testable import Domain
import Foundation
import Testing

// Review m7: the complication's rules (v4 DepartureEntry and DepartureProvider), with no WidgetKit.

@Suite("Complication: which train, when it moves on, and the data's age")
struct WatchComplicationTests {
    private func item(_ destination: String, _ minutes: Double) -> ComplicationSnapshot.Item {
        .init(line: "Line \(destination)", destination: destination, platform: "1", expectedAt: watchISO(minutes))
    }
    private func at(_ minutes: Double) -> Date { watchT0.addingTimeInterval(minutes * 60) }
    private func stored(_ items: [ComplicationSnapshot.Item], asOf: Date? = watchT0) -> ComplicationSnapshot {
        ComplicationSnapshot(stationName: "Charlton", upcoming: items, dataAsOf: asOf, savedAt: watchT0)
    }

    @Test func theFaceShowsTheFirstTrainThatHasNotLeftAndThenNone() {
        let snapshot = stored([item("A", 5), item("B", 12)])
        func shown(_ minutes: Double) -> String? { ComplicationEntry(date: at(minutes), snapshot: snapshot).shown?.destination }
        #expect(shown(0) == "A")
        #expect(shown(6.5) == "A", "90 s of grace, the board's own")
        #expect(shown(6.6) == "B")
        #expect(shown(14) == nil)
        let gone = ComplicationEntry(date: at(14), snapshot: snapshot)
        #expect(gone.timeText == "--:--" && gone.subtitle == "No train listed")
    }

    @Test @MainActor func aCancelledOrUntimedTrainIsNeverNextAndFourAreKept() throws {
        let rig = WatchRig()
        let late = Departure(line: "L", mode: "national-rail", platform: "1", direction: "", destination: "Late", expectedAt: watchISO(2),
                             scheduledAt: watchISO(2), secondsToArrive: 0, operatorName: nil, status: "Delayed")
        let timed: [Departure] = (1...5).map { (n: Int) -> Departure in watchDeparture("T\(n)", inMinutes: Double(n * 5)) }
        let board: [Departure] = [watchDeparture("Cancelled", inMinutes: 1, status: "Cancelled"), late] + timed
        rig.model.applyContext(try WatchPhone().push(board))
        #expect(rig.published.last?.items.map(\.destination) == ["T1", "T2", "T3", "T4"])
        #expect(rig.published.last?.items.first?.expectedAt == watchISO(5))
    }

    @Test func theTimelineChangesWhenATrainLeavesAndWhenTheDataTurnsStale() {
        let snapshot = stored([item("A", 5), item("B", 12)])
        let entries = ComplicationTimeline.entries(snapshot: snapshot, now: at(1))
        let seconds: [Int] = entries.map { Int($0.date.timeIntervalSince(watchT0)) }
        #expect(seconds == [60, 391, 811, 1201], "now, 91 s after each train (5 and 12 min), 20 min 1 s of age")
        #expect(entries.map(\.shown?.destination) == ["A", "B", nil, nil])
        #expect(entries.map(\.isStale) == [false, false, false, true])
        #expect(entries.allSatisfy { $0.snapshot == snapshot })
        #expect(ComplicationTimeline.nextCheck(now: at(1)) == at(16))
        // Already stale, or every train gone: one entry, now.
        #expect(ComplicationTimeline.entries(snapshot: snapshot, now: at(30)).map(\.date) == [at(30)])
        #expect(ComplicationTimeline.entries(snapshot: nil, now: at(1)).map(\.date) == [at(1)], "never opened")
    }

    @Test func staleDataSaysItsAgeAndAnUnknownAgeIsStale() {
        let item = item("Luton", 40)
        #expect(ComplicationEntry(date: at(20), snapshot: stored([item])).subtitle == "Luton")
        let stale = ComplicationEntry(date: at(35), snapshot: stored([item]))
        #expect(stale.isStale && stale.subtitle == "Luton · 35 min old" && stale.timeText == "08:40")
        let unknown = ComplicationEntry(date: at(0), snapshot: stored([item], asOf: nil))
        #expect(unknown.isStale && unknown.subtitle == "Luton · age unknown")
        let never = ComplicationEntry(date: at(0), snapshot: nil)
        #expect(!never.isStale && never.shown == nil && never.timeText == "--:--")
    }

    /// v4 `SharedDepartureStore.save`: the first departure is also written in the fields a build before Change 200 reads.
    @Test func theFirstTrainIsMirroredInTheOldFieldsAndTheyAreReadWithoutUpcoming() {
        let a = item("A", 5)
        let new = stored([a, item("B", 12)])
        #expect([new.line, new.destination, new.platform, new.expectedAt] == [a.line, a.destination, a.platform, a.expectedAt])
        let none = stored([])
        #expect([none.line, none.destination, none.platform, none.expectedAt] == ["", "", "", ""] && none.items.isEmpty)
        let old = ComplicationSnapshot(stationName: "Charlton", line: a.line, destination: a.destination, platform: a.platform,
                                       expectedAt: a.expectedAt, savedAt: watchT0)
        #expect(old.items == [a])
        #expect(ComplicationSnapshot(stationName: "", line: "", destination: "", platform: "", expectedAt: "", savedAt: watchT0).items.isEmpty)
    }

    @Test func theGalleryPlaceholderIsFreshAndShowsATrain() {
        let entry = ComplicationTimeline.placeholder(now: watchT0)
        #expect(entry.timeText == "08:00" && entry.subtitle == "Liverpool Street" && !entry.isStale)
    }
}
