@testable import AppDevice
import Application
import Device
import Domain
import Foundation
import Testing
import WatchConnectivity

/// The Watch session as a test sets it; each context sent is an event a test waits on.
private final class FakeSession: WatchSession, @unchecked Sendable {
    weak var delegate: (any WCSessionDelegate)?
    var activationState = WCSessionActivationState.activated, isPaired = true, isWatchAppInstalled = true, isReachable = true
    var activations = 0, refuses = false
    private(set) var contexts: [[String: Any]] = []
    private let sent: AsyncStream<Void>, tell: AsyncStream<Void>.Continuation
    init() { (sent, tell) = AsyncStream.makeStream() }
    func activate() { activations += 1 }
    func updateApplicationContext(_ context: [String: Any]) throws {
        if refuses { throw WCError(.notReachable) }
        contexts.append(context); tell.yield()
    }
    func nextSend() async { for await _ in sent { return } }
}

private struct OneAnswer: BrokerAPI {
    let arrivals: @Sendable (String, String?) throws -> (departures: [Departure], unavailableNotice: String?)
    func fetchArrivalsReport(for id: String, modes: String?) async throws -> (departures: [Departure], unavailableNotice: String?) { try arrivals(id, modes) }
    func fetchFare(from: String, to: String, lines: [String], rides: String?, time: String?, date: String?) async -> JourneyFare? { nil }
    func fetchJourneyRoutes(from: String, to: String, modes: String?, priority: String?, time: String?, date: String?) async throws -> [JourneyRoute] { [] }
    func fetchLineSequence(lineId: String, stationId: String, towards: String?) async throws -> LineSequence { throw BrokerError.stationNotFound }
    func searchStations(query: String) async throws -> [Station] { [] }
    func fetchNearbyStations(lat: Double, lon: Double, radius: Int?, types: String?) async throws -> [Station] { [] }
}

@MainActor @Suite(.timeLimit(.minutes(1))) struct PhoneConnectivityManagerTests {
    private nonisolated static let row = Departure(line: "Jubilee", mode: "tube", platform: "3", direction: "Westbound", destination: "Stanmore",
                                                   expectedAt: "2026-10-15T07:02:00Z", scheduledAt: "", secondsToArrive: 120, operatorName: nil, status: nil)
    private func made(_ session: FakeSession?, saved: [String: Any] = [:],
                      _ arrivals: @escaping @Sendable (String, String?) throws -> (departures: [Departure], unavailableNotice: String?) = { _, _ in ([row], nil) }) -> PhoneConnectivityManager {
        PhoneConnectivityManager(broker: OneAnswer(arrivals: arrivals), defaults: MemoryKeyValueStore(saved), session: { session })
    }
    private func reply(_ manager: PhoneConnectivityManager, _ message: [String: Any]) async -> [String: Any] {
        await withCheckedContinuation { done in
            nonisolated(unsafe) let resume = done
            manager.session(WCSession.default, didReceiveMessage: message) { nonisolated(unsafe) let answer = $0; resume.resume(returning: answer) }
        }
    }

    @Test func theSavedStationIsTheWatchsFirst() {
        #expect(made(nil).currentStation == Station(id: "940GZZLUEUS", name: "Euston"))
        let saved: [String: Any] = ["lastStation.id": "940GZZLUCYF", "lastStation.name": "Canary Wharf", "lastStation.lat": 51.5, "lastStation.lon": -0.02]
        #expect(made(nil, saved: saved).currentStation == Station(id: "940GZZLUCYF", name: "Canary Wharf", lat: 51.5, lon: -0.02))
        #expect(made(nil, saved: ["lastStation.id": "940GZZLUEUS", "lastStation.name": "Ealing Broadway"]).currentStation.name == "Euston")
    }

    @Test func aBoardIsSentOnlyToAPairedWatchWithTheApp() {
        let blocks: [(FakeSession) -> Void] = [{ $0.activationState = .inactive }, { $0.isPaired = false }, { $0.isWatchAppInstalled = false }, { $0.refuses = true }]
        for block in blocks {
            let session = FakeSession(); block(session)
            made(session).pushApplicationContext(departures: [Self.row], stationName: "Canary Wharf")
            #expect(session.contexts.isEmpty)
        }
        made(nil).pushApplicationContext(departures: [Self.row], stationName: "Canary Wharf")
        let session = FakeSession(), manager = made(session)
        manager.setTrip(label: "Home", from: "Canary Wharf", to: "Charlton")
        manager.pushApplicationContext(departures: [Self.row], stationName: "Canary Wharf")
        #expect(session.contexts.count == 1)
        #expect(session.contexts.first?["stationName"] as? String == "Canary Wharf")
        #expect(session.contexts.first?["tripTo"] as? String == "Charlton")
        let rows = (session.contexts.first?["departuresJSON"] as? Data).flatMap { try? JSONDecoder().decode([Departure].self, from: $0) }
        #expect(rows?.map(\.destination) == ["Stanmore"])
    }

    @Test func activatingListensToTheSession() {
        let session = FakeSession(), manager = made(session)
        #expect(session.activations == 0 && session.delegate == nil)
        manager.activate()
        #expect(session.activations == 1 && session.delegate === manager)
        manager.sessionDidDeactivate(WCSession.default)
        #expect(session.activations == 2, "a switch to another Watch activates again")
        made(nil).activate()   // no session on this phone: nothing to do, nothing thrown
    }

    /// Each "the Watch is here again" event sends the last board once more; the two that say it is not, do not. Every send
    /// is waited for, so a send by one of the refused events would be counted at the next.
    @Test func theLastBoardIsSentAgainWhenTheWatchReturns() async {
        let session = FakeSession(), manager = made(session)
        manager.pushApplicationContext(departures: [Self.row], stationName: "Bank")
        await session.nextSend()
        manager.session(WCSession.default, activationDidCompleteWith: .notActivated, error: nil)
        manager.session(WCSession.default, activationDidCompleteWith: .activated, error: nil)
        await session.nextSend()
        #expect(session.contexts.count == 2)
        manager.reachabilityChanged(false)
        manager.reachabilityChanged(true)
        await session.nextSend()
        #expect(session.contexts.count == 3)
        manager.sessionWatchStateDidChange(WCSession.default)
        await session.nextSend()
        #expect(session.contexts.count == 4)
        #expect(session.contexts.allSatisfy { $0["stationName"] as? String == "Bank" })
    }

    @Test func aWatchsQuestionIsAnsweredOnceWithTheBoardOrTheReason() async {
        let session = FakeSession()
        let ok = made(session) { id, modes in #expect(id == "940GZZLUEUS" && modes == "tube"); return ([Self.row], nil) }
        ok.enabledModesQueryParam = "tube"
        let board = await reply(ok, ["request": "departures"])
        #expect(board["stationName"] as? String == "Euston" && board["error"] == nil)
        #expect((board["departuresJSON"] as? Data).flatMap { try? JSONDecoder().decode([Departure].self, from: $0) }?.map(\.destination) == ["Stanmore"])
        #expect(await reply(ok, ["request": "weather"])["error"] as? String == "Unknown request")
        #expect(await reply(made(session) { _, _ in ([Self.row], "DLR times unavailable") }, ["request": "departures"])["error"] as? String == "DLR times unavailable")
        #expect(await reply(made(session) { _, _ in throw BrokerError.serverError(503) }, ["request": "departures"])["error"] as? String == "Broker server error: 503")
        #expect(await reply(made(session) { _, _ in throw URLError(.timedOut) }, ["request": "departures"])["error"] as? String == URLError(.timedOut).localizedDescription)
    }
}
