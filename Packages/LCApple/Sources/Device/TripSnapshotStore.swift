import Application
import Domain
import Foundation

// PR-A3 (plan A1, section 5 "App killed / reboot"): where the trip's resume file lives. One small JSON file
// (`TripSnapshot`, Core), written atomically, readable after the first unlock following a reboot (file protection
// "until first user authentication": a trip resumed in the pocket before Face ID would otherwise find it locked).
// It lives in Application Support, never in Documents: `Documents/Rides` is what the lead reads to tell whether JB
// is tracking with the legacy tracker (PR checklist section 1), and Documents is shown in the Files app.

/// Reads, writes and removes the one trip file. Never throws: a failure is a missing snapshot, and the trip goes on.

/// The snapshot on disk.
public struct FileTripSnapshotStore: TripSnapshotStoring {
    public let url: URL

    public init(url: URL) { self.url = url }

    /// `Application Support/LondonCommuter/Trip/trip-snapshot.json` (`trip-snapshot-qa.json` for a QA run) in the app's container; nil if the system gives
    /// no Application Support directory (never seen; the trip then simply cannot resume).
    public static func standard(fileManager: FileManager = .default, qa: Bool = false) -> FileTripSnapshotStore? {
        guard let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        // R282: a QA run's trip lives in a file of its own, so it is never resumed as the rider's (nor theirs in a QA run).
        let name = qa ? "trip-snapshot-qa.json" : "trip-snapshot.json"
        return FileTripSnapshotStore(url: base.appendingPathComponent("LondonCommuter/Trip/\(name)", isDirectory: false))
    }

    public func load() -> Data? {
        do {
            return try Data(contentsOf: url)
        } catch {
            return nil
        }
    }

    @discardableResult
    public func save(_ data: Data) -> Bool {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            #if os(iOS) || os(watchOS)
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            #else
            try data.write(to: url, options: [.atomic])
            #endif
            return true
        } catch {
            return false
        }
    }

    /// KO / P1-C-9: a QA launch starts its trip afresh unless it is a `-qaResume` relaunch (as its commute scratch does, R277).
    /// Only ever the QA file (R282): a caller handing in the rider's store cannot wipe the rider's trip.
    public func startFresh(for launch: DebugLaunch) {
        if launch.startsTripFresh, url.lastPathComponent == "trip-snapshot-qa.json" { delete() }
    }

    public func delete() {
        do {
            try FileManager.default.removeItem(at: url)
        } catch {
            // Already gone, or never written: nothing to remove.
        }
    }
}

/// No resume file at all (no Application Support directory). The trip runs; it cannot resume after a kill.
