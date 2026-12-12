@testable import Domain
@testable import Application
@testable import Device
import Foundation
import Testing
import TestSupport

// KO / P1-C-9 (J6): a trip started and not ended survived a QA relaunch (`-qaTab board -qaBoardId ...` resumed the trip, not
// the board). A QA run's commute scratch already starts afresh at each launch (R277); its trip file (R282) did not.

@Suite("KO P1-C-9: a QA launch starts its trip afresh")
struct QATripFreshStartKOTests {
    private func store() -> FileTripSnapshotStore {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ko-\(UUID().uuidString)", isDirectory: true)
        let s = FileTripSnapshotStore(url: dir.appendingPathComponent("Trip/trip-snapshot-qa.json"))
        s.save(Data("trip".utf8))
        return s
    }

    @Test func aQALaunchStartsFresh() {
        #expect(DebugLaunch(arguments: ["app", "-qaTab", "board", "-qaBoardId", "HUBLBG"]).startsTripFresh)
        #expect(DebugLaunch(arguments: ["app", "-qaTab", "commute"]).startsTripFresh)
    }

    @Test func aQAResumeKeepsItsTrip() {
        #expect(!DebugLaunch(arguments: ["app", "-qaTab", "board", "-qaResume", "1"]).startsTripFresh)
    }

    @Test func aLaunchFromTheHomeScreenNeverClearsTheRidersTrip() {
        #expect(!DebugLaunch(arguments: ["app"]).startsTripFresh)
    }

    @Test func theFileIsRemovedForAFreshQALaunch() {
        let s = store()
        s.startFresh(for: DebugLaunch(arguments: ["app", "-qaTab", "board"]))
        #expect(s.load() == nil)
    }

    @Test func theFileIsKeptOnResumeAndOnAHomeScreenLaunch() {
        let a = store()
        a.startFresh(for: DebugLaunch(arguments: ["app", "-qaTab", "board", "-qaResume", "1"]))
        #expect(a.load() != nil)
        let b = store()
        b.startFresh(for: DebugLaunch(arguments: ["app"]))
        #expect(b.load() != nil)
    }

    @Test func theAppServicesBuildsItsStoreFreshOnce() throws {
        // The app target and AppServices are not importable here: the call is checked in the source (the repo's #filePath rule).
        let source = try SourceTree.read("AppServices.swift")
        #expect(source.contains("startFresh(for: DebugLaunch.current)"))
    }
}
