import Domain
import Foundation

// RR (JB 13 Nov, F1 of the 12 Nov Elizabeth line ride): while a trip session runs, the ride is recorded to
// Documents/Rides when "Record tracked rides automatically" is on. Three layers:
//   device       `SystemLocationSource.onLocations` (every location the phone delivers);
//   application  this type (when to start and stop; no I/O);
//   app target   `TripRideRecording` applies it to `RideRecorder`.
// Nothing here touches TripSession or TripEngine: the trip's decisions are unchanged.

/// When a trip's ride recording starts and stops. One value per app; the app feeds it the running trip's id (nil: none) and
/// does what each `Action` says.
public struct TripRideRecordingPolicy: Equatable, Sendable {
    public enum Action: Equatable, Sendable { case start, stop, none }

    /// The running trip, nil when none.
    public private(set) var tripID: String?
    /// A recording this policy owns is open (started by it, or adopted), so locations are written and the trip's end closes it.
    public private(set) var recording = false

    public init() {}

    /// The running trip changed: `id` is the trip now running, nil when none. Seeing the same id again changes nothing.
    /// `autoStart` is "Record tracked rides automatically". `recorderBusy`: a file is already open; it is adopted, never
    /// doubled, and closed when the trip ends.
    public mutating func tripChanged(id: String?, autoStart: Bool, recorderBusy: Bool = false) -> Action {
        guard id != tripID else { return .none }
        let before = tripID
        tripID = id
        guard id != nil else {
            guard recording else { return .none }
            recording = false
            return .stop
        }
        // A new trip replacing a running one carries the one ride file on.
        if before != nil, recording { return .none }
        if recorderBusy { recording = true; return .none }
        guard autoStart else { return .none }
        recording = true
        return .start
    }

    /// The recorder could not open the file a `.start` asked for: nothing is open.
    public mutating func startFailed() { recording = false }

    /// The first lines of the ride file: the trip's leg, in v4's keys, plus where it came from.
    /// No model: still labelled (the file is then named "ride").
    public static func meta(for now: NowModel?) -> [String: String] {
        var meta = ["source": "tripSession"]
        guard let leg = now?.leg else { return meta }
        if let name = leg.line?.name, !name.isEmpty { meta["line"] = name }
        meta["mode"] = leg.mode.rawValue
        meta["stationId"] = leg.board.id
        meta["stationName"] = leg.board.name
        if let towards = leg.towards, !towards.isEmpty { meta["destination"] = towards }
        if let departure = leg.plannedDeparture, departure.isFiniteInstant {
            meta["expectedAt"] = ISO8601DateFormatter().string(from: departure)
        }
        return meta
    }
}
