import Domain
import Foundation
import Observation

// T6 (v4 RideRecorder.swift, split): the ride recorder's rules and state live here; Device opens, writes and prunes the
// files (`RideFileSink`) and runs the continuous GPS (`ContinuousLocation.Driver`). v4's behaviour is unchanged: one JSON
// object per line, the same row types and fields, the same trip/legacy hand-over (`TripRideRecordingPolicy`).

/// Continuous, best-accuracy location while a tracker is on screen (v4 `TripLocationTracker`).
@Observable
@MainActor
public final class ContinuousLocation {
    /// What Device does for it.
    public struct Driver {
        public var start: @MainActor () -> Void
        public var stop: @MainActor () -> Void
        public init(start: @escaping @MainActor () -> Void, stop: @escaping @MainActor () -> Void) { self.start = start; self.stop = stop }
        public static var none: Driver { Driver(start: {}, stop: {}) }
    }
    public private(set) var location: LocationFix?
    /// False once location is denied, restricted or off (Change 160).
    public private(set) var isAuthorized = true
    public private(set) var activeSince: Date?
    public private(set) var lastFailure: Date?
    /// Called on every fix (the recorder listens here).
    public var onFix: ((LocationFix) -> Void)?
    private var inBackground = false
    private var driver: Driver = .none
    private let now: @MainActor () -> Date

    public init(now: @escaping @MainActor () -> Date) { self.now = now }
    public func attach(_ driver: Driver) { self.driver = driver }

    public func start() { activeSince = now(); driver.start() }
    public func stop() { driver.stop() }
    public func appWentToBackground() { inBackground = true }
    public func appBecameActive() {
        guard inBackground else { return }
        inBackground = false
        activeSince = now()
    }
    // the driver's side
    public func received(_ fixes: [LocationFix]) {
        for fix in fixes { onFix?(fix) }
        if let latest = fixes.last { location = latest }
    }
    public func authorizationChanged(_ authorized: Bool) { if authorized != isAuthorized { isAuthorized = authorized } }
    public func failed() { lastFailure = now() }
}

/// Device's ride files (Documents/Rides).
public protocol RideFileSink: AnyObject {
    /// Opens a new file for `name`; its name, or nil when it could not be opened.
    func open(name: String) -> String?
    func append(_ line: Data)
    func close()
    /// R280 (P12): keep the folder bounded; the open file is never touched.
    func prune(protecting open: String?)
    /// The build number for the `start` row.
    var build: String { get }
}

/// Writes one JSON object per line (v4 `RideRecorder`).
@Observable
@MainActor
public final class RideRecorder {
    public private(set) var isRecording = false
    public private(set) var lastFile: String?
    /// RR2: the open file belongs to a trip session.
    public internal(set) var heldByTrip = false
    private let sink: any RideFileSink
    private let store: any KeyValueStore
    private let now: @MainActor () -> Date
    private let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    public init(sink: any RideFileSink, store: any KeyValueStore, now: @escaping @MainActor () -> Date) {
        self.sink = sink; self.store = store; self.now = now
    }

    /// Q5 (JB 23 Oct): off by default.
    public var autoStart: Bool {
        get { store.object(forKey: "rideRecorder.auto") as? Bool ?? false }
        set { store.set(newValue, forKey: "rideRecorder.auto") }
    }

    public func start(meta: [String: Any]) {
        guard !isRecording else { return }
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyy-MM-dd_HHmmss"
        stamp.timeZone = Clock.london
        let line = (meta["line"] as? String ?? "ride").filter { $0.isLetter || $0.isNumber }
        lastFile = sink.open(name: "ride-\(stamp.string(from: now()))-\(line).jsonl")
        isRecording = lastFile != nil
        var info = meta
        info["build"] = sink.build
        log("start", info)
    }

    public func stop() {
        guard isRecording else { return }
        log("stop", [:])
        sink.close()
        isRecording = false
        prune()
    }

    public func prune() { sink.prune(protecting: isRecording ? lastFile : nil) }

    public func log(_ type: String, _ fields: [String: Any]) {
        guard isRecording else { return }
        var object = fields
        object["type"] = type
        object["t"] = iso.string(from: now())
        guard JSONSerialization.isValidJSONObject(object),
              var data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return }
        data.append(0x0A)
        sink.append(data)
    }

    public func logFix(_ fix: LocationFix) {
        log("gps", ["lat": fix.coordinate.latitude, "lon": fix.coordinate.longitude,
                    "acc": fix.horizontalAccuracy, "speed": fix.speed, "course": fix.course,
                    "fixTime": iso.string(from: fix.timestamp)])
    }

    public func logCalls(_ calls: [VehicleCall]) {
        log("calls", ["calls": calls.map { ["stopId": $0.stopId, "stopName": $0.stopName, "expectedAt": $0.expectedAt] }])
    }
}

/// RR (JB 13 Nov): the one owner of the recorder while a trip session runs (v4 `TripRideRecording`).
@MainActor
public final class TripRideRecording {
    private let recorder: RideRecorder
    private var policy = TripRideRecordingPolicy()
    private var handBack: (@MainActor () -> Void)?

    public init(recorder: RideRecorder) { self.recorder = recorder }

    public func tripChanged(id: String?, autoStart: Bool, meta: [String: String]) {
        apply(policy.tripChanged(id: id, autoStart: autoStart, recorderBusy: recorder.isRecording), meta: meta)
    }
    public func manualStart(meta: [String: String]) { apply(policy.manualStart(), meta: meta) }
    public func manualStop() { apply(policy.manualStop(), meta: [:]) }
    public func legacyRecordingRequested(handBack: @escaping @MainActor () -> Void) -> Bool {
        let startNow = policy.legacyRecordingRequested()
        self.handBack = startNow ? nil : handBack
        return startNow
    }
    public func legacyWithdrawn() {
        policy.legacyWithdrawn()
        handBack = nil
    }
    public func locations(_ fixes: [LocationFix]) {
        guard policy.recording, recorder.isRecording else { return }
        for fix in fixes { recorder.logFix(fix) }
    }
    private func apply(_ action: TripRideRecordingPolicy.Action, meta: [String: String]) {
        switch action {
        case .start:
            recorder.start(meta: meta)
            if !recorder.isRecording { policy.startFailed() }
        case .stop: recorder.stop()
        case .stopAndHandBack:
            recorder.stop()
            recorder.heldByTrip = false
            let request = handBack
            handBack = nil
            request?()
        case .none: break
        }
        recorder.heldByTrip = policy.recording && recorder.isRecording
    }
}
