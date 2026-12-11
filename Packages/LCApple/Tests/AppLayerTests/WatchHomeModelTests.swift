@testable import Application
@testable import Domain
import Foundation
import Testing

// Review m7: the Watch app had no test. The rules of v4's WatchConnectivityClient as `WatchHomeModel` holds them, driven
// by the phone's real sender (`WatchRelay`), each context carried through a property list as WatchConnectivity carries it.

let watchT0 = Date(timeIntervalSince1970: 1_791_788_400)  // 2026-10-12T07:00:00Z, 08:00 in London

func watchISO(_ minutes: Double) -> String { Clock.iso8601().string(from: watchT0.addingTimeInterval(minutes * 60)) }

func watchDeparture(_ destination: String, inMinutes minutes: Double, status: String? = nil, line: String = "Southeastern") -> Departure {
    Departure(line: line, mode: "national-rail", platform: "1", direction: "", destination: destination,
              expectedAt: watchISO(minutes), scheduledAt: watchISO(minutes), secondsToArrive: Int(max(0, minutes * 60)),
              operatorName: "Southeastern", status: status)
}

/// The phone: the real `WatchRelay`, whose sent contexts are kept as the Watch receives them.
@MainActor
final class WatchPhone {
    private(set) var delivered: [[String: Any]] = []
    private(set) var relay: WatchRelay!
    var now = watchT0
    var board: Result<[Departure], WatchRelay.Failure> = .success([])

    init() {
        relay = WatchRelay(currentStation: Station(id: "910GCHRLTN", name: "Charlton"),
                           fetch: { [weak self] _, _ in try await self?.answer() ?? [] },
                           link: .init(canSend: { true }, send: { [weak self] in self?.delivered.append(try Self.overTheWire($0)) }),
                           now: { [weak self] in self?.now ?? watchT0 })
    }

    private func answer() throws -> [Departure] { try board.get() }

    /// WatchConnectivity carries property lists only: anything else throws here, as `updateApplicationContext` does.
    static func overTheWire(_ context: [String: Any]) throws -> [String: Any] {
        let data = try PropertyListSerialization.data(fromPropertyList: context, format: .binary, options: 0)
        return try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    func push(_ departures: [Departure], dataAsOf: Date? = nil) throws -> [String: Any] {
        relay.pushApplicationContext(departures: departures, stationName: "Charlton", dataAsOf: dataAsOf)
        return try #require(delivered.last)
    }
}

/// The Watch: the real model on recorded ports.
@MainActor
final class WatchRig {
    var now = watchT0
    var activated = true
    var reachable = true
    var waiting: [String: Any] = [:]
    private(set) var cached: [WatchSnapshot] = []
    private(set) var published: [ComplicationSnapshot] = []
    private(set) var sent: [[String: Any]] = []
    var reply: (@MainActor ([String: Any]) -> Void)?
    var failure: (@MainActor (any Error) -> Void)?
    private(set) var model: WatchHomeModel!

    init(cache: WatchSnapshot? = nil) {
        model = WatchHomeModel(ports: WatchPorts(
            link: .init(isActivated: { self.activated }, isReachable: { self.reachable }, receivedContext: { self.waiting },
                        send: { self.sent.append($0); self.reply = $1; self.failure = $2 }),
            loadCache: { cache }, saveCache: { self.cached.append($0) }, publishComplication: { self.published.append($0) },
            now: { self.now }))
    }
}

@MainActor
@Suite("Watch home: the phone's data, its age, and a refresh")
struct WatchHomeModelTests {
    let phone = WatchPhone()

