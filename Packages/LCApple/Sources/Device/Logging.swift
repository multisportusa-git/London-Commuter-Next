import Application
import Domain
import Foundation
import os

/// Logging for the app layer (spec section 12 diagnostics, S2.2): `os.Logger` with five categories,
/// and in DEBUG builds a mirror to stdout and a rolling file in the app container so a session can be
/// pulled with `devicectl ... copy from`.
///
///     LCLog.provider.info("board loaded: \(stationId) \(count) rows")
///
/// What to log: events and counts. Never API keys, tokens, or raw coordinates.
public enum LCLog {
    public enum Category: String, CaseIterable, Sendable {
        case provider, tracker, context, router, theme
    }

    public static let subsystem = "com.coresf.londoncommuter"

    public static let provider = LCLogger(.provider)
    public static let tracker = LCLogger(.tracker)
    public static let context = LCLogger(.context)
    public static let router = LCLogger(.router)
    public static let theme = LCLogger(.theme)

    /// The DEBUG mirror, once `startDebugMirror` has run. Nil in Release and before the app starts it.
    static let mirror = OSAllocatedUnfairLock<LogFile?>(initialState: nil)
    static let echoToStdout = OSAllocatedUnfairLock<Bool>(initialState: false)

    /// Starts the DEBUG mirror: every log line also goes to stdout and to `Logs/lc.log` under `directory`
    /// (the app's Documents folder), rolled at `maxBytes` and keeping `keep` older files. No-op in Release.
    public static func startDebugMirror(in directory: URL, maxBytes: Int = 512 * 1024, keep: Int = 3) {
        #if DEBUG
        mirror.withLock { $0 = LogFile(directory: directory.appendingPathComponent("Logs", isDirectory: true),
                                       maxBytes: maxBytes, keep: keep) }
        echoToStdout.withLock { $0 = true }
        #endif
    }

    /// Where the DEBUG log lives, for diagnostics screens.
    public static var debugLogURL: URL? { mirror.withLock { $0?.currentURL } }
}

public struct LCLogger: Sendable {
    public let category: LCLog.Category
    private let logger: Logger

    init(_ category: LCLog.Category) {
        self.category = category
        self.logger = Logger(subsystem: LCLog.subsystem, category: category.rawValue)
    }

    public func debug(_ message: @autoclosure () -> String) { emit(.debug, message()) }
    public func info(_ message: @autoclosure () -> String) { emit(.info, message()) }
    public func error(_ message: @autoclosure () -> String) { emit(.error, message()) }

    enum Level: String { case debug, info, error }

    func emit(_ level: Level, _ text: String) {
        switch level {
        case .debug: logger.debug("\(text, privacy: .public)")
        case .info: logger.info("\(text, privacy: .public)")
        case .error: logger.error("\(text, privacy: .public)")
        }
        #if DEBUG
        let line = LogFile.line(category: category.rawValue, level: level.rawValue, text: text)
        if LCLog.echoToStdout.withLock({ $0 }) { print(line) }
        LCLog.mirror.withLock { $0 }?.append(line)
        #endif
    }
}

/// A size-capped log file: `lc.log` is current; at `maxBytes` it becomes `lc.1.log`, `lc.1.log` becomes
/// `lc.2.log`, and so on up to `keep`, then the oldest is dropped. Writes happen on one serial queue.
final class LogFile: @unchecked Sendable {   // all mutable state is touched on `queue` only
    private let directory: URL
    private let maxBytes: Int
    private let keep: Int
    private let queue = DispatchQueue(label: "com.coresf.londoncommuter.logfile")
    private var handle: FileHandle?
    private var size = 0

    var currentURL: URL { directory.appendingPathComponent("lc.log") }
    private func url(_ n: Int) -> URL { directory.appendingPathComponent("lc.\(n).log") }

    init(directory: URL, maxBytes: Int, keep: Int) {
        self.directory = directory
        self.maxBytes = max(1024, maxBytes)
        self.keep = max(1, keep)
        queue.sync {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            size = (try? FileManager.default.attributesOfItem(atPath: currentURL.path)[.size] as? Int) ?? 0
        }
    }

    static func line(category: String, level: String, text: String, date: Date = Date()) -> String {
        "\(date.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: true).timeZone(separator: .omitted))) \(category) \(level) \(text)"
    }

    func append(_ line: String) {
        queue.async { [self] in
            let data = Data((line + "\n").utf8)
            if size + data.count > maxBytes { roll() }
            if handle == nil {
                if !FileManager.default.fileExists(atPath: currentURL.path) {
                    FileManager.default.createFile(atPath: currentURL.path, contents: nil)
                }
                handle = try? FileHandle(forWritingTo: currentURL)
                _ = try? handle?.seekToEnd()
            }
            try? handle?.write(contentsOf: data)
            size += data.count
        }
    }

    /// Blocks until queued writes are done (tests, and before a deliberate crash).
    func flush() { queue.sync {} }

    private func roll() {
        try? handle?.close(); handle = nil
        let fm = FileManager.default
        try? fm.removeItem(at: url(keep))
        for n in stride(from: keep - 1, through: 1, by: -1) where fm.fileExists(atPath: url(n).path) {
            try? fm.moveItem(at: url(n), to: url(n + 1))
        }
        try? fm.moveItem(at: currentURL, to: url(1))
        size = 0
    }
}
