import Application
import Domain
import Foundation
import os
#if canImport(MetricKit) && os(iOS)
import MetricKit
#endif

/// Diagnostics files in the app container (S2.2 release safety):
///   Documents/MetricKit/        crash, hang and metric payloads from MetricKit, as JSON
///   Documents/Diagnostics/      small text files the app writes itself (the DEBUG crash test marker)
/// Pull them with `xcrun devicectl device copy from ... --source Documents/MetricKit`.
public struct DiagnosticsFolder: Sendable {
    public let root: URL
    public let keep: Int

    public init(documents: URL, keep: Int = 30) {
        self.root = documents
        self.keep = keep
    }

    public var metricKit: URL { root.appendingPathComponent("MetricKit", isDirectory: true) }
    public var diagnostics: URL { root.appendingPathComponent("Diagnostics", isDirectory: true) }

    /// Writes `data` as `<kind>-<time>-<hash>.json` in `Documents/MetricKit/` and drops the oldest files
    /// beyond `keep`. The name comes from the payload's own time and a hash of its content, so MetricKit
    /// handing the same payload over again on a later launch finds the file and writes nothing: a repeat
    /// never adds a copy or pushes a real report out through the `keep` limit. Returns the file's URL.
    @discardableResult
    public func writePayload(kind: String, data: Data, at date: Date) throws -> URL {
        try FileManager.default.createDirectory(at: metricKit, withIntermediateDirectories: true)
        let stamp = date.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false)
            .timeSeparator(.omitted).dateSeparator(.omitted).timeZone(separator: .omitted))
        let url = metricKit.appendingPathComponent("\(kind)-\(stamp)-\(Self.fingerprint(data)).json")
        if FileManager.default.fileExists(atPath: url.path) { return url }
        try data.write(to: url, options: .atomic)
        prune()
        return url
    }

    /// FNV-1a (64 bit) of `data`, first 8 hex digits: stable across launches, unlike `Hasher`.
    static func fingerprint(_ data: Data) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for byte in data { h = (h ^ UInt64(byte)) &* 0x100000001b3 }
        return String(String(h, radix: 16).prefix(8))
    }

    /// Writes a text note to `Documents/Diagnostics/<name>`, replacing any older one of that name.
    @discardableResult
    public func writeNote(name: String, text: String) throws -> URL {
        try FileManager.default.createDirectory(at: diagnostics, withIntermediateDirectories: true)
        let url = diagnostics.appendingPathComponent(name)
        try Data(text.utf8).write(to: url, options: .atomic)
        return url
    }

    private func prune() {
        let fm = FileManager.default
        let files = ((try? fm.contentsOfDirectory(at: metricKit, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
            .sorted { (a: URL, b: URL) in
                let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return da > db
            }
        for old in files.dropFirst(keep) { try? fm.removeItem(at: old) }
    }
}

public enum Diagnostics {
    private static let started = OSAllocatedUnfairLock(initialState: false)

    /// One call at app launch. Always records MetricKit payloads (iOS); in DEBUG also starts the log
    /// mirror (stdout + `Documents/Logs/lc.log`) and honours `-qa.crashTest`.
    public static func start(documents: URL, build: BuildInfo = .main) {
        // `.onAppear` can fire again (scene reconnects): a second start would open a second log file on the
        // same path, subscribe to MetricKit twice and re-process the past payloads.
        guard started.withLock({ let first = !$0; $0 = true; return first }) else { return }
        LCLog.startDebugMirror(in: documents)
        LCLog.router.info("launch \(build.longLabel) \(ProcessInfo.processInfo.operatingSystemVersionString)")
        let folder = DiagnosticsFolder(documents: documents)
        #if canImport(MetricKit) && os(iOS)
        MetricKitRecorder.shared.start(folder: folder)
        #endif
        #if DEBUG
        if DebugLaunch.bool(.crashTest) { crashTest(folder: folder, build: build) }
        #endif
    }

    #if DEBUG
    /// `-qa.crashTest`: write a marker file saying which build is about to crash, flush the log, then
    /// trap two seconds later (after the first screen). MetricKit delivers the crash report on a later
    /// launch (it can take hours); the marker is the immediate evidence.
    static func crashTest(folder: DiagnosticsFolder, build: BuildInfo) {
        let note = "crashTest requested at \(Date().formatted(.iso8601)) by build \(build.longLabel)\n"
        _ = try? folder.writeNote(name: "crash-test.txt", text: note)
        LCLog.router.error("crashTest: trapping in 2 s (\(build.longLabel))")
        LCLog.mirror.withLock { $0 }?.flush()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            fatalError("-qa.crashTest requested")
        }
    }
    #endif
}

#if canImport(MetricKit) && os(iOS)
/// Subscribes to MetricKit and keeps every payload as JSON (diagnostic payloads carry crash and hang
/// call stacks). Thin by design: the file handling is `DiagnosticsFolder`, which is tested on the Mac.
final class MetricKitRecorder: NSObject, MXMetricManagerSubscriber, @unchecked Sendable {  // `folder` is lock-guarded
    static let shared = MetricKitRecorder()
    private let folder = OSAllocatedUnfairLock<DiagnosticsFolder?>(initialState: nil)

    func start(folder: DiagnosticsFolder) {
        self.folder.withLock { $0 = folder }
        MXMetricManager.shared.add(self)
        // Payloads that arrived while the app was not running; written off the main thread. Saving is
        // idempotent (see `DiagnosticsFolder.writePayload`), so payloads MetricKit repeats are not duplicated.
        DispatchQueue.global(qos: .utility).async { [self] in
            didReceive(MXMetricManager.shared.pastPayloads)
            didReceive(MXMetricManager.shared.pastDiagnosticPayloads)
        }
    }

    func didReceive(_ payloads: [MXMetricPayload]) {
        guard let folder = folder.withLock({ $0 }) else { return }
        for p in payloads { _ = try? folder.writePayload(kind: "metrics", data: p.jsonRepresentation(), at: p.timeStampEnd) }
        if !payloads.isEmpty { LCLog.provider.info("MetricKit: \(payloads.count) metric payload(s) saved") }
    }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        guard let folder = folder.withLock({ $0 }) else { return }
        for p in payloads { _ = try? folder.writePayload(kind: "diagnostics", data: p.jsonRepresentation(), at: p.timeStampEnd) }
        if !payloads.isEmpty { LCLog.provider.error("MetricKit: \(payloads.count) diagnostic payload(s) saved (crash/hang)") }
    }
}
#endif