    @Test func aPushedBoardIsShownCachedAndHandedToTheComplication() throws {
        let rig = WatchRig()
        #expect(rig.model.snapshot.hasNothing)
        phone.relay.setTrip(label: "TO WORK", from: "Charlton", to: "Euston")
        rig.now = watchT0.addingTimeInterval(30)
        rig.model.applyContext(try phone.push([watchDeparture("Luton", inMinutes: 12), watchDeparture("Cannon Street", inMinutes: 5)],
                                              dataAsOf: watchT0.addingTimeInterval(-60)))
        let snapshot = rig.model.snapshot
        #expect(snapshot.stationName == "Charlton")
        #expect([snapshot.tripLabel, snapshot.tripFrom, snapshot.tripTo] == ["TO WORK", "Charlton", "Euston"])
        #expect(snapshot.sentAt == watchT0.addingTimeInterval(-60), "the age is the data's, not the delivery's")
        #expect(rig.model.board.map(\.departure.destination) == ["Cannon Street", "Luton"], "soonest first")
        #expect(rig.model.board.first?.timeText == "08:05")
        #expect(rig.cached.map(\.stationName) == ["Charlton"] && rig.cached.first?.departures.count == 2)
        let face = try #require(rig.published.first)
        #expect(rig.published.count == 1 && face.stationName == "Charlton")
        #expect(face.items.map(\.destination) == ["Cannon Street", "Luton"])
        #expect(face.dataAsOf == watchT0.addingTimeInterval(-60) && face.savedAt == rig.now)
    }

    @Test func dataTurnsStaleAfterTwentyMinutesAndItsRowsStay() throws {
        let rig = WatchRig()
        #expect(!rig.model.isStale, "nothing to be stale")
        rig.model.applyContext(try phone.push([watchDeparture("Luton", inMinutes: 40)]))
        rig.now = watchT0.addingTimeInterval(20 * 60)
        #expect(!rig.model.isStale)
        rig.now += 1
        #expect(rig.model.isStale)
        #expect(rig.model.board.count == 1, "kept, with its age")
    }

    /// v4's rule, pinned as it is: the last context delivered is the one shown, whatever its `sentAt` (the phone re-sends
    /// the same board with the same time when only the trip changed, so "not newer" cannot mean "ignore"). What must hold
    /// is that an older one never looks new.
    @Test func anOlderContextDeliveredLateKeepsItsOwnAge() throws {
        let rig = WatchRig()
        let older = try phone.push([watchDeparture("Older", inMinutes: 50)], dataAsOf: watchT0.addingTimeInterval(-25 * 60))
        let newer = try phone.push([watchDeparture("Newer", inMinutes: 50)], dataAsOf: watchT0)
        rig.model.applyContext(newer)
        #expect(!rig.model.isStale)
        rig.model.applyContext(older)
        #expect(rig.model.snapshot.departures.map(\.destination) == ["Older"])
        #expect(rig.model.snapshot.sentAt == watchT0.addingTimeInterval(-25 * 60))
        #expect(rig.model.isStale)
        #expect(rig.published.last?.dataAsOf == watchT0.addingTimeInterval(-25 * 60), "the face says the same age")
    }

