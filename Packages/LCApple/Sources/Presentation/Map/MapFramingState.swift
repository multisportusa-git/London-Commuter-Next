import Application
import Foundation

// Extracted from ChassisMapHost.Coordinator so the framing rules can be tested on the Mac without UIKit.
// Tracks whether the camera has been fitted to the current leg, resetting when the leg changes so a
// reused host does not keep a stale camera from the previous trip.

struct MapFramingState {
    private(set) var framed = false
    private var tripID: String?
    private var legID: String?

    /// Returns true when the camera region should be applied (call `setRegion`).
    /// Before layout (hasBounds=false): returns true to displace any stale MapKit camera, but
    /// framed stays false so the call is retried once bounds are valid.
    /// After layout (hasBounds=true): returns true and marks framed=true.
    /// On a trip or leg change: resets framed so the new leg always gets its own initial frame.
    /// tripID is required because leg IDs are positional ("leg-1") and repeat across trips.
    mutating func apply(tripID: String, legID: String, hasRegion: Bool, hasBounds: Bool) -> Bool {
        if self.tripID != tripID || self.legID != legID {
            framed = false
            self.tripID = tripID
            self.legID = legID
        }
        guard !framed, hasRegion else { return false }
        if hasBounds { framed = true }
        return true
    }

    /// Re-centre: applies the region when both region and bounds are ready (overrides `framed`).
    /// Also resets framed on a trip or leg change so a post-layout apply fires after the re-centre.
    mutating func recentre(tripID: String, legID: String, hasRegion: Bool, hasBounds: Bool) -> Bool {
        if self.tripID != tripID || self.legID != legID {
            framed = false
        }
        self.tripID = tripID
        self.legID = legID
        guard hasRegion, hasBounds else { return false }
        framed = true
        return true
    }
}
