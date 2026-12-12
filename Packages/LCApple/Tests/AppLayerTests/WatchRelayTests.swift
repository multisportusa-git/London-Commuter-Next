@testable import Domain
@testable import Application
@testable import Presentation
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// Change 185 (R17): the Watch relay on the main actor. What the Watch receives is pinned to what the app's
// `PhoneConnectivityManager` built before the move (its code on main f441d13): the same keys, the same values (JSON
// values from the same plain `JSONEncoder`), the same error texts; and every Watch message gets exactly one reply.

@MainActor
private final class Sent {
    var contexts: [[String: Any]] = []
    var canSend = true
}

@MainActor
private func relay(_ sent: Sent, station: Station = Station(id: "910GWOLWCHA", name: "Woolwich Arsenal"),
                   fetch: @escaping WatchRelay.Fetch = { _, _ in [] }) -> WatchRelay {
    WatchRelay(currentStation: station, fetch: fetch,
               link: WatchRelay.Link(canSend: { sent.canSend }, send: { sent.contexts.append($0) }),
               now: { Date(timeIntervalSince1970: 1_760_600_000) })
}

private let board = [
    Departure(line: "Southeastern", mode: "national-rail", platform: "1", direction: "", destination: "London Cannon Street",
              expectedAt: "2026-10-15T22:49:00+01:00", scheduledAt: "2026-10-15T22:46:00+01:00", secondsToArrive: 120,
              operatorName: "Southeastern", status: "Delayed"),
]

private let routes = [
    JourneyRoute(durationMinutes: 27, departureTime: "2026-10-15T22:49:00+01:00", arrivalTime: "2026-10-15T23:16:00+01:00",
                 legs: [JourneyLeg(label: "Walk", color: "#000", mode: "walking"),
                        JourneyLeg(label: "Southeastern", color: "#1E1E50", mode: "national-rail", lineName: "Southeastern"),
                        JourneyLeg(label: "Elizabeth line", color: "#6950A1", mode: "elizabeth-line")],
                 transferNote: "1 change · at Abbey Wood"),
]

/// What today's `tripPayload()` encoded for `routes` (prefix 3, walking left out, lineName else label, " › ").
private let expectedJourneys = [
    WatchJourneyPayload(departureTime: "2026-10-15T22:49:00+01:00", arrivalTime: "2026-10-15T23:16:00+01:00",
                        durationMinutes: 27, summary: "Southeastern › Elizabeth line", changes: "1 change · at Abbey Wood"),
]

private func data(_ value: Any?) -> Data? { value as? Data }

/// The same JSON value (objects, arrays, strings, numbers) as `expected`'s encoding. Not byte for byte: `JSONEncoder`
/// writes an object's keys in a different order on each encode (it did before the move too), and the Watch decodes them.
private func sameJSON<T: Encodable>(_ value: Any?, as expected: T) -> Bool {
    guard let got = data(value), let want = try? JSONEncoder().encode(expected),
          let a = try? JSONSerialization.jsonObject(with: got), let b = try? JSONSerialization.jsonObject(with: want)
    else { return false }
    return (a as AnyObject).isEqual(b)
}

private extension WatchRelay {
    /// The station a departures request is answered for (a Sendable value, so a caller off the main actor can read it).
    func answeredStationName() async -> String? { await handle(["request": "departures"])["stationName"] as? String }
}

@Suite("Watch relay (R17): same payloads, main actor, one reply", .endsAHang)
@MainActor
struct WatchRelayTests {
    // MARK: (a) Golden: the application context and the reply, key for key and value for value

