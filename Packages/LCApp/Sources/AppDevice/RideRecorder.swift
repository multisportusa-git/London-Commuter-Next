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

    public init() {}

    public static var directory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Rides", isDirectory: true)
    }

    public var build: String { Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?" }

    public func open(name: String) -> String? {
        let dir = Self.directory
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
        let dir = Self.directory
        let live = open.map { dir.appendingPathComponent($0) }
        Self.pruneQueue.async {
            let outcome = RidesFolder(directory: dir).prune(protecting: live)
            if !outcome.removed.isEmpty || !outcome.failed.isEmpty {
                LCLog.router.info("rides prune removed \(outcome.removed.count) failed \(outcome.failed.count) left \(outcome.remainingBytes) B")
            }
        }
    }

    /// Every ride file on the phone, newest first.
    public static func allRides() -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.filter { $0.pathExtension == "jsonl" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }
}

/// Continuous, best-accuracy GPS for a tracker on screen (v4 `TripLocationTracker`'s Core Location half).
@MainActor
public final class TripLocationDriver: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private weak var model: ContinuousLocation?
    /// The screen asked for fixes and hasn't stopped (Change 120): the authorisation callback must not start GPS on its own.
    private var wanted = false

    /// A model for one screen, with its driver attached (the driver lives as long as the model).
    public static func make(now: @escaping @MainActor () -> Date) -> ContinuousLocation {
        let model = ContinuousLocation(now: now)
        let driver = TripLocationDriver(model: model)
        model.attach(.init(start: { driver.start() }, stop: { driver.stop() }))
        return model
    }

    private init(model: ContinuousLocation) {
        self.model = model
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = 5
        manager.activityType = .otherNavigation
    }

    func start() {
        wanted = true
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways: manager.startUpdatingLocation()
        default: break
        }
    }

    func stop() {
        wanted = false
        manager.stopUpdatingLocation()
    }

    nonisolated public func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated {
            let status = manager.authorizationStatus
            // A switch, not `==`: `.authorizedWhenInUse` may be matched but not compared on macOS (the package's test host).
            let allowed: Bool
            switch status {
            case .authorizedWhenInUse, .authorizedAlways: allowed = true
            default: allowed = false
            }
            model?.authorizationChanged(allowed || status == .notDetermined)
            guard wanted, allowed else { return }
            manager.startUpdatingLocation()
        }
    }

    nonisolated public func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        MainActor.assumeIsolated { model?.received(locations.map(LocationFix.init)) }
    }

    nonisolated public func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        MainActor.assumeIsolated { model?.failed() }
    }
}
