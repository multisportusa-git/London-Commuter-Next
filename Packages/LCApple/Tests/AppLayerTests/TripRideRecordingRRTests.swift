@testable import Device
@testable import Domain
import CoreLocation
@testable import Application
@testable import Presentation
@testable import LookFeature
@testable import Composition
import Foundation
import Testing
import TestSupport

// RR (JB 13 Nov, F1 of the 12 Nov Elizabeth line ride): a ride tracked by the trip session (Labs newTrip, the On board
// pill) left no file in Documents/Rides, because only the legacy tracker wrote one and it closes when a trip runs. The
// decision is `TripRideRecordingPolicy` (pure); the phone's locations reach it through `SystemLocationSource.onLocations`;
// the app target's `TripRideRecording` applies it to `RideRecorder` (source checks below: `swift test` does not compile
// the app target, the train's `app` build does).

private func appSource(_ name: String) throws -> String {
    return try SourceTree.read(name)
}

private func packageSource(_ path: String) throws -> String {
    try SourceTree.read((path as NSString).lastPathComponent)  // v4 named a path under the kit's Sources
}

private func location(_ lat: Double, _ lon: Double, at seconds: TimeInterval = 0) -> LocationFix {
    LocationFix(coordinate: Coordinate(latitude: lat, longitude: lon), altitude: 0, horizontalAccuracy: 5,
               verticalAccuracy: -1, course: -1, speed: -1, timestamp: Date(timeIntervalSince1970: 1_800_000_000 + seconds))
}

@Suite("RR: the policy that records a trip's ride")
struct TripRideRecordingPolicyRRTests {
    @Test func autoStartOnStartsWhenTheTripStarts() {
        var policy = TripRideRecordingPolicy()
        #expect(policy.tripChanged(id: "trip-1", autoStart: true) == .start)
        #expect(policy.recording)
    }

    @Test func autoStartOffStartsNothingButAManualTapDoes() {
        var policy = TripRideRecordingPolicy()
        #expect(policy.tripChanged(id: "trip-1", autoStart: false) == .none)
        #expect(!policy.recording)
        #expect(policy.manualStart() == .start)
        #expect(policy.recording)
        #expect(policy.manualStart() == .none, "a second tap opens no second file")
    }

    @Test func aManualTapWithNoTripIsLeftToTheLegacyTracker() {
        var policy = TripRideRecordingPolicy()
        #expect(policy.manualStart() == .none)
        #expect(!policy.recording)
    }

    @Test func theRiderStoppingItKeepsItStoppedForThatTrip() {
        var policy = TripRideRecordingPolicy()
        _ = policy.tripChanged(id: "trip-1", autoStart: true)
        #expect(policy.manualStop() == .stop)
        #expect(policy.stoppedByHand && !policy.recording)
        #expect(policy.tripChanged(id: "trip-1", autoStart: true) == .none, "the same trip seen again does not restart it")
        #expect(policy.manualStop() == .none, "nothing left to stop")
        #expect(policy.manualStart() == .start, "the rider may start it again by hand")
        #expect(!policy.stoppedByHand)
    }

    @Test func theTripEndingStopsItAndTheNextTripStartsFresh() {
        var policy = TripRideRecordingPolicy()
        _ = policy.tripChanged(id: "trip-1", autoStart: true)
        #expect(policy.tripChanged(id: nil, autoStart: true) == .stop)
        #expect(!policy.recording)
        #expect(policy.tripChanged(id: nil, autoStart: true) == .none, "ending twice stops once")
        _ = policy.tripChanged(id: "trip-2", autoStart: true)
        _ = policy.manualStop()
        _ = policy.tripChanged(id: nil, autoStart: true)
        #expect(policy.tripChanged(id: "trip-3", autoStart: true) == .start, "a hand stop belongs to its trip only")
    }

    @Test func aTripEndingWithNothingRecordingStopsNothing() {
        var policy = TripRideRecordingPolicy()
        _ = policy.tripChanged(id: "trip-1", autoStart: false)
        #expect(policy.tripChanged(id: nil, autoStart: false) == .none)
    }

    @Test func aTripStartedTwiceIsOneStart() {
        var policy = TripRideRecordingPolicy()
        #expect(policy.tripChanged(id: "trip-1", autoStart: true) == .start)
        #expect(policy.tripChanged(id: "trip-1", autoStart: true) == .none)
        #expect(policy.recording)
    }

