import Foundation
import Testing
@testable import Domain

// Ledger R21 and R22 (robustness audit P1-4, P1-5): a departure whose time has passed is never "Due" or
// catchable, and a train that is late with no estimate keeps its last estimate and is neither "due" nor
// "too tight". Each test failed on the code before the fix.

nonisolated(unsafe) private let iso = ISO8601DateFormatter()
private let base = Date(timeIntervalSince1970: 1_791_590_100)
private func at(_ seconds: Double) -> String { iso.string(from: base.addingTimeInterval(seconds)) }

private func dep(in seconds: Double, scheduled: Double? = nil, status: String? = nil, mode: String = "national-rail",
                 id: String? = "RID-1", vehicle: String? = nil) -> Departure {
    Departure(line: "Southeastern", mode: mode, platform: "1", direction: "", destination: "Charlton",
              expectedAt: at(seconds), scheduledAt: at(scheduled ?? seconds), secondsToArrive: Int(seconds), operatorName: nil,
              status: status, vehicleId: vehicle, serviceId: id)
}

private func rows(_ d: [Departure], walk: WalkEstimate?, memory: ExpectedMemory = ExpectedMemory(), showAll: Bool = true) -> [LeaveBy.Row] {
    LeaveBy.rows(departures: d, plan: .empty, hasDestination: false, walk: walk, earliest: nil, showAll: showAll, now: base, memory: memory).rows
}

private let walks: [(String, WalkEstimate?)] = [
    ("no walk estimate", nil),
    ("a 10 minute walk", WalkEstimate(seconds: 600, metres: 700, routed: true)),
    ("at the stop", WalkEstimate(seconds: 20, metres: 20, routed: false, atStop: true)),
]

@Suite("A departure that has left (R21)")
struct HasLeftTests {
    @Test func theRuleIsOneNumber() {
        // The grace matches the at-the-stop rule: a train 60 s past its time may still be at the platform.
        #expect(!dep(in: 30).hasLeft(now: base))
        #expect(!dep(in: -60).hasLeft(now: base))
        #expect(!dep(in: -89).hasLeft(now: base))
        #expect(dep(in: -91).hasLeft(now: base))
        #expect(dep(in: -1500).hasLeft(now: base))
        #expect(!dep(in: -1500, status: "Cancelled").hasLeft(now: base), "a cancelled train did not leave")
        // A time that can't be read has not been shown to have left.
        let broken = Departure(line: "x", mode: "bus", platform: "", direction: "", destination: "y", expectedAt: "soon", scheduledAt: "soon",
                               secondsToArrive: 0, operatorName: nil, status: nil)
        #expect(!broken.hasLeft(now: base) && broken.timing(now: base) == .unknown)
    }

    @Test func aDepartedTrainIsNotCatchableWhateverTheWalk() {
        for (name, walk) in walks {
            let r = rows([dep(in: -300)], walk: walk)
            #expect(!r[0].isCatchable, "left 5 minutes ago, \(name)")
            #expect(r[0].timing.hasLeft)
            #expect(LeaveBy.best(in: r, requireRoute: false, hasDestination: false, plan: .empty) == nil, "nothing to aim for, \(name)")
        }
    }

    @Test func aBoardKeptFromAnOldFetchOffersOnlyWhatIsStillToCome() {
        // Underground or offline: the board is 25 minutes old. The 08:03 is long gone, the 08:31 is next.
        let old = [dep(in: -1500, id: "A"), dep(in: -1200, id: "B"), dep(in: 360, id: "C"), dep(in: 900, id: "D")]
        // With a 10 minute walk the train in 6 minutes is too tight, so the next one is the hero.
        for ((name, walk), expected) in zip(walks, ["C", "D", "C"]) {
            let r = rows(old, walk: walk, showAll: false)
            let hero = LeaveBy.best(in: r, requireRoute: false, hasDestination: false, plan: .empty)
            #expect(hero?.departure.serviceId == expected, "the hero is the next one that can be caught, \(name)")
            #expect(r.filter(\.isCatchable).allSatisfy { !$0.timing.hasLeft })
        }
    }

    @Test func countdownNeverClampsToDueForAGoneTrain() {
        #expect(dep(in: -300).timing(now: base) == .left(base.addingTimeInterval(-300)))
        #expect(dep(in: 20).timing(now: base) == .due(base.addingTimeInterval(20)))
        #expect(dep(in: -20).timing(now: base) == .due(base.addingTimeInterval(-20)))
        #expect(dep(in: -300).timing(now: base).countdownTarget == nil)
    }
}

