import Foundation
import Testing
@testable import TestSupport

/// 12 Dec 2026 (minor 3 of the v3.3 review): CLAUDE.md, "a test waits on an event or an injected clock, never on elapsed time".
@Suite("Tests wait on events, never on elapsed time")
struct TestsWaitOnEventsTests {
    /// The calls that let time pass, and the app's real timer. Built so that this file does not name them itself.
    private static let timed = ["sle" + "ep(", "usle" + "ep", "async" + "After", "run(un" + "til:", "run(mode" + ":", "GCDDeadline" + "Scheduler("]

    static func named(in source: String) -> [String] {
        timed.filter { word in
            source.split(separator: "\n").contains { line in
                let code = line.components(separatedBy: "//")[0]
                return code.contains(word)
            }
        }
    }

    @Test func eachTimedCallIsSeen() {
        for planted in ["try await Task.sle" + "ep(for: .milliseconds(5))", "Thread.sle" + "ep(forTimeInterval: 1)", "usle" + "ep(50)",
                        "queue.async" + "After(deadline: t) {}", "RunLoop.main.run(un" + "til: Date())", "deadlines: GCDDeadline" + "Scheduler()"] {
            #expect(Self.named(in: "let a = 1\n    \(planted)").isEmpty == false, "not seen: \(planted)")
        }
        #expect(Self.named(in: "// was Task.sle" + "ep(for: x)\nawait waitUntil { done }").isEmpty)
    }

    @Test func noTestFileLetsTimePass() throws {
        let packages = SourceTree.root.appendingPathComponent("Packages")
        var folders = [SourceTree.root.appendingPathComponent("StoreTests")]
        for p in try FileManager.default.contentsOfDirectory(atPath: packages.path) { folders.append(packages.appendingPathComponent("\(p)/Tests")) }
        var read = 0
        for folder in folders {
            for case let file as URL in FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) ?? .init() where file.pathExtension == "swift" {
                read += 1
                let found = Self.named(in: try String(contentsOf: file, encoding: .utf8))
                let text = try String(contentsOf: file, encoding: .utf8)
                if text.contains("@Test"), text.contains("wait" + "Until {") || text.contains("bounded" + "Wait") {
                    #expect(text.contains(".endsAHang"), "\(file.lastPathComponent) waits for events with no hang guard on its suite")
                }
                #expect(found.isEmpty, "\(file.lastPathComponent) waits on elapsed time: \(found). Use waitUntil, Gate or HeldDeadlines (TestSupport/EventWaits.swift)")
            }
        }
        #expect(read > 200, "the test folders were read: \(read) files")
    }
}
