import Device
import Domain
import Application
import CoreLocation
import Foundation

// Ride recorder and trip location (Change 17), the device half (T6): the files in Documents/Rides and the continuous GPS.
// The rules and the rows are Application's `RideRecorder`, `TripRideRecording` and `ContinuousLocation`.

/// Documents/Rides: one file open at a time, writes on a serial queue (v4's behaviour).
public final class RidesFolderSink: RideFileSink {
    private var handle: FileHandle?
    private let queue = DispatchQueue(label: "LondonCommuter.RideRecorder")
    /// R280: one serial queue, so a launch prune and a ride-close prune never overlap.
    private static let pruneQueue = DispatchQueue(label: "LondonCommuter.RidesPrune", qos: .utility)
    /// Returns once every prune asked for so far has run (for `AppDeviceTests`).
    static func waitForPrunes() { pruneQueue.sync {} }

    private let directory: URL

    public convenience init() { self.init(directory: Self.directory) }
    /// Over a given folder (the seam for `AppDeviceTests`).
    init(directory: URL) { self.directory = directory }

    public static var directory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Rides", isDirectory: true)
    }

    public var build: String { Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?" }

    public func open(name: String) -> String? {
        let dir = directory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name)
        FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = try? FileHandle(forWritingTo: url)
        return handle == nil ? nil : name
    }

    public func append(_ line: Data) {
        guard let handle else { return }
        queue.async { try? handle.write(contentsOf: line) }
    }

    public func close() {
        queue.sync {
            try? handle?.close()
            handle = nil
        }
    }

    public func prune(protecting open: String?) {
        let dir = directory
        let live = open.map { dir.appendingPathComponent($0) }
        Self.pruneQueue.async {
            let outcome = RidesFolder(directory: dir).prune(protecting: live)
            if !outcome.removed.isEmpty || !outcome.failed.isEmpty {
                LCLog.router.info("rides prune removed \(outcome.removed.count) failed \(outcome.failed.count) left \(outcome.remainingBytes) B")
            }
        }
    }

    /// Every ride file on the phone, newest first.
    public static func allRides(in directory: URL = directory) -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.filter { $0.pathExtension == "jsonl" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }
}
