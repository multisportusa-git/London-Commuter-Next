@testable import Domain
@testable import Application
@testable import Presentation
@testable import LookFeature
@testable import Composition
import Foundation
import Testing
import TestSupport

// L0 phase 3, lane D. R176: a board re-sent later (a trip change, an activation) got a new `sentAt`, so an old board
// looked fresh on the Watch. R186: the live board pushed to the Watch carried no data age, so a board already stale at the
// fetch looked as fresh as the fetch. The Watch counts its freshness from `sentAt`: it is the data's own time.

@MainActor
private final class Clock { var t = Date(timeIntervalSince1970: 1_760_600_000) }

@MainActor
private final class Link2 {
    var contexts: [[String: Any]] = []
}

private let board = [
    Departure(line: "Southeastern", mode: "national-rail", platform: "1", direction: "", destination: "London Cannon Street",
              expectedAt: "2026-10-15T22:49:00+01:00", scheduledAt: "2026-10-15T22:46:00+01:00", secondsToArrive: 120,
              operatorName: "Southeastern", status: "Delayed"),
]

@MainActor
private func relay(_ link: Link2, _ clock: Clock) -> WatchRelay {
    WatchRelay(currentStation: Station(id: "910GWOLWCHA", name: "Woolwich Arsenal"), fetch: { _, _ in [] },
               link: WatchRelay.Link(canSend: { true }, send: { link.contexts.append($0) }), now: { clock.t })
}

private func sentAt(_ context: [String: Any]?) -> Double? { context?["sentAt"] as? Double }

@Suite("The Watch is told the board's own age (R176, R186)")
@MainActor
struct WatchFreshnessR176R186Tests {
    /// F1 (R186): a board whose data is 3 minutes old is sent as 3 minutes old.
    @Test func theDataTimeIsTheContextTime() {
        let clock = Clock(), link = Link2()
        let r = relay(link, clock)
        let asOf = clock.t.addingTimeInterval(-180)
        r.pushApplicationContext(departures: board, stationName: "Woolwich Arsenal", dataAsOf: asOf)
        #expect(sentAt(link.contexts.last) == asOf.timeIntervalSince1970)
    }

    /// F2 (R176): re-sent later (a trip change), it keeps the time of the data, not the time of the re-send.
    @Test func aResendKeepsTheOriginalDataTime() {
        let clock = Clock(), link = Link2()
        let r = relay(link, clock)
        let asOf = clock.t.addingTimeInterval(-20)
        r.pushApplicationContext(departures: board, stationName: "Woolwich Arsenal", dataAsOf: asOf)
        clock.t = clock.t.addingTimeInterval(600)
        r.setTrip(label: "TO WORK", from: "Charlton", to: "Euston")
        #expect(link.contexts.count == 2)
        #expect(sentAt(link.contexts.last) == asOf.timeIntervalSince1970, "a 10 minute old board was re-sent as new")
    }

    /// F3: no data time given (the legacy board): the push time, as before.
    @Test func withNoDataTimeItIsThePushTime() {
        let clock = Clock(), link = Link2()
        let r = relay(link, clock)
        r.pushApplicationContext(departures: board, stationName: "Woolwich Arsenal")
        #expect(sentAt(link.contexts.last) == clock.t.timeIntervalSince1970)
    }

    /// F6 (R176, nil path): a board pushed with no data time (the legacy board) and re-sent 10 minutes later keeps the
    /// time of the first push; it is never stamped with the time of the re-send.
    @Test func aResendOfABoardWithNoDataTimeKeepsTheFirstPushTime() {
        let clock = Clock(), link = Link2()
        let r = relay(link, clock)
        let first = clock.t.timeIntervalSince1970
        r.pushApplicationContext(departures: board, stationName: "Woolwich Arsenal")
        clock.t = clock.t.addingTimeInterval(600)
        r.setTrip(label: "TO WORK", from: "Charlton", to: "Euston")
        #expect(link.contexts.count == 2)
        #expect(sentAt(link.contexts.last) == first, "a 10 minute old legacy board was re-sent as new")
    }

    /// F4: a data time in the future (a fast broker clock) is never newer than the push.
    @Test func aDataTimeAfterNowIsNow() {
        let clock = Clock(), link = Link2()
        let r = relay(link, clock)
        r.pushApplicationContext(departures: board, stationName: "Woolwich Arsenal", dataAsOf: clock.t.addingTimeInterval(500))
        #expect(sentAt(link.contexts.last) == clock.t.timeIntervalSince1970)
    }

    /// The app target is not compiled by `swift test`: the wiring is checked in the source.
    @Test func theLiveBoardPassesItsDataTime() throws {
        let content = try SourceTree.read("ContentView.swift")
        #expect(content.contains("dataAsOf: data.dataAsOf"), "R186: the live board is pushed with its data time")
        let phone = try SourceTree.read("PhoneConnectivityManager.swift")
        #expect(phone.contains("dataAsOf: dataAsOf"), "and the manager hands it on")
    }
}
