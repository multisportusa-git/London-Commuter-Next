import Foundation
import Testing
@testable import Domain

// Change 264 (K9 tooling): `-qaTripPhase <planned|walking|atStop|boarding|onBoard|alighting|interchange|arrived>` opens
// the new trip screen in that phase from a fixture (DEBUG), so the at-stop "I'm on" prompt and the stop-detail panel can
// be checked on JB's phone from home. Read without case, spaces trimmed; anything else is ignored (never a crash).

@Suite("DebugLaunch -qaTripPhase (Change 264)")
struct DebugLaunchQATripPhaseTests {
    private func launch(_ value: String) -> DebugLaunch { DebugLaunch(arguments: ["app", "-qaTripPhase", value]) }

    @Test func theNameIsInTheCatalogue() {
        #expect(DebugLaunch.Name(rawValue: "qaTripPhase") == .qaTripPhase)
    }

    @Test func everyValueParsesToItsLegPhase() {
        let expected: [String: LegPhase] = [
            "planned": .planned, "walking": .walking, "atStop": .atStop, "boarding": .boarding, "onBoard": .onBoard,
            "alighting": .approaching, "interchange": .interchange, "arrived": .arrived,
        ]
        for (value, phase) in expected {
            #expect(launch(value).qaTripPhase?.legPhase == phase, "\(value)")
        }
        #expect(Set(QATripPhase.allCases.map(\.legPhase)) == Set(expected.values))
    }

    @Test func valuesAreReadWithoutCaseAndTrimmed() {
        #expect(launch("ATSTOP").qaTripPhase == .atStop)
        #expect(launch(" onboard ").qaTripPhase == .onBoard)
        #expect(launch("approaching").qaTripPhase == .alighting, "the engine's own word works too")
    }

    @Test func anInvalidOrMissingValueIsIgnored() {
        #expect(launch("sideways").qaTripPhase == nil)
        #expect(launch("").qaTripPhase == nil)
        #expect(DebugLaunch(arguments: ["app", "-qaTripPhase"]).qaTripPhase == nil)
        #expect(DebugLaunch(arguments: ["app"]).qaTripPhase == nil)
        #expect(launch("ended").qaTripPhase == nil, "a finished phase has no screen to check")
    }

    @Test func itIsAQASessionSoItsWritesGoToScratch() {
        #expect(launch("atStop").isQASession)
    }
}
