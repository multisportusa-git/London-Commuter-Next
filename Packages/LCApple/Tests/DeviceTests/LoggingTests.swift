// R-INT (10 Dec): v4 CommuterCoreTests' device tests (files, logs, diagnostics, CLLocation), parked by T3 in
// LCCore/Device_moved/Tests where no target compiled them; carried here onto the Device layer they test.
import os
import Foundation
import Testing
@testable import Domain
@testable import Device
import Application

// These tests share LCLog's process-wide mirror, so they run one at a time.
@Suite("Logging", .serialized)
struct LoggingTests {
    private func tempDir() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("lc-log-\(UUID().uuidString)", isDirectory: true)
    }

    @Test func fiveCategories() {
        #expect(Set(LCLog.Category.allCases.map(\.rawValue)) == ["provider", "tracker", "context", "router", "theme"])
    }

    @Test func linesCarryCategoryLevelAndText() {
        let line = LogFile.line(category: "tracker", level: "info", text: "on board", date: Date(timeIntervalSince1970: 0))
        #expect(line.hasSuffix("tracker info on board"))
        #expect(line.hasPrefix("1970-01-01T00:00:00.000"))
    }

    @Test func rollsAtTheCapAndKeepsOnlyKeep() throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let file = LogFile(directory: dir, maxBytes: 1024, keep: 2)
        for i in 0..<200 { file.append("line \(i) " + String(repeating: "x", count: 40)) }
        file.flush()
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()
        #expect(names == ["lc.1.log", "lc.2.log", "lc.log"], "current plus two older, nothing more: \(names)")
        for n in names {
            let size = try FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent(n).path)[.size] as? Int ?? 0
            #expect(size <= 1024, "\(n) is \(size) bytes")
        }
        let last = try String(contentsOf: dir.appendingPathComponent("lc.log"), encoding: .utf8)
        #expect(last.contains("line 199 "), "the newest line is in the current file")
    }

    @Test func reopeningAppendsRatherThanTruncates() throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let a = LogFile(directory: dir, maxBytes: 4096, keep: 1)
        a.append("first"); a.flush()
        let b = LogFile(directory: dir, maxBytes: 4096, keep: 1)
        b.append("second"); b.flush()
        let text = try String(contentsOf: dir.appendingPathComponent("lc.log"), encoding: .utf8)
        #expect(text == "first\nsecond\n")
    }

    @Test func debugMirrorWritesAnEmittedLine() throws {
        #if DEBUG
        let dir = tempDir()
        defer {
            LCLog.mirror.withLock { $0 = nil }
            LCLog.echoToStdout.withLock { $0 = false }
            try? FileManager.default.removeItem(at: dir)
        }
        LCLog.startDebugMirror(in: dir)
        LCLog.router.info("deep link /board/HUBLBG")
        LCLog.mirror.withLock { $0 }?.flush()
        let text = try String(contentsOf: dir.appendingPathComponent("Logs/lc.log"), encoding: .utf8)
        #expect(text.contains("router info deep link /board/HUBLBG"))
        #endif
    }

    @Test func diagnosticsStartRunsOnce() throws {
        #if DEBUG
        let dir = tempDir()
        defer {
            LCLog.mirror.withLock { $0 = nil }
            LCLog.echoToStdout.withLock { $0 = false }
            try? FileManager.default.removeItem(at: dir)
        }
        let build = BuildInfo(version: "1.0", build: "99", sha: "abc1234")
        Diagnostics.start(documents: dir, build: build)
        Diagnostics.start(documents: dir, build: build)   // `.onAppear` firing again must change nothing
        LCLog.mirror.withLock { $0 }?.flush()
        let text = try String(contentsOf: dir.appendingPathComponent("Logs/lc.log"), encoding: .utf8)
        #expect(text.components(separatedBy: "launch v1.0 (99) · abc1234").count - 1 == 1, "one launch line, not two")
        #endif
    }
}