@Suite("Delayed with no estimate (R22)")
struct DelayedWithoutEstimateTests {
    /// What the legacy /arrivals row looks like: no estimate, so the broker repeats the timetable time.
    private func delayedNoEstimate(passedBy seconds: Double = 180) -> Departure { dep(in: -seconds, status: "Delayed") }

    @Test func itIsCatchableAndNeverTooTight() {
        for (name, walk) in walks {
            let r = rows([delayedNoEstimate()], walk: walk)
            #expect(r[0].isCatchable, "a late train with no estimate is still coming, \(name)")
            if case .tooTight = r[0].reach { Issue.record("hidden as too tight, \(name)") }
            #expect(r[0].timing.isDelayedWithoutEstimate)
        }
    }

    @Test func itIsNotTrimmedAwayAsAMissedTrain() {
        let d = [delayedNoEstimate(passedBy: 600), dep(in: 900, id: "NEXT")]
        for (name, walk) in walks {
            let r = rows(d, walk: walk, showAll: false)
            #expect(r.contains { $0.timing.isDelayedWithoutEstimate }, "still listed, \(name)")
        }
    }

    @Test func itKeepsTheLastEstimateAndNeverFallsBackToTheTimetable() {
        let last = base.addingTimeInterval(-240)
        var memory = ExpectedMemory()
        // 09:17 was the last estimate Darwin gave; then it dropped to "Delayed".
        memory.note([dep(in: -240, scheduled: -600, status: "Delayed")], now: base)
        #expect(memory.lastExpected(for: dep(in: 0)) == last)
        memory.note([dep(in: -600, scheduled: -600, status: "Delayed")], now: base)
        #expect(memory.lastExpected(for: dep(in: 0)) == last, "the estimate survives the poll that lost it")
        let r = rows([dep(in: -600, scheduled: -600, status: "Delayed")], walk: nil, memory: memory)
        #expect(r[0].timing == .delayed(lastExpected: last))
        #expect(r[0].expected == last, "the row's time is the last estimate, not the timetable")
        #expect(r[0].isCatchable)
    }

    @Test func aRealEstimateIsCountedDownTo() {
        // Late by 4 minutes with an estimate 2 minutes out: an ordinary delayed train.
        let r = rows([dep(in: 120, scheduled: -120, status: "Delayed")], walk: nil)
        #expect(r[0].timing == .due(base.addingTimeInterval(120)))
        #expect(r[0].isCatchable)
    }

    @Test func memoryForgetsServicesThatLeftTheBoardAndIgnoresRowsWithNoKey() {
        var memory = ExpectedMemory()
        memory.note([dep(in: 300, id: "A"), dep(in: 400, id: "B"), dep(in: 500, id: nil)], now: base)
        #expect(memory.byKey.keys.sorted() == ["A", "B"])
        memory.note([dep(in: 400, id: "B")], now: base)
        #expect(memory.byKey.keys.sorted() == ["B"])
        // The timetable repeated on a Delayed row is not an estimate.
        memory.note([dep(in: -10, status: "Delayed", id: "B"), dep(in: 100, status: "Delayed", id: "C")], now: base)
        #expect(memory.byKey["B"] == base.addingTimeInterval(400) && memory.byKey["C"] == nil)
    }

    @Test func aTfLVehicleIsRememberedByLineAndVehicle() {
        var memory = ExpectedMemory()
        let bus = dep(in: 200, mode: "bus", id: nil, vehicle: "YX61DPF")
        memory.note([bus], now: base)
        #expect(memory.lastExpected(for: bus) == base.addingTimeInterval(200))
    }
}

@Suite("The legacy boards' countdown word (R21, R22)")
struct CountdownWordTests {
    @Test func theBoardStylesSayLeftAndDelayedNotDue() {
        #expect(dep(in: 5 * 60 + 20).countdownWord(now: base) == "5M")
        #expect(dep(in: 20).countdownWord(now: base) == "DUE")
        #expect(dep(in: -1500).countdownWord(now: base) == "LEFT", "the old clamp read DUE for ever")
        #expect(dep(in: -300, status: "Delayed").countdownWord(now: base) == "DELAYED", "not DUE: it is late, not here")
        #expect(dep(in: 600, status: "Cancelled").countdownWord(now: base) == "CANCELLED")
        #expect(dep(in: 5 * 60 + 20).countdownText(now: base) == "5 min")
        #expect(dep(in: -1500).countdownText(now: base) == "Left")
        #expect(dep(in: -300, status: "Delayed").countdownText(now: base) == "Delayed")
        #expect(dep(in: 20).countdownText(now: base) == "Due")
    }
}

