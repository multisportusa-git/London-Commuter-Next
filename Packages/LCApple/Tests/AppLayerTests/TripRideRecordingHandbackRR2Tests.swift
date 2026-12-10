@testable import Application
@testable import Presentation
@testable import LookFeature
@testable import Composition
import Foundation
import Testing
import TestSupport

// RR2 (JB 13 Nov, the independent review of PR #609): a trip ends while a Line timeline is open. Two onChange handlers fire
// on the same change in an undefined order: the timeline's `.onChange(of: tripRunning)` (legacy tracker takes the ride back:
// `startTracking()`, `startRecording()` when "Record tracked rides automatically" is on) and the app's
// `.onChange(of: tripRoot.activeTripID)` (`TripRideRecording.tripChanged(nil)`, which closes the trip's file). View first,
// `RideRecorder.start` is a no-op (the trip's file is still open), the view logs its sequence into the trip's file and the app
// then closes it: the open timeline is left NOT recording although auto-record is on.
// The hand-back must not depend on the order: the policy now answers the tracker's request ("start now" or "wait, the trip's
// file is still open") and the trip's end answers a waiting request with `.stopAndHandBack`.
// `swift test` does not compile the app target, so the real `RideRecorder`,
// `TripRideRecording` and `LineTimelineView` are mirrored by small models below (the same calls in the same order as the app
// code, which the source checks at the end pin); the decisions under test are `TripRideRecordingPolicy`'s, the real type.

private func appSource(_ name: String) throws -> String {
    return try SourceTree.read(name)
}

/// `RideRecorder`: one open file at a time; `start` is a no-op while a file is open; a file that cannot be opened stays closed.
private final class RecorderModel {
    var files: [[String]] = []
    var openIndex: Int?
    var cannotOpen = false
    var heldByTrip = false
    var isRecording: Bool { openIndex != nil }

    /// A file by index; an index that is not there is an empty file, never a trap.
    func file(_ index: Int) -> [String] { files.indices.contains(index) ? files[index] : [] }

    func start(_ owner: String) {
        guard !isRecording, !cannotOpen else { return }
        files.append(["start:\(owner)"])
        openIndex = files.count - 1
    }

    func stop() {
        guard let index = openIndex else { return }
        files[index].append("stop")
        openIndex = nil
    }

    func log(_ row: String) {
        guard let index = openIndex else { return }
        files[index].append(row)
    }
}

/// `TripRideRecording` (app target): applies the policy's actions to the recorder.
private final class TripOwnerModel {
    var policy = TripRideRecordingPolicy()
    let recorder: RecorderModel
    var handBack: (() -> Void)?
    init(recorder: RecorderModel) { self.recorder = recorder }

    func tripChanged(_ id: String?, autoStart: Bool) {
        apply(policy.tripChanged(id: id, autoStart: autoStart, recorderBusy: recorder.isRecording))
    }
    func manualStart() { apply(policy.manualStart()) }
    func manualStop() { apply(policy.manualStop()) }

    func legacyRecordingRequested(handBack: @escaping () -> Void) -> Bool {
        let startNow = policy.legacyRecordingRequested()
        self.handBack = startNow ? nil : handBack
        return startNow
    }
    func legacyWithdrawn() {
        policy.legacyWithdrawn()
        handBack = nil
    }