    @Test func aRecordingAlreadyRunningWhenTheTripStartsIsAdoptedNotDoubled() {
        var auto = TripRideRecordingPolicy()
        #expect(auto.tripChanged(id: "trip-1", autoStart: true, recorderBusy: true) == .none, "no second file")
        #expect(auto.recording)
        #expect(auto.tripChanged(id: nil, autoStart: true) == .stop, "and it is closed when the trip ends")
        var manual = TripRideRecordingPolicy()
        #expect(manual.tripChanged(id: "trip-1", autoStart: false, recorderBusy: true) == .none)
        #expect(manual.tripChanged(id: nil, autoStart: false) == .stop, "a recording the legacy tracker left running is not left open")
    }

    @Test func aReplacedTripKeepsTheRecordingGoingAndForgetsTheHandStop() {
        var policy = TripRideRecordingPolicy()
        _ = policy.tripChanged(id: "trip-1", autoStart: true)
        #expect(policy.tripChanged(id: "trip-2", autoStart: true) == .none, "one continuous ride file")
        #expect(policy.recording)
        _ = policy.manualStop()
        #expect(policy.tripChanged(id: "trip-3", autoStart: true) == .start)
    }

    @Test func anAppRelaunchedMidTripStartsANewFile() {
        var policy = TripRideRecordingPolicy()
        #expect(policy.tripChanged(id: "resumed", autoStart: true) == .start, "the killed app's file was closed per line; this is a new one")
    }

    @Test func afterTheTripEndsNothingIsLeftToLogTo() {
        var policy = TripRideRecordingPolicy()
        _ = policy.tripChanged(id: "trip-1", autoStart: true)
        _ = policy.tripChanged(id: nil, autoStart: true)
        #expect(!policy.recording, "a fix that arrives after the stop is dropped, not written to a closed file")
    }

    @Test func theFileMetaNamesTheTripsLineAndSource() {
        let leg = TripPlanLeg(id: "leg-1", mode: .elizabethLine, line: LineRef(id: "elizabeth", name: "Elizabeth line"),
                              board: StopRef(id: "910GWLWWA", name: "Woolwich"), alight: nil, towards: "Paddington")
        let now = NowModel(tripID: "t", generatedAt: Date(), legIndex: 0, legCount: 1, leg: leg, phase: .onBoard,
                           instruction: TripLine(.fallback), freshness: TripFreshness(kind: .loading))
        let meta = TripRideRecordingPolicy.meta(for: now)
        #expect(meta["source"] == "tripSession")
        #expect(meta["line"] == "Elizabeth line")
        #expect(meta["mode"] == "elizabeth-line")
        #expect(meta["stationId"] == "910GWLWWA")
        #expect(meta["stationName"] == "Woolwich")
        #expect(meta["destination"] == "Paddington")
        #expect(TripRideRecordingPolicy.meta(for: nil) == ["source": "tripSession"], "no model: still labelled, file named ride")
    }
}

@Suite("RR: SystemLocationSource forwards every location")
@MainActor
struct SystemLocationSourceForwardingRRTests {
    @Test func everyLocationOfOneDeliveryIsForwardedInOrder() {
        let source = SystemLocationSource(manager: FakeManager(), tracksInBackground: false)
        var seen: [[LocationFix]] = []
        source.onLocations = { seen.append($0) }
        let batch = [location(51.49, 0.06, at: 0), location(51.491, 0.061, at: 1), location(51.492, 0.062, at: 2)]
        source.received(locations: batch)
        #expect(seen.count == 1)
        #expect(seen.first?.map(\.coordinate.latitude) == [51.49, 51.491, 51.492])
        #expect(source.latest?.coordinate.latitude == 51.492, "the trip still decides on the newest only")
    }

    @Test func withNoObserverTheTripBehavesAsBefore() {
        let source = SystemLocationSource(manager: FakeManager(), tracksInBackground: false)
        #expect(source.onLocations == nil)
        source.received(locations: [location(51.49, 0.06), location(51.5, 0.07, at: 1)])
        #expect(source.latest?.coordinate.latitude == 51.5)
    }

    @Test func anEmptyDeliveryCallsNobodyAndChangesNothing() {
        let source = SystemLocationSource(manager: FakeManager(), tracksInBackground: false)
        var calls = 0
        source.onLocations = { _ in calls += 1 }
        source.received(locations: [])
        #expect(calls == 0)
        #expect(source.latest == nil)
    }

    @Test func aRemovedObserverHearsNothingMore() {
        let source = SystemLocationSource(manager: FakeManager(), tracksInBackground: false)
        var calls = 0
        source.onLocations = { _ in calls += 1 }
        source.received(locations: [location(51.49, 0.06)])
        source.onLocations = nil
        source.received(locations: [location(51.5, 0.07, at: 1)])
        #expect(calls == 1)
    }

