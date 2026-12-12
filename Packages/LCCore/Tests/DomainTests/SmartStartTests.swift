import Foundation
import Testing
@testable import Domain

// Q5 review 2: a smart journey start asks only at a stop, while the rider is stationary, not on board or tracking, not
// locked, with a good fix, and not more than once per stop in 30 minutes. It never starts a journey by itself.

private func departure(_ line: String, _ direction: String, destination: String = "", seconds: Int) -> Departure {
    Departure(line: line, mode: "tube", platform: "", direction: direction, destination: destination,
              expectedAt: "2026-10-23T08:00:00Z", scheduledAt: "2026-10-23T08:00:00Z", secondsToArrive: seconds,
              operatorName: nil, status: nil)
}

private let board = [
    departure("Victoria", "Northbound", destination: "Brixton", seconds: 300),
    departure("Victoria", "Northbound", destination: "Brixton", seconds: 120),
    departure("Victoria", "Southbound", destination: "Walthamstow", seconds: 60),
    departure("Jubilee", "Eastbound", seconds: 500),
]

@Suite("Q5 smart journey start")
struct SmartStartTests {
    @Test func nowPicksTheNextOnTheLineAndDirection() {
        #expect(SmartStart.pick(board, line: "Victoria", direction: "Brixton", minutes: 0)?.secondsToArrive == 120)
    }

    @Test func windowPicksFirstInsideIt() {
        #expect(SmartStart.pick(board, line: "Victoria", direction: "Brixton", minutes: 2)?.secondsToArrive == 120)
        #expect(SmartStart.pick(board, line: "Victoria", direction: "Brixton", minutes: 1) == nil)
    }

    @Test func wrongDirectionOrLineIsNil() {
        #expect(SmartStart.pick(board, line: "Victoria", direction: "Eastbound", minutes: 0) == nil)
        #expect(SmartStart.pick(board, line: "Central", direction: "Brixton", minutes: 0) == nil)
    }

    @Test func emptyListIsNilForEveryChoice() {
        #expect(SmartStart.pick([], line: "Victoria", direction: "Brixton", minutes: 0) == nil)
        #expect(SmartStart.pick([], line: "Victoria", direction: "Brixton", minutes: 60) == nil)
    }

    @Test func directionNameUsesDestinationWhenThereIsOne() {
        #expect(SmartStart.directionName(departure("Victoria", "Northbound", destination: "Brixton", seconds: 0)) == "Brixton")
        #expect(SmartStart.directionName(departure("Jubilee", "Eastbound", seconds: 0)) == "Eastbound")
    }

    @Test func checkRunsOnlyWhenEverythingAllows() {
        #expect(SmartStart.mayCheck(enabled: true, locked: false, onBoard: false, sheetOpen: false,
                                    horizontalAccuracy: 20, speed: 0, secondsSinceCheck: 60))
    }

    @Test func checkStopsOnBoardLockedDisabledOrOpen() {
        #expect(!SmartStart.mayCheck(enabled: false, locked: false, onBoard: false, sheetOpen: false, horizontalAccuracy: 20, speed: 0, secondsSinceCheck: 60))
        #expect(!SmartStart.mayCheck(enabled: true, locked: true, onBoard: false, sheetOpen: false, horizontalAccuracy: 20, speed: 0, secondsSinceCheck: 60))
        #expect(!SmartStart.mayCheck(enabled: true, locked: false, onBoard: true, sheetOpen: false, horizontalAccuracy: 20, speed: 0, secondsSinceCheck: 60))
        #expect(!SmartStart.mayCheck(enabled: true, locked: false, onBoard: false, sheetOpen: true, horizontalAccuracy: 20, speed: 0, secondsSinceCheck: 60))
    }

    @Test func checkStopsWhileMovingOrSpeedUnknown() {
        #expect(!SmartStart.mayCheck(enabled: true, locked: false, onBoard: false, sheetOpen: false, horizontalAccuracy: 20, speed: 8, secondsSinceCheck: 60))
        #expect(!SmartStart.mayCheck(enabled: true, locked: false, onBoard: false, sheetOpen: false, horizontalAccuracy: 20, speed: -1, secondsSinceCheck: 60))
    }

    @Test func checkNeedsGoodFixAndGap() {
        #expect(!SmartStart.mayCheck(enabled: true, locked: false, onBoard: false, sheetOpen: false, horizontalAccuracy: 150, speed: 0, secondsSinceCheck: 60))
        #expect(!SmartStart.mayCheck(enabled: true, locked: false, onBoard: false, sheetOpen: false, horizontalAccuracy: -1, speed: 0, secondsSinceCheck: 60))
        #expect(!SmartStart.mayCheck(enabled: true, locked: false, onBoard: false, sheetOpen: false, horizontalAccuracy: 20, speed: 0, secondsSinceCheck: 10))
    }

    @Test func askingAtAStopWaitsThirtyMinutes() {
        let now = Date(timeIntervalSince1970: 1_791_590_100)
        #expect(SmartStart.mayAsk(lastAsked: nil, now: now))
        #expect(!SmartStart.mayAsk(lastAsked: now.addingTimeInterval(-600), now: now))
        #expect(SmartStart.mayAsk(lastAsked: now.addingTimeInterval(-31 * 60), now: now))
    }
}