    private func apply(_ action: TripRideRecordingPolicy.Action) {
        switch action {
        case .start:
            recorder.start("trip")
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

/// `LineTimelineView`: the legacy tracker's recording calls.
private final class LegacyViewModel {
    let recorder: RecorderModel
    let owner: TripOwnerModel
    var visible = true
    var stoppedByHand = false
    init(recorder: RecorderModel, owner: TripOwnerModel) { self.recorder = recorder; self.owner = owner }

    /// `startTracking()`.
    func startTracking(autoStart: Bool) {
        if autoStart, !stoppedByHand, owner.legacyRecordingRequested(handBack: { [self] in startRecording() }) {
            startRecording()
        }
    }

    /// `stopTracking()` (`tripRunning`: the trip session still runs).
    func stopTracking(tripRunning: Bool) {
        if !tripRunning { recorder.stop() }
        owner.legacyWithdrawn()
    }

    func startRecording() {
        recorder.start("legacy")
        stoppedByHand = false
        recorder.log("legacy-sequence")
    }

    /// `tripLocation.onFix`: a fix the legacy view's own GPS delivers.
    func fix() {
        if recorder.isRecording, !recorder.heldByTrip { recorder.log("legacy-gps") }
    }
}

private final class Ride {
    let recorder: RecorderModel
    let owner: TripOwnerModel
    let view: LegacyViewModel
    init() {
        let recorder = RecorderModel()
        self.recorder = recorder
        owner = TripOwnerModel(recorder: recorder)
        view = LegacyViewModel(recorder: recorder, owner: owner)
    }
}

@Suite("RR2: a trip ends with a timeline open, the hand-back to the legacy tracker")
struct TripHandbackRR2Tests {
    /// The trip is recording (auto on, timeline open under it, legacy GPS and recording already handed over).
    private func tripRecording(autoStart: Bool = true) -> Ride {
        let ride = Ride()
        ride.owner.tripChanged("trip-1", autoStart: autoStart)
        return ride
    }

    @Test func viewFirstOrderOpensANewLegacyFileAndLeavesTheTripFileClean() {
        let ride = tripRecording()
        // The view's handler runs first ...
        ride.view.startTracking(autoStart: true)
        // ... then the app's.
        ride.owner.tripChanged(nil, autoStart: true)
        ride.view.fix()
        #expect(ride.recorder.files.count == 2, "a new legacy file is open")
        #expect(ride.recorder.openIndex == 1)
        #expect(ride.recorder.file(1).contains("legacy-sequence") && ride.recorder.file(1).contains("legacy-gps"),
                "the view's sequence and fixes reach the new file")
        #expect(!ride.recorder.file(0).contains { $0.hasPrefix("legacy") }, "the trip's file holds nothing from the legacy view")
        #expect(ride.recorder.file(0).last == "stop", "and it is closed")
    }

    @Test func appFirstOrderOpensANewLegacyFileAndLeavesTheTripFileClean() {
        let ride = tripRecording()
        ride.owner.tripChanged(nil, autoStart: true)
        ride.view.startTracking(autoStart: true)
        ride.view.fix()
        #expect(ride.recorder.files.count == 2)
        #expect(ride.recorder.openIndex == 1)
        #expect(ride.recorder.file(1).contains("legacy-sequence") && ride.recorder.file(1).contains("legacy-gps"))
        #expect(!ride.recorder.file(0).contains { $0.hasPrefix("legacy") })
        #expect(ride.recorder.file(0).last == "stop")
    }

    @Test func theRiderStoppingItByHandIsNotRestartedInEitherOrder() {
        for viewFirst in [true, false] {
            let ride = tripRecording()
            ride.owner.manualStop()
            ride.view.stoppedByHand = true
            if viewFirst { ride.view.startTracking(autoStart: true) }
            ride.owner.tripChanged(nil, autoStart: true)
            if !viewFirst { ride.view.startTracking(autoStart: true) }
            #expect(ride.recorder.files.count == 1, "no new file (viewFirst \(viewFirst))")
            #expect(!ride.recorder.isRecording)
        }
    }

    @Test func autoOffIsNotRestartedInEitherOrder() {
        for viewFirst in [true, false] {
            let ride = Ride()
            ride.owner.tripChanged("trip-1", autoStart: false)
            ride.owner.manualStart()
            if viewFirst { ride.view.startTracking(autoStart: false) }
            ride.owner.tripChanged(nil, autoStart: false)
            if !viewFirst { ride.view.startTracking(autoStart: false) }
            #expect(ride.recorder.files.count == 1, "no new file (viewFirst \(viewFirst))")
            #expect(!ride.recorder.isRecording)
        }
    }

    @Test func aTimelineThatClosedBeforeTheTripEndedIsNotRestarted() {
        let ride = tripRecording()
        ride.view.startTracking(autoStart: true)          // asked, then the rider left the screen
        ride.view.stopTracking(tripRunning: false)
        ride.owner.tripChanged(nil, autoStart: true)
        #expect(ride.recorder.files.count == 1, "no new file")
        #expect(!ride.recorder.isRecording)
        #expect(!ride.recorder.file(0).contains { $0.hasPrefix("legacy") }, "and nothing of the closed view is in the trip's file")
    }

    @Test func aFileThatCannotBeOpenedDoesNotBlockALaterManualTap() {
        let ride = Ride()
        ride.recorder.cannotOpen = true
        ride.owner.tripChanged("trip-1", autoStart: true)
        #expect(!ride.recorder.isRecording)
        ride.recorder.cannotOpen = false
        ride.owner.manualStart()
        #expect(ride.recorder.isRecording, "\"Record this ride\" works after the failed automatic start")
        #expect(ride.recorder.files.last?.first == "start:trip")
        #expect(ride.recorder.files.count == 1, "one file, opened by the tap")
    }
}

@Suite("RR2: TripRideRecordingPolicy, the legacy tracker's request and a failed start")
struct TripRideRecordingPolicyRR2Tests {
    private func recordingTrip(autoStart: Bool = true) -> TripRideRecordingPolicy {
        var policy = TripRideRecordingPolicy()
        _ = policy.tripChanged(id: "trip-1", autoStart: autoStart)
        return policy
    }

    @Test func aRequestWhileTheTripHoldsTheFileWaitsAndTheTripsEndHandsBack() {
        var policy = recordingTrip()
        #expect(policy.legacyRecordingRequested() == false, "never into the trip's file")
        #expect(policy.legacyWaiting)
        #expect(policy.tripChanged(id: nil, autoStart: true) == .stopAndHandBack)
        #expect(!policy.legacyWaiting && !policy.recording)
    }

    @Test func aRequestWithNothingOpenStartsNow() {
        var idle = TripRideRecordingPolicy()
        #expect(idle.legacyRecordingRequested() == true)
        var stopped = recordingTrip()
        #expect(stopped.manualStop() == .stop)
        #expect(stopped.legacyRecordingRequested() == true)
        #expect(!stopped.legacyWaiting)
    }

    @Test func aWithdrawnRequestIsNotHandedBack() {
        var policy = recordingTrip()
        _ = policy.legacyRecordingRequested()
        policy.legacyWithdrawn()
        #expect(policy.tripChanged(id: nil, autoStart: true) == .stop)
    }

    @Test func noRequestLeavesTheEndAsItWas() {
        var policy = recordingTrip()
        #expect(policy.tripChanged(id: nil, autoStart: true) == .stop)
    }

    @Test func aRequestIsNotCarriedIntoTheNextTrip() {
        var policy = recordingTrip()
        _ = policy.legacyRecordingRequested()
        #expect(policy.tripChanged(id: "trip-2", autoStart: true) == .none, "the one ride file carries on")
        #expect(!policy.legacyWaiting)
        #expect(policy.tripChanged(id: nil, autoStart: true) == .stop)
    }

    @Test func aFailedStartLeavesTheNextTapFree() {
        var policy = TripRideRecordingPolicy()
        #expect(policy.tripChanged(id: "trip-1", autoStart: true) == .start)
        #expect(policy.manualStart() == .none, "believed to record: the tap does nothing")
        policy.startFailed()
        #expect(!policy.recording)
        #expect(policy.manualStart() == .start, "\"Record this ride\" works after the failed start")
    }
}

@Suite("RR2: the app target hands the ride back (source checks)")
struct TripHandbackAppSourceRR2Tests {
    @Test func theTimelineAsksTheTripOwnerBeforeItRecords() throws {
        let timeline = try appSource("LineTimelineView.swift")
        let start = try #require(timeline.range(of: "private func startTracking() {"))
        let end = try #require(timeline.range(of: "private func stopTracking() {", range: start.upperBound..<timeline.endIndex))
        let body = String(timeline[start.upperBound..<end.lowerBound])
        // R-INT (10 Dec): v4's singleton read became the composition-set AppAmbient value (T6); same intent, new wiring.
        #expect(body.contains("AppAmbient.tripRecording.legacyRecordingRequested("), "the legacy tracker asks, never starts blind")
        #expect(body.contains("handBack:"), "and leaves the app a callback for when the trip's file closes")
        #expect(!body.contains("if RideRecorder.autoStart && !recorderStoppedByHand { startRecording() }"))
        #expect(body.contains("AppAmbient.recorder.heldByTrip"), "its own fixes never go into a trip's file")
        let stop = try #require(timeline.range(of: "private func stopTracking() {"))
        let tail = String(timeline[stop.upperBound...].prefix(500))
        #expect(tail.contains("AppAmbient.tripRecording.legacyWithdrawn()"), "a screen that closes withdraws its request")
        let scene = try appSource("LondonCommuterScene.swift")
        #expect(scene.contains("AppAmbient.recorder = recorder") && scene.contains("AppAmbient.tripRecording = TripRideRecording(recorder: recorder)"),
                "one recorder: the timeline's and the trip owner's")
    }

    @Test func theTripOwnerHandsBackAfterItClosesTheFile() throws {
        let recorder = try appSource("RideRecorder.swift")
        let owner = try #require(recorder.range(of: "final class TripRideRecording"))
        let body = String(recorder[owner.lowerBound...])
        #expect(body.contains(".stopAndHandBack"))
        let stopAt = try #require(body.range(of: "case .stopAndHandBack"))
        let slice = String(body[stopAt.upperBound...].prefix(400))
        let stopCall = try #require(slice.range(of: "recorder.stop()"))
        let handBack = try #require(slice.range(of: "handBack"))
        #expect(stopCall.lowerBound < handBack.lowerBound, "the trip's file is closed before the legacy tracker starts its own")
        #expect(body.contains("policy.startFailed()"), "a file that cannot be opened does not leave the policy believing it records")
    }

    @Test func theRecorderNamesWhoHoldsTheFile() throws {
        let recorder = try appSource("RideRecorder.swift")
        #expect(recorder.contains("var heldByTrip"))
    }
}