    @Test func deniedLocationDeliversNothingAndNothingBreaks() {
        let manager = FakeManager()
        manager.authorizationStatus = .denied
        let source = SystemLocationSource(manager: manager, tracksInBackground: false)
        var calls = 0
        source.onLocations = { _ in calls += 1 }
        source.start()
        source.failed(CLError(.denied))
        #expect(source.status == .denied)
        #expect(calls == 0, "no fixes: nothing is recorded, nothing crashes")
        source.stop()
    }

    @Test func theHookIsOutsideTheFixGate() {
        // A coarse, old fix is no evidence for the trip but is still a true record of where the phone was.
        let source = SystemLocationSource(manager: FakeManager(), tracksInBackground: false)
        var seen = 0
        source.onLocations = { seen += $0.count }
        let coarse = LocationFix(coordinate: Coordinate(latitude: 51.49, longitude: 0.06), altitude: 0, horizontalAccuracy: 500,
                                verticalAccuracy: -1, course: -1, speed: -1, timestamp: Date(timeIntervalSince1970: 1))
        source.received(locations: [coarse])
        #expect(seen == 1)
    }
}

@Suite("RR: the app target records a trip's ride (source checks)")
struct TripRideRecordingAppSourceRRTests {
    @Test func theRecordMenuItemIsNotDisabledWhileATripRuns() throws {
        let timeline = try appSource("LineTimelineView.swift")
        #expect(!timeline.contains(".disabled(tripRunning)"))
        // R-INT (10 Dec): v4's singleton read became the composition-set AppAmbient value (T6); same intent, new wiring.
        #expect(timeline.contains("AppAmbient.tripRecording.manualStart("), "the item starts the trip-owned recording")
        #expect(timeline.contains("AppAmbient.tripRecording.manualStop()"), "and Stop is the trip owner's while a trip runs")
    }

    @Test func theLegacyTrackerLeavesATripsRecordingAlone() throws {
        let timeline = try appSource("LineTimelineView.swift")
        let stop = try #require(timeline.range(of: "private func stopTracking() {"))
        let end = try #require(timeline.range(of: "fileprivate func recorderMenu", range: stop.upperBound..<timeline.endIndex))
        let body = String(timeline[stop.upperBound..<end.lowerBound])
        #expect(body.contains("tripLocation.stop()"), "its own GPS still stops")
        #expect(body.contains("if !tripRunning { recorder.stop() }"), "the recorder stops only when no trip holds it")
        let change = try #require(timeline.range(of: ".onChange(of: tripRunning)"))
        let tail = timeline[change.upperBound...].prefix(400)
        #expect(!tail.contains("recorder.stop()"))
    }

    @Test func theAppRoutesTheTripsLocationsToTheRecorder() throws {
        let app = try appSource("LondonCommuterApp.swift")
        #expect(app.contains("tripLocationsObserver"))
        // R-INT (10 Dec): v4's singleton read became the composition-set AppAmbient value (T6); same intent, new wiring.
        #expect(app.contains("AppAmbient.tripRecording.locations("))
        #expect(app.contains(".onChange(of: tripRoot.root.activeTripID"))
        #expect(app.contains("AppAmbient.tripRecording.tripChanged("))
        let recorder = try appSource("RideRecorder.swift")
        let owner = try #require(recorder.range(of: "final class TripRideRecording"))
        let body = String(recorder[owner.lowerBound...])
        #expect(body.contains("private let recorder: RideRecorder"), "the trip owner drives the recorder it is given")
        #expect(app.contains("AppAmbient.tripRecording = TripRideRecording(recorder: recorder)") && app.contains("AppAmbient.recorder = recorder"),
                "the same recorder the timeline uses (v4: RideRecorder.shared)")
        #expect(body.contains("logFix("), "every delivered location is a gps row, as the legacy tracker writes them")
        #expect(body.contains("TripRideRecordingPolicy"))
        #expect(body.contains("recorder.isRecording"), "nothing is written unless a file is open")
    }

    @Test func theServicesHandTheTripsGPSHookToTheApp() throws {
        let services = try packageSource("CommuterFeatures/AppServices.swift")
        #expect(services.contains("onLocations"))
        #expect(services.contains("tripLocationsObserver"))
        let source = try packageSource("CommuterFeatures/Trip/LocationSource.swift")
        #expect(source.contains("received(locations:"))
    }

    @Test func theTripRootNamesTheRunningTrip() throws {
        let root = try SourceTree.read("Application/Features/Root/TripRoot.swift")  // v4 CommuterFeatures/Root/TripRoot.swift: the state half
        let start = try #require(root.range(of: "public var activeTripID: String?"))
        #expect(root[start.upperBound...].prefix(200).contains("suppressesLegacyTracking"))
    }
}