    @Test func aTripChangeReSendsTheSameBoardAndTheWatchTakesIt() throws {
        let rig = WatchRig()
        rig.model.applyContext(try phone.push([watchDeparture("Luton", inMinutes: 12)], dataAsOf: watchT0))
        phone.now = watchT0.addingTimeInterval(300)
        phone.relay.setTrip(label: "HOME", from: "Euston", to: "Charlton")
        rig.model.applyContext(try #require(phone.delivered.last))
        #expect(phone.delivered.count == 2)
        #expect(rig.model.snapshot.tripLabel == "HOME" && rig.model.snapshot.sentAt == watchT0)
        phone.relay.setTrip(label: nil, from: nil, to: nil)
        rig.model.applyContext(try #require(phone.delivered.last))
        #expect(rig.model.snapshot.tripLabel == nil && rig.model.snapshot.tripFrom == nil && rig.model.snapshot.tripTo == nil)
    }

    @Test func anEmptyBoardClearsTheRowsAndTheFace() throws {
        let rig = WatchRig()
        rig.model.applyContext(try phone.push([watchDeparture("Luton", inMinutes: 12)]))
        rig.model.applyContext(try phone.push([]))
        #expect(rig.model.board.isEmpty && !rig.model.snapshot.hasNothing && !rig.model.isStale)
        #expect(WatchBoard.emptyBoardText(cached: rig.model.snapshot.departures.count, dataAsOf: rig.model.snapshot.sentAt)
            == "No trains from here right now")
        #expect(rig.published.last?.items.isEmpty == true, "the face keeps no older train")
    }

    @Test func aContextWithNoTimeHasAnUnknownAgeAndAnUnreadableOneChangesNothing() throws {
        let rig = WatchRig()
        var context = try phone.push([watchDeparture("Luton", inMinutes: 12)])
        context["sentAt"] = nil
        rig.model.applyContext(context)
        #expect(rig.model.snapshot.sentAt == nil && rig.model.isStale)
        for bad in [[:], ["departuresJSON": "text"], ["departuresJSON": Data("{".utf8), "stationName": "X"]] as [[String: Any]] {
            rig.model.applyContext(bad)
        }
        #expect(rig.model.snapshot.stationName == "Charlton" && rig.cached.count == 1 && rig.published.count == 1)
    }

    @Test func theCacheOpensTheAppAndPastJourneysDropAfterTwoMinutes() {
        func journey(_ minutes: Double) -> WatchJourneyPayload {
            WatchJourneyPayload(departureTime: watchISO(minutes), arrivalTime: watchISO(minutes + 20), durationMinutes: 20, summary: "", changes: "")
        }
        let rig = WatchRig(cache: WatchSnapshot(stationName: "Euston", journeys: [journey(-2.1), journey(-2), journey(3)], sentAt: watchT0))
        #expect(rig.model.snapshot.stationName == "Euston")
        #expect(rig.model.journeys.map(\.departureTime) == [watchISO(-2), watchISO(3)])
        #expect(rig.cached.isEmpty && rig.published.isEmpty, "opening writes nothing")
    }

    // MARK: Refresh

    @Test func aRefreshAsksThePhoneAndShowsItsReplyAsOfNow() async throws {
        let rig = WatchRig()
        rig.model.refresh()
        #expect(rig.model.isLoading && rig.model.errorMessage == nil && rig.sent.count == 1)
        rig.model.applyContext(try phone.push([watchDeparture("Pushed", inMinutes: 9)]))
        #expect(rig.model.isLoading, "a push midway does not end the refresh")
        phone.board = .success([watchDeparture("Asked", inMinutes: 9)])
        let reply = try WatchPhone.overTheWire(await phone.relay.handle(try #require(rig.sent.first)))
        rig.now = watchT0.addingTimeInterval(2)
        rig.reply?(reply)
        #expect(!rig.model.isLoading && rig.model.errorMessage == nil)
        #expect(rig.model.board.map(\.departure.destination) == ["Asked"])
        #expect(rig.model.snapshot.sentAt == watchT0.addingTimeInterval(2), "a reply is dated by its receipt")
    }

    @Test func aRefreshThatFailsSaysSoAndKeepsTheBoard() async throws {
        let rig = WatchRig()
        phone.board = .failure(.init("Trains unavailable"))
        rig.model.applyContext(try phone.push([watchDeparture("Luton", inMinutes: 12)]))
        rig.model.refresh()
        rig.reply?(try WatchPhone.overTheWire(await phone.relay.handle(try #require(rig.sent.last))))
        #expect(rig.model.errorMessage == "Trains unavailable" && rig.model.board.count == 1 && !rig.model.isLoading)
        rig.model.refresh()
        rig.reply?([:])
        #expect(rig.model.errorMessage == "No data")
        rig.model.refresh()
        rig.failure?(TimedOut())
        #expect(rig.model.errorMessage == nil && !rig.model.isLoading, "a lost link is no error while there is a board")
        let empty = WatchRig()
        empty.model.refresh()
        empty.failure?(TimedOut())
        #expect(empty.model.errorMessage == "Timed out" && !empty.model.isLoading, "the link's error, worded by the model, not the adapter")
    }

    @Test func withoutThePhoneARefreshUsesWhatWaitsAndErrsOnlyWithNothingToShow() throws {
        let rig = WatchRig()
        rig.activated = false
        rig.model.refresh()
        #expect(rig.model.errorMessage == "Not connected to iPhone")
        rig.activated = true
        rig.reachable = false
        rig.model.refresh()
        #expect(rig.model.errorMessage == "Open London Commuter on your iPhone")
        rig.waiting = try phone.push([watchDeparture("Luton", inMinutes: 12)])
        rig.model.refresh()
        #expect(rig.model.errorMessage == nil && rig.model.board.count == 1 && rig.sent.isEmpty && !rig.model.isLoading)
        rig.activated = false
        rig.model.refresh()
        #expect(rig.model.errorMessage == nil)
    }
}

// MARK: The wire

/// Every key the phone sends, with its type, is one the Watch reads, and the other way round: taking a key away from the
/// phone's own context, or giving it another type, changes what the Watch holds.
@MainActor
@Suite("Watch wire: the phone's context keys and types are the Watch's")
struct WatchWireContractTests {
    /// What the Watch holds after one context, over a board it had before (so "not read" shows as the old value).
    private func held(_ context: [String: Any]) -> [String: String] {
        let before = WatchSnapshot(departures: [], stationName: "Before", tripLabel: "b", tripFrom: "b", tripTo: "b", journeys: [], sentAt: .distantPast)
        let rig = WatchRig(cache: before)
        rig.model.applyContext(context)
        let s = rig.model.snapshot
        return ["departuresJSON": s.departures.map(\.destination).joined(), "stationName": s.stationName, "tripLabel": s.tripLabel ?? "nil",
                "tripFrom": s.tripFrom ?? "nil", "tripTo": s.tripTo ?? "nil", "journeysJSON": s.journeys.map(\.summary).joined(),
                "sentAt": s.sentAt.map { "\($0.timeIntervalSince1970)" } ?? "nil"]
    }

    private func fullContext() throws -> [String: Any] {
        let phone = WatchPhone()
        phone.relay.setTrip(label: "TO WORK", from: "Charlton", to: "Euston")
        phone.relay.setJourneys([JourneyRoute(durationMinutes: 27, departureTime: watchISO(5), arrivalTime: watchISO(32),
                                              legs: [JourneyLeg(label: "Southeastern", color: "#1E1E50", mode: "national-rail")], transferNote: "")])
        return try phone.push([watchDeparture("Luton", inMinutes: 12)])
    }

    @Test func theWholeContextArrives() throws {
        let context = try fullContext()
        #expect(held(context) == ["departuresJSON": "Luton", "stationName": "Charlton", "tripLabel": "TO WORK", "tripFrom": "Charlton",
                                  "tripTo": "Euston", "journeysJSON": "Southeastern", "sentAt": "\(watchT0.timeIntervalSince1970)"])
        #expect(Set(context.keys) == Set(held(context).keys), "a key one side has and the other does not")
    }

    @Test func eachKeyIsReadUnderItsNameAndItsType() throws {
        let context = try fullContext()
        let whole = held(context)
        for key in context.keys {
            var without = context
            without[key] = nil
            #expect(held(without)[key] != whole[key], "\(key) is sent but not read")
            var other = context
            other[key] = ["another type"]
            #expect(held(other)[key] != whole[key], "\(key) is read whatever its type")
        }
    }

    /// A reply carries the same keys as a push, less `sentAt` (the Watch dates it), and an error reply the one error key.
    @Test func aReplyHasThePushsKeysWithoutItsTime() async throws {
        let phone = WatchPhone()
        phone.relay.setTrip(label: "TO WORK", from: "Charlton", to: "Euston")
        let rig = WatchRig()
        rig.model.refresh()
        let request = try #require(rig.sent.first)
        let reply = try WatchPhone.overTheWire(await phone.relay.handle(request))
        #expect(Set(reply.keys) == Set(try fullContext().keys).subtracting(["sentAt"]))
        phone.board = .failure(.init("Broker down"))
        #expect(await phone.relay.handle(request) as? [String: String] == ["error": "Broker down"])
    }
}

/// A lost link as WatchConnectivity reports it: an error, whose words the model shows.
private struct TimedOut: LocalizedError { var errorDescription: String? { "Timed out" } }
