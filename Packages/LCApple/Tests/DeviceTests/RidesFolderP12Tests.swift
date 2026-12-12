// R-INT (10 Dec): v4 CommuterCoreTests' device tests (files, logs, diagnostics, CLLocation), parked by T3 in
// LCCore/Device_moved/Tests where no target compiled them; carried here onto the Device layer they test.
import Foundation
import Testing
import TestSupport
@testable import Domain
@testable import Device
import Application

@Suite("Rides folder prune (R280, P12)")
struct RidesFolderP12Tests {
    private let now = Date(timeIntervalSince1970: 1_792_000_000)
    private let day: TimeInterval = 24 * 3600

    private func entry(_ name: String, daysOld: Double?, size: Int = 60) -> RidesFolder.Entry {
        RidesFolder.Entry(url: URL(fileURLWithPath: "/rides/\(name)"), size: size,
                          modified: daysOld.map { now.addingTimeInterval(-$0 * day) })
    }
    private func names(_ urls: [URL]) -> [String] { urls.map(\.lastPathComponent) }
    private var folder: RidesFolder { RidesFolder(directory: URL(fileURLWithPath: "/rides"), capBytes: 100) }

    @Test func oldFilesOverTheCapGoOldestFirstUntilUnderTheCap() {
        let entries = [entry("b.jsonl", daysOld: 45), entry("a.jsonl", daysOld: 60), entry("c.jsonl", daysOld: 20)]
        #expect(names(folder.plan(entries: entries, now: now)) == ["a.jsonl", "b.jsonl"], "180 B over a 100 B cap: 60 d then 45 d go, 20 d stays")
    }

    @Test func underTheCapNothingIsDeletedHoweverOld() {
        let entries = [entry("a.jsonl", daysOld: 400, size: 30), entry("b.jsonl", daysOld: 300, size: 30)]
        #expect(folder.plan(entries: entries, now: now).isEmpty)
    }

    @Test func nothingYoungerThanFourteenDaysIsEverDeletedEvenOverTheCap() {
        let entries = [entry("a.jsonl", daysOld: 13.9, size: 500), entry("b.jsonl", daysOld: 1, size: 500), entry("c.jsonl", daysOld: 0, size: 500)]
        #expect(folder.plan(entries: entries, now: now).isEmpty, "the field test's rides must survive until pulled")
    }

    @Test func aFileJustPastFourteenDaysCanGoWhenOverTheCap() {
        let entries = [entry("a.jsonl", daysOld: 14.1, size: 500), entry("n.jsonl", daysOld: 0, size: 1)]
        #expect(names(folder.plan(entries: entries, now: now)) == ["a.jsonl"])
    }

    @Test func protectedYoungFilesStillCountTowardTheCap() {
        let entries = [entry("young.jsonl", daysOld: 2, size: 90), entry("old.jsonl", daysOld: 60, size: 30)]
        #expect(names(folder.plan(entries: entries, now: now)) == ["old.jsonl"], "120 B over 100 B: the old file goes, the young one stays")
    }

    @Test func theFileBeingRecordedIsNeverDeleted() {
        let entries = [entry("live.jsonl", daysOld: 90, size: 500), entry("old.jsonl", daysOld: 60, size: 30), entry("recent.jsonl", daysOld: 1, size: 1)]
        let live = URL(fileURLWithPath: "/rides/live.jsonl")
        #expect(names(folder.plan(entries: entries, now: now, protecting: live)) == ["old.jsonl"])
    }

    @Test func aFutureDatedFileAfterAClockChangeIsKept() {
        let entries = [entry("future.jsonl", daysOld: -30, size: 500)]
        #expect(folder.plan(entries: entries, now: now).isEmpty, "clock set back: a file dated ahead of now is not provably old")
    }

    @Test func aFileWithNoReadableDateIsKept() {
        let entries = [entry("undated.jsonl", daysOld: nil, size: 500)]
        #expect(folder.plan(entries: entries, now: now).isEmpty)
    }

    @Test func onlyJsonlRideFilesAreEverPlanned() {
        let entries = [entry("notes.txt", daysOld: 90, size: 500), entry("a.jsonl", daysOld: 90, size: 500), entry("n.jsonl", daysOld: 0, size: 1)]
        #expect(names(folder.plan(entries: entries, now: now)) == ["a.jsonl"])
    }

    // MARK: real folder

