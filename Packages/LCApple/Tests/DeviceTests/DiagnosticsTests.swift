// R-INT (10 Dec): v4 CommuterCoreTests' device tests (files, logs, diagnostics, CLLocation), parked by T3 in
// LCCore/Device_moved/Tests where no target compiled them; carried here onto the Device layer they test.
import Foundation
import Testing
@testable import Domain
@testable import Device
import Application

@Suite("Build info and diagnostics")
struct DiagnosticsTests {
    private func tempDir() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("lc-diag-\(UUID().uuidString)", isDirectory: true)
    }

    @Test func buildInfoReadsThePlistKeys() {
        let b = BuildInfo(info: ["CFBundleShortVersionString": "1.0", "CFBundleVersion": "14", "GitSHA": "ad45154+"])
        #expect(b.label == "v1.0 (14)")
        #expect(b.longLabel == "v1.0 (14) · ad45154+")
    }

    @Test func buildInfoNeverHidesAMissingValue() {
        let b = BuildInfo(info: nil)
        #expect(b.longLabel == "v? (?) · unknown")
    }

    @Test func payloadsAreWrittenAsJSONFilesNamedByTimeAndContent() throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let f = DiagnosticsFolder(documents: dir)
        let when = Date(timeIntervalSince1970: 1_791_590_100)
        let a = try f.writePayload(kind: "diagnostics", data: Data(#"{"crash":1}"#.utf8), at: when)
        let b = try f.writePayload(kind: "diagnostics", data: Data(#"{"crash":2}"#.utf8), at: when)
        #expect(a != b, "different payloads in the same second keep separate files")
        #expect(a.deletingLastPathComponent().lastPathComponent == "MetricKit")
        #expect(a.lastPathComponent.hasPrefix("diagnostics-"))
        #expect(try Data(contentsOf: a) == Data(#"{"crash":1}"#.utf8))
    }

    @Test func aRepeatedPayloadIsNotWrittenAgain() throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let f = DiagnosticsFolder(documents: dir)
        let when = Date(timeIntervalSince1970: 1_791_590_100)
        let first = try f.writePayload(kind: "diagnostics", data: Data("crash".utf8), at: when)
        let again = try f.writePayload(kind: "diagnostics", data: Data("crash".utf8), at: when)
        #expect(first == again, "MetricKit handing over the same payload on a later launch finds the file")
        #expect(try FileManager.default.contentsOfDirectory(atPath: f.metricKit.path).count == 1)
    }

    @Test func fingerprintIsStableAcrossRuns() {
        #expect(DiagnosticsFolder.fingerprint(Data("hello".utf8)) == "a430d846", "FNV-1a 64 of \"hello\" starts a430d846")
        #expect(DiagnosticsFolder.fingerprint(Data()) == "cbf29ce4")
    }

    @Test func oldestPayloadsAreDroppedBeyondKeep() throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let f = DiagnosticsFolder(documents: dir, keep: 3)
        for i in 0..<6 {
            let url = try f.writePayload(kind: "metrics", data: Data("\(i)".utf8), at: Date(timeIntervalSince1970: 1_791_590_100 + Double(i) * 60))
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_791_590_100 + Double(i) * 60)], ofItemAtPath: url.path)
        }
        let left = try FileManager.default.contentsOfDirectory(atPath: f.metricKit.path)
        #expect(left.count == 3, "kept \(left.count): \(left)")
    }

    @Test func notesLandInTheDiagnosticsFolder() throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let f = DiagnosticsFolder(documents: dir)
        let url = try f.writeNote(name: "crash-test.txt", text: "build 14\n")
        #expect(url.path.hasSuffix("Diagnostics/crash-test.txt"))
        #expect(try String(contentsOf: url, encoding: .utf8) == "build 14\n")
    }

    @Test func crashTestFlagIsParsedTheWayTheAppReadsIt() {
        // Diagnostics.start reads `DebugLaunch.bool(.crashTest)`: a bare flag or YES crashes, NO or nothing does not.
        #expect(DebugLaunch(arguments: ["app", "-qa.crashTest"]).bool(.crashTest))
        #expect(DebugLaunch(arguments: ["app", "-qa.crashTest", "YES"]).bool(.crashTest))
        #expect(!DebugLaunch(arguments: ["app", "-qa.crashTest", "NO"]).bool(.crashTest))
        #expect(!DebugLaunch(arguments: ["app"]).bool(.crashTest))
    }
}
