// R-INT (10 Dec): v4 CommuterCoreTests' device tests (files, logs, diagnostics, CLLocation), parked by T3 in
// LCCore/Device_moved/Tests where no target compiled them; carried here onto the Device layer they test.
// moved from EngineTests (reads the process and wall clock: Device)
import Foundation
import Testing
@testable import Domain
@testable import Device
import Application

@Suite("Engine: the running process (Device)")
struct EngineRunningProcessTests {

    @Test func runningProcess() {
        #expect(DebugLaunch.string(.qaBoardId) == nil && !DebugLaunch.has(.qaJourney))
        #expect(DebugLaunch.int(.qaStage) == nil && DebugLaunch.double(.qaBoardLon) == nil && !DebugLaunch.bool(.qaPlanned))
        #expect(DebugLaunch.storeOverride("commute.work") == nil && DebugLaunch.processNow == nil)  // R-INT: the port names the static `processNow`
        #expect(abs(Clock.live.now().timeIntervalSinceNow) < 5)
    }
}
