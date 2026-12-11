import Domain
import Foundation
import Observation

// T6 (v4 RideRecorder.swift, split): the ride recorder's rules and state live here; Device opens, writes and prunes the
// files (`RideFileSink`). One JSON object per line, v4's row types and fields; a trip session's ride is recorded when
// "Record tracked rides automatically" is on (`TripRideRecordingPolicy`).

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
    private let sink: any RideFileSink
    private let store: any KeyValueStore
    private let now: @MainActor () -> Date
    private let iso = Clock.iso8601(fraction: true)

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
        let stamp = Clock.formatter("yyyy-MM-dd_HHmmss", locale: "en_US_POSIX")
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
}

/// RR (JB 13 Nov): the one owner of the recorder while a trip session runs (v4 `TripRideRecording`).
@MainActor
public final class TripRideRecording {
    private let recorder: RideRecorder
    private var policy = TripRideRecordingPolicy()
    public init(recorder: RideRecorder) { self.recorder = recorder }

    /// A trip started or ended (`id` nil); `now`: its screen model, for the file's first lines. Recorded only when the
    /// rider switched "Record tracked rides automatically" on (`RideRecorder.autoStart`).
    public func tripChanged(id: String?, now: NowModel?) {
        apply(policy.tripChanged(id: id, autoStart: recorder.autoStart, recorderBusy: recorder.isRecording),
              meta: TripRideRecordingPolicy.meta(for: now))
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
        case .none: break
        }
    }
}