    private func makeFolder(_ files: [(String, Double, Int)]) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lc-rides-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (name, daysOld, size) in files {
            let url = dir.appendingPathComponent(name)
            try Data(repeating: 0x41, count: size).write(to: url)
            try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-daysOld * day)], ofItemAtPath: url.path)
        }
        return dir
    }

    @Test func pruneDeletesOnDiskOldestFirstAndReportsWhatItDid() throws {
        let dir = try makeFolder([("ride-old.jsonl", 40, 60), ("ride-mid.jsonl", 30, 60), ("ride-new.jsonl", 3, 60), ("keep.txt", 90, 60)])
        defer { try? FileManager.default.removeItem(at: dir) }
        let outcome = RidesFolder(directory: dir, capBytes: 100).prune(now: now)
        let left = Set(try FileManager.default.contentsOfDirectory(atPath: dir.path))
        #expect(left == ["ride-new.jsonl", "keep.txt"])
        #expect(outcome.removed.count == 2 && outcome.failed.isEmpty)
        #expect(outcome.remainingBytes == 60)
    }

    @Test func aMissingFolderIsANoOpNotACrash() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lc-rides-missing-\(UUID().uuidString)")
        #expect(RidesFolder(directory: dir).prune(now: now) == RidesFolder.Outcome())
    }

    @Test func aFileThatCannotBeRemovedDoesNotStopTheRestAndStillCountsTowardTheCap() throws {
        let dir = try makeFolder([("a.jsonl", 90, 60), ("b.jsonl", 80, 60), ("c.jsonl", 70, 60), ("d.jsonl", 1, 10)])
        defer { try? FileManager.default.removeItem(at: dir) }
        struct Locked: Error {}
        let outcome = RidesFolder(directory: dir, capBytes: 100).prune(now: now) { url in
            if url.lastPathComponent == "a.jsonl" { throw Locked() }
            try FileManager.default.removeItem(at: url)
        }
        #expect(outcome.failed.map(\.lastPathComponent) == ["a.jsonl"])
        #expect(outcome.removed.map(\.lastPathComponent) == ["b.jsonl", "c.jsonl"], "a.jsonl stuck: its bytes stay counted, so the next oldest go")
        #expect(outcome.remainingBytes == 70)
    }

    @Test func aFileAlreadyGoneCountsAsFreedSoTheNextOldestStays() throws {
        // Two prunes overlapping: the other one removed a.jsonl first. Its bytes are free; b.jsonl must not go for it.
        let dir = try makeFolder([("a.jsonl", 90, 60), ("b.jsonl", 80, 60), ("d.jsonl", 1, 10)])
        defer { try? FileManager.default.removeItem(at: dir) }
        let outcome = RidesFolder(directory: dir, capBytes: 100).prune(now: now) { url in
            if url.lastPathComponent == "a.jsonl" { throw CocoaError(.fileNoSuchFile) }
            try FileManager.default.removeItem(at: url)
        }
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("b.jsonl").path), "130 B - 60 B gone = 70 B, under the 100 B cap")
        #expect(outcome.failed.isEmpty)
        #expect(outcome.vanished.map(\.lastPathComponent) == ["a.jsonl"])
        #expect(outcome.remainingBytes == 70)
    }

    @Test func theLiveFileIsProtectedOnDiskEvenWhenNamedByADifferentPathForm() throws {
        let dir = try makeFolder([("live.jsonl", 90, 500), ("old.jsonl", 60, 30), ("recent.jsonl", 1, 1)])
        defer { try? FileManager.default.removeItem(at: dir) }
        // Same file, spelled with a `..` hop: exact URL equality would miss it.
        let live = URL(fileURLWithPath: dir.path + "/../" + dir.lastPathComponent + "/live.jsonl")
        let outcome = RidesFolder(directory: dir, capBytes: 100).prune(now: now, protecting: live)
        let left = Set(try FileManager.default.contentsOfDirectory(atPath: dir.path))
        #expect(left.contains("live.jsonl"), "the file being recorded survives, however its URL is spelled")
        #expect(!left.contains("old.jsonl"))
        #expect(outcome.removed.map(\.lastPathComponent) == ["old.jsonl"])
    }

    @Test func aClockSetForwardDoesNotMakeRecentRidesLookOld() {
        // Clock jumped 40 days ahead: every real-young ride now reads 41+ days old. Age is measured against the newest
        // ride, so rides within 14 days of it stay; only a ride genuinely 14 d or more before the newest can go.
        let entries = [entry("newest.jsonl", daysOld: 41, size: 500), entry("two.jsonl", daysOld: 42, size: 500),
                       entry("three.jsonl", daysOld: 43, size: 500), entry("ancient.jsonl", daysOld: 61, size: 500)]
        #expect(names(folder.plan(entries: entries, now: now)) == ["ancient.jsonl"])
    }

    // MARK: wiring (app target; #filePath source check)

    // R-INT (10 Dec): v4's RideRecorder split (T6): the recorder's rules are Application's `RideRecorder`, the file work is
    // AppDevice's `RidesFolderSink` (the prune queue), and the launch prune is the app root's. Same intent, found by name.
    @Test func theAppPrunesAtLaunchAndWhenARideIsClosedOnOneSerialQueueWithTheLiveFileCapturedOnTheCaller() throws {
        // 11 Dec 2026 (views that decide, job A): the launch prune is the composition root's launch work, not a view's.
        let root = try SourceTree.read("LondonCommuterScene.swift")
        #expect(root.contains("graph.values.recorder.prune()"), "launch prunes Documents/Rides")
        #expect(!(try SourceTree.read("AppRootView.swift")).contains("recorder.prune()"), "the root view prunes nothing")
        let recorder = try SourceTree.read("RideRecording.swift")
        let sink = try SourceTree.read("AppDevice/RideRecorder.swift")
        #expect(sink.contains("private static let pruneQueue = DispatchQueue("), "one private serial queue, so two prunes never overlap")
        let fn = try #require(sink.range(of: "public func prune(protecting open: String?) {"))
        let body = String(sink[fn.upperBound...].prefix(900))
        #expect(!body.contains("DispatchQueue.global"), "no concurrent queue")
        #expect(recorder.contains("public func prune() { sink.prune(protecting: isRecording ? lastFile : nil) }"),
                "recorder state is read on the calling thread, before the hop")
        let capture = try #require(body.range(of: "let live = open.map"))
        let hop = try #require(body.range(of: "pruneQueue.async"))
        #expect(capture.lowerBound < hop.lowerBound, "the live file is captured before the hop")
        #expect(body.contains("RidesFolder(directory: dir).prune(protecting: live)"), "the prune runs the Core policy")
        let stop = try #require(recorder.range(of: "public func stop() {\n        guard isRecording"))
        let afterStop = String(recorder[stop.upperBound...].prefix(400))
        #expect(afterStop.contains("prune()"), "closing a ride prunes")
    }
}