    @Test func theApplicationContextIsTodaysShape() throws {
        let sent = Sent()
        let r = relay(sent)
        r.setTrip(label: "TO WORK", from: "Charlton", to: "Euston")
        r.setJourneys(routes)
        r.pushApplicationContext(departures: board, stationName: "Woolwich Arsenal")
        let context = try #require(sent.contexts.last)
        #expect(Set(context.keys) == ["departuresJSON", "stationName", "sentAt", "tripLabel", "tripFrom", "tripTo", "journeysJSON"])
        #expect(sameJSON(context["departuresJSON"], as: board))
        #expect(context["stationName"] as? String == "Woolwich Arsenal")
        #expect(context["sentAt"] as? Double == 1_760_600_000)
        #expect(context["tripLabel"] as? String == "TO WORK")
        #expect(context["tripFrom"] as? String == "Charlton")
        #expect(context["tripTo"] as? String == "Euston")
        #expect(sameJSON(context["journeysJSON"], as: expectedJourneys))
        // The Watch decodes these keys (WatchModels.swift `WatchJourney`).
        let decoded = try JSONSerialization.jsonObject(with: try #require(data(context["journeysJSON"]))) as? [[String: Any]]
        #expect(decoded?.first?["summary"] as? String == "Southeastern › Elizabeth line")
        #expect(Set(decoded?.first.map { Array($0.keys) } ?? []) == ["departureTime", "arrivalTime", "durationMinutes", "summary", "changes"])
    }

    @Test func withNoTripTheContextHasOnlyTheBoardAndAnEmptyJourneyList() throws {
        let sent = Sent()
        relay(sent).pushApplicationContext(departures: board, stationName: "Woolwich Arsenal")
        let context = try #require(sent.contexts.last)
        #expect(Set(context.keys) == ["departuresJSON", "stationName", "sentAt", "journeysJSON"])
        #expect(data(context["journeysJSON"]) == Data("[]".utf8))
    }

    @Test func theDeparturesReplyIsTodaysShape() async throws {
        let sent = Sent()
        let r = relay(sent, fetch: { _, _ in board })
        r.setTrip(label: "HOME", from: "Euston", to: "Charlton")
        let reply = await r.handle(["request": "departures"])
        #expect(Set(reply.keys) == ["departuresJSON", "stationName", "tripLabel", "tripFrom", "tripTo", "journeysJSON"])
        #expect(sameJSON(reply["departuresJSON"], as: board))
        #expect(reply["stationName"] as? String == "Woolwich Arsenal")
        #expect(reply["tripLabel"] as? String == "HOME")
    }

    @Test func anUnknownRequestIsTodaysError() async {
        let reply = await relay(Sent()).handle(["request": "weather"])
        #expect(reply.keys.sorted() == ["error"])
        #expect(reply["error"] as? String == "Unknown request")
        #expect((await relay(Sent()).handle([:]))["error"] as? String == "Unknown request")
    }

    @Test func aBrokerErrorIsItsOwnTextAnyOtherItsLocalizedDescription() async {
        let failing = relay(Sent(), fetch: { _, _ in throw WatchRelay.Failure("The broker is unreachable") })
        #expect((await failing.handle(["request": "departures"]))["error"] as? String == "The broker is unreachable")
        let other = URLError(.timedOut)
        let throwing = relay(Sent(), fetch: { _, _ in throw other })
        #expect((await throwing.handle(["request": "departures"]))["error"] as? String == other.localizedDescription)
    }

    // MARK: (b) Exactly one reply

    @Test func everyMessageGetsExactlyOneReply() async {
        let fetches: [WatchRelay.Fetch] = [{ _, _ in board }, { _, _ in throw WatchRelay.Failure("x") }]
        for fetch in fetches {
            let r = relay(Sent(), fetch: fetch)
            for message: [String: Any] in [["request": "departures"], ["request": "nope"], [:]] {
                var replies = 0
                await r.respond(to: message) { _ in replies += 1 }
                #expect(replies == 1)
            }
        }
    }

    @Test func aCancelledRequestStillGetsOneReply() async {
        let r = relay(Sent(), fetch: { _, _ in
            await Gate().wait()   // never opened: only the cancellation ends it
            try Task.checkCancellation()
            return board
        })
        let counter = Sent()          // reused as a main-actor box
        let task = Task { @MainActor in
            await r.respond(to: ["request": "departures"]) { counter.contexts.append($0) }
        }
        task.cancel()
        await task.value
        #expect(counter.contexts.count == 1)
        #expect(counter.contexts.first?["error"] != nil, "a cancelled fetch must still answer the Watch")
    }

    // MARK: State on the main actor

    @Test func aRequestFromAnotherTaskReadsTheStationSetOnTheMainActor() async {
        let r = relay(Sent(), fetch: { id, modes in
            [Departure(line: id, mode: modes ?? "all", platform: "", direction: "", destination: "", expectedAt: "",
                       scheduledAt: "", secondsToArrive: 0, operatorName: nil, status: nil)]
        })
        r.currentStation = Station(id: "910GCRLN", name: "Charlton")
        r.enabledModesQueryParam = "national-rail"
        // A request arriving off the main actor (WatchConnectivity's queue) has to hop to read the state.
        let name = await Task.detached { await r.answeredStationName() }.value
        #expect(name == "Charlton")
    }

    // MARK: When it pushes

    @Test func aTripOrJourneyChangeRepushesOnlyWhenItChanged() {
        let sent = Sent()
        let r = relay(sent)
        r.setTrip(label: "TO WORK", from: "A", to: "B")
        #expect(sent.contexts.isEmpty, "nothing to re-send before the first board")
        r.pushApplicationContext(departures: board, stationName: "Woolwich Arsenal")
        #expect(sent.contexts.count == 1)
        r.setTrip(label: "TO WORK", from: "A", to: "B")
        r.setJourneys([])
        #expect(sent.contexts.count == 1, "the same trip and no journeys re-sent nothing")
        r.setTrip(label: "HOME", from: "B", to: "A")
        r.setJourneys(routes)
        r.setJourneys(routes)
        #expect(sent.contexts.count == 3)
    }

    @Test func aBoardHeldWhileTheWatchIsAwayIsSentOnActivation() {
        let sent = Sent()
        sent.canSend = false
        let r = relay(sent)
        r.pushApplicationContext(departures: board, stationName: "Woolwich Arsenal")
        #expect(sent.contexts.isEmpty)
        sent.canSend = true
        r.resendLast()                                    // activation / Watch state / reachability
        #expect(sent.contexts.count == 1)
        #expect(sent.contexts.first?["stationName"] as? String == "Woolwich Arsenal")
    }
}