@Suite("Legacy countdown words keep today's minute wording")
struct LegacyCountdownWordingTests {
    // Review of PR-A1, fix 4: the legacy screens get no new features, so seconds are the new board's alone
    // (BoardPrecisionTests). The safety words (LEFT, DELAYED, CANCELLED) stay.
    @Test func aBusUnderAMinuteIsDueOnTheLegacyBoards() {
        let bus = dep(in: 45, mode: "bus", id: nil, vehicle: "YX61DPF")
        #expect(bus.countdownText(now: base) == "Due" && bus.countdownWord(now: base) == "DUE")
        #expect(dep(in: 125, mode: "bus", id: nil, vehicle: "YX61DPF").countdownText(now: base) == "2 min")
        #expect(dep(in: 125, mode: "tube").countdownWord(now: base) == "2M")
    }
}

// Review of PR-A1, decision 3: a train is "Left" only when its time has passed AND no data fetched after that time
// still lists it. Rail times are whole minutes and Darwin often keeps "On time" until the departure is reported.
@Suite("Left needs the data to agree (R21)")
struct ListedAfterItsTimeTests {
    @Test func aFreshPollThatStillListsTheTrainDoesNotSayLeft() {
        let d = dep(in: -120)                                   // two minutes past its time
        #expect(d.timing(now: base, listedAt: base) == .due(base.addingTimeInterval(-120)))
        #expect(!d.hasLeft(now: base, listedAt: base.addingTimeInterval(-10)))
        #expect(d.countdownWord(now: base, listedAt: base) == "DUE")
    }

    @Test func aBoardFetchedBeforeTheTimeIsLeftOnceItHasPassed() {
        let d = dep(in: -120)
        #expect(d.timing(now: base, listedAt: base.addingTimeInterval(-300)) == .left(base.addingTimeInterval(-120)))
        #expect(d.timing(now: base) == .left(base.addingTimeInterval(-120)), "no fetch time known: as before")
    }

    @Test func anOldBoardStillTurnsIntoLeftEvenIfItWasFetchedJustAfterTheTime() {
        // Fetched at +1 min after the train's time, looked at 25 minutes later (offline): the listing is no evidence now.
        let d = dep(in: -1500)
        let fetchedAfterTime = base.addingTimeInterval(-1440)
        #expect(d.timing(now: base, listedAt: fetchedAfterTime) == .left(base.addingTimeInterval(-1500)))
    }

    @Test func leaveByKeepsAListedTrainCatchableOnlyByItsWalkRule() {
        let r = LeaveBy.rows(departures: [dep(in: -120)], plan: .empty, hasDestination: false, walk: nil, earliest: nil,
                             showAll: true, now: base, listedAt: base).rows
        #expect(r[0].isCatchable && !r[0].timing.hasLeft, "still listed by a fresh poll, no walk estimate")
        let stale = LeaveBy.rows(departures: [dep(in: -120)], plan: .empty, hasDestination: false, walk: nil, earliest: nil,
                                 showAll: true, now: base, listedAt: base.addingTimeInterval(-300)).rows
        #expect(!stale[0].isCatchable && stale[0].timing.hasLeft)
        // At the stop the existing rule still says a train 120 s past its time has gone.
        let atStop = WalkEstimate(seconds: 20, metres: 20, routed: false, atStop: true)
        let board = LeaveBy.rows(departures: [dep(in: -120)], plan: .empty, hasDestination: false, walk: atStop, earliest: nil,
                                 showAll: true, now: base, listedAt: base).rows
        #expect(!board[0].isCatchable)
    }
}

// Review of PR-A1, fix 6: one rule for "Delayed" everywhere.
@Suite("One Delayed rule")
struct DelayedStatusRuleTests {
    @Test func theRuleIsExactAndCaseInsensitive() {
        #expect(DepartureTiming.isDelayedStatus("Delayed") && DepartureTiming.isDelayedStatus("delayed") && DepartureTiming.isDelayedStatus(" DELAYED "))
        #expect(!DepartureTiming.isDelayedStatus("Not delayed") && !DepartureTiming.isDelayedStatus("On time"))
        #expect(!DepartureTiming.isDelayedStatus(nil) && !DepartureTiming.isDelayedStatus(""))
    }

    @Test func aDepartureAndABoardRowAgree() {
        #expect(dep(in: -300, status: "Not delayed").timing(now: base) == .left(base.addingTimeInterval(-300)),
                "\"Not delayed\" is not a delay with no estimate")
        #expect(dep(in: -300, status: "delayed").timing(now: base) == .delayed(lastExpected: nil))
    }
}
