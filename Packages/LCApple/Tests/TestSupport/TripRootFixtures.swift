@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
import CoreLocation
import Foundation
import Observation
import SwiftUI

// Shared by the unit and snapshot tests (moved verbatim from TripRootTests.swift and TripAlightStopTests.swift, B3 / Change 233).

/// A session the tests script: records what it is asked, and shows whatever the test sets.
@MainActor
@Observable
final class ScriptedTripSession: TripSessionProviding {
    var current: NowModel?
    private(set) var sent: [TripIntent] = []
    private(set) var started: [TripStartRequest] = []
    private(set) var resumeCalls = 0
    private(set) var replans: [JourneyRoute] = []

    init(_ current: NowModel? = nil) { self.current = current }

    func start(_ request: TripStartRequest) {
        started.append(request)
        current = TripFixtures.make(request.alreadyOnBoard ? .onBoard : .atStop)
    }

    func send(_ intent: TripIntent) { sent.append(intent) }
    func replan(with route: JourneyRoute) -> Bool { replans.append(route); return true }
    func resumeIfNeeded() async { resumeCalls += 1 }
    private(set) var endCalls = 0
    func end() { endCalls += 1; current = nil }
}

@MainActor
final class FlagBox {
    var on: Bool
    init(_ on: Bool) { self.on = on }
}

/// The calls TfL gives, changed by the test as the bus goes.
final class CallsBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _calls: [VehicleCall] = []
    var calls: [VehicleCall] {
        get { lock.withLock { _calls } }
        set { lock.withLock { _calls = newValue } }
    }
}

