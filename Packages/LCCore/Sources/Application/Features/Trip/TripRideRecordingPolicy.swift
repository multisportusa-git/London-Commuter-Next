import Domain
import Foundation

// RR (JB 13 Nov, F1 of the 12 Nov Elizabeth line ride): while a trip session runs, the ride is recorded to
// Documents/Rides exactly as the legacy tracker records it (same RideRecorder file, same gps rows), when "Record tracked
// rides automatically" is on or the rider taps "Record this ride". Three layers:
//   device       `SystemLocationSource.onLocations` (every location the phone delivers);
//   application  this type (when to start and stop; no I/O);
//   app target   `TripRideRecording` applies it to `RideRecorder`.
// Nothing here touches TripSession or TripEngine: the trip's decisions are unchanged.

/// When a trip's ride recording starts and stops. One value per app; the app feeds it the running trip's id (nil: none) and
/// the rider's taps, and does what each `Action` says. It remembers a hand stop for the trip it was made on only.
public struct TripRideRecordingPolicy: Equatable, Sendable {
    /// `stopAndHandBack`: close the trip's file, then run the legacy tracker's waiting request (RR2) so it opens its own.
    public enum Action: Equatable, Sendable { case start, stop, stopAndHandBack, none }

    /// The running trip, nil when none.
    public private(set) var tripID: String?
    /// A recording this policy owns is open (started by it, or adopted), so locations are written and the trip's end closes it.
    public private(set) var recording = false
    /// The rider stopped it by hand during this trip: automatic start does not bring it back.
    public private(set) var stoppedByHand = false
    /// RR2: the legacy tracker asked to record (auto on, screen open, not stopped by hand) while this policy's file was
    /// still open. It is not let into the trip's file; it is started when the trip's file closes.
    public private(set) var legacyWaiting = false

    public init() {}

    /// The running trip changed: `id` is the trip now running, nil when none. Seeing the same id again changes nothing.
    /// `autoStart` is "Record tracked rides automatically". `recorderBusy`: a file is already open (the legacy tracker
    /// opened it before the trip took over); it is adopted, never doubled, and closed when the trip ends.
    public mutating func tripChanged(id: String?, autoStart: Bool, recorderBusy: Bool = false) -> Action {
        guard id != tripID else { return .none }
        let before = tripID
        tripID = id
        stoppedByHand = false
        let handBack = legacyWaiting
        legacyWaiting = false
        guard id != nil else {
            // The trip ended (or the flag went off): close what this policy holds, and hand the ride back to a legacy
            // tracker that asked for it meanwhile (whichever of the two change handlers ran first).
            guard recording else { return .none }
            recording = false
            return handBack ? .stopAndHandBack : .stop
        }
        // A new trip replacing a running one carries the one ride file on; a hand stop belonged to the old trip.
        if before != nil, recording { return .none }
        if recorderBusy { recording = true; return .none }
        guard autoStart else { return .none }
        recording = true
        return .start
    }

    /// The rider tapped "Record this ride" while a trip runs. With no trip the legacy tracker handles the tap.
    public mutating func manualStart() -> Action {
        guard tripID != nil, !recording else { return .none }
        recording = true
        stoppedByHand = false
        return .start
    }

    /// The rider tapped "Stop recording this ride": stopped, and stays so for this trip.
    public mutating func manualStop() -> Action {
        guard recording else { return .none }
        recording = false
        stoppedByHand = true
        return .stop
    }

    /// The legacy tracker wants to record. True: nothing of this policy's is open, start now. False: the trip's file is
    /// still open (the tracker's change handler ran before the trip's end reached this policy), so the request waits and is
    /// answered by `.stopAndHandBack` when that file closes; it never writes into the trip's file.
    public mutating func legacyRecordingRequested() -> Bool {
        guard recording else { return true }
        legacyWaiting = true
        return false
    }

    /// The legacy tracker's screen closed (or a trip took it over): its waiting request is gone.
    public mutating func legacyWithdrawn() { legacyWaiting = false }

    /// The recorder could not open the file a `.start` asked for: nothing is open, so a later tap can start it.
    public mutating func startFailed() { recording = false }

    /// The first lines of the ride file: the trip's leg, in the keys the legacy tracker writes, plus where it came from.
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
