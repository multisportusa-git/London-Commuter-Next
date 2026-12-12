import Application
import Domain
import Foundation

/// Bounded prune of `Documents/Rides` (R280, P12). Policy, set with JB's field test in mind: a ride file younger
/// than `protectedAge` (14 days) is never deleted, whatever the folder size; beyond that, the oldest files go first
/// until the folder is at or under `capBytes` (50 MB). Only `.jsonl` ride files are ever touched.
public struct RidesFolder: Sendable {
    public static let protectedAge: TimeInterval = 14 * 24 * 3600
    public static let capBytes = 50 * 1024 * 1024

    public let directory: URL
    public let capBytes: Int
    public let protectedAge: TimeInterval

    public init(directory: URL, capBytes: Int = RidesFolder.capBytes, protectedAge: TimeInterval = RidesFolder.protectedAge) {
        self.directory = directory
        self.capBytes = capBytes
        self.protectedAge = protectedAge
    }

    public struct Entry: Sendable, Equatable {
        public let url: URL
        public let size: Int
        public let modified: Date?
        public init(url: URL, size: Int, modified: Date?) {
            self.url = url
            self.size = size
            self.modified = modified
        }
    }

    public struct Outcome: Sendable, Equatable {
        public var removed: [URL] = []
        public var failed: [URL] = []
        /// Files another pass had already removed; their bytes count as freed.
        public var vanished: [URL] = []
        public var remainingBytes = 0
    }

    /// Ride files that may be deleted, oldest first: a `.jsonl`, not `protecting` (the file being recorded, matched by
    /// file name since every ride lives in the one folder, so a different spelling of its URL still matches), with a
    /// readable date at least `protectedAge` before the reference time. The reference is `min(now, newest ride date)`:
    /// a file dated ahead of `now` (clock set back) is kept, and so is every ride within `protectedAge` of the newest
    /// one, which stops a clock set forward from making recent rides look old. An undated file is kept.
    private func candidates(_ rides: [Entry], now: Date, protecting: URL?) -> [Entry] {
        let reference = min(now, rides.compactMap(\.modified).max() ?? now)
        return rides
            .filter { entry in
                guard entry.url.lastPathComponent != protecting?.lastPathComponent, let modified = entry.modified else { return false }
                return reference.timeIntervalSince(modified) >= protectedAge
            }
            .sorted { ($0.modified ?? .distantFuture, $0.url.lastPathComponent) < ($1.modified ?? .distantFuture, $1.url.lastPathComponent) }
    }

    /// Which files to delete, oldest first, until the folder is at or under the cap. Every ride file counts toward
    /// the size, candidates or not.
    public func plan(entries: [Entry], now: Date, protecting: URL? = nil) -> [URL] {
        let rides = entries.filter { $0.url.pathExtension == "jsonl" }
        var total = rides.reduce(0) { $0 + $1.size }
        var doomed: [URL] = []
        for entry in candidates(rides, now: now, protecting: protecting) where total > capBytes {
            doomed.append(entry.url)
            total -= entry.size
        }
        return doomed
    }

    /// Prunes the folder on disk. Never throws: a missing folder, an unreadable file or a failed removal leaves the
    /// rest of the pass running (a file that cannot go keeps counting toward the cap, so the next oldest goes
    /// instead). Deleting only frees space, so a full disk does not stop it.
    @discardableResult
    public func prune(now: Date = Date(), protecting: URL? = nil,
                      remove: (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }) -> Outcome {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys) else {
            return Outcome()
        }
        let rides: [Entry] = urls.compactMap { url in
            guard url.pathExtension == "jsonl" else { return nil }
            let values = try? url.resourceValues(forKeys: Set(keys))
            guard values?.isRegularFile ?? true else { return nil }
            return Entry(url: url, size: values?.fileSize ?? 0, modified: values?.contentModificationDate)
        }
        var outcome = Outcome()
        var total = rides.reduce(0) { $0 + $1.size }
        for entry in candidates(rides, now: now, protecting: protecting) where total > capBytes {
            do {
                try remove(entry.url)
                outcome.removed.append(entry.url)
                total -= entry.size
            } catch {
                if Self.isAlreadyGone(error) {
                    // Another pass removed it first: those bytes are free, so nothing further goes on its account.
                    outcome.vanished.append(entry.url)
                    total -= entry.size
                } else {
                    outcome.failed.append(entry.url)
                }
            }
        }
        outcome.remainingBytes = total
        return outcome
    }

    private static func isAlreadyGone(_ error: Error) -> Bool {
        let e = error as NSError
        if e.domain == NSCocoaErrorDomain { return e.code == NSFileNoSuchFileError || e.code == NSFileReadNoSuchFileError }
        if e.domain == NSPOSIXErrorDomain { return e.code == Int(ENOENT) }
        return false
    }
}
