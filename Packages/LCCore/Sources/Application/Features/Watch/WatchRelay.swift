import Domain
import Foundation

// Change 185 (R17, P0 since the 14 Oct app audit): the Watch relay's state, on the main actor.
//
// The app's `PhoneConnectivityManager` kept the station, mode filter, trip, journeys and last board in a plain class.
// WatchConnectivity calls its delegate on a background queue (activation, Watch state, reachability, a Watch request)
// while ContentView writes the same properties on the main thread: a data race, and a rare memory-corruption crash. A
// Swift 6 typecheck of that file rejects it ("static property 'shared' is not concurrency-safe because non-'Sendable'
// type 'PhoneConnectivityManager' may have shared mutable state"); the app target builds in Swift 5 mode, which never
// checked. Everything it shared now lives here, isolated to the main actor; the app keeps only the WCSession glue, which
// hops here for every callback. What the Watch receives is unchanged (keys, values, error texts: `WatchRelayTests`).

/// One planned journey as the Watch shows it (Change 10). Compact on purpose: times are the broker's ISO-8601 strings,
/// formatted on the Watch. Mirrored by `WatchJourney` in the Watch target's WatchModels.swift; keep the keys identical.
public struct WatchJourneyPayload: Codable, Sendable, Equatable {
    public let departureTime: String
    public let arrivalTime: String
    public let durationMinutes: Int
    /// "Southeastern › Elizabeth line" (rides only, walking left out).
    public let summary: String
    /// "1 change · at Woolwich", or "" for a direct journey.
    public let changes: String

    public init(departureTime: String, arrivalTime: String, durationMinutes: Int, summary: String, changes: String) {
        self.departureTime = departureTime
        self.arrivalTime = arrivalTime
        self.durationMinutes = durationMinutes
        self.summary = summary
        self.changes = changes
    }
}

/// Serves the Apple Watch app's requests and keeps its application context current. Per JB's decision (2026-10-03),
/// the Watch never talks to the broker directly: it asks the phone, the phone fetches through its authenticated
/// broker client, and replies, so the broker API key never reaches the Watch.
@MainActor
public final class WatchRelay {
    /// The broker's arrivals for a station and mode filter (nil: every mode).
    public typealias Fetch = @Sendable (_ stationID: String, _ modes: String?) async throws -> [Departure]

    /// An error whose text the Watch shows as it is (the app maps its broker errors to this).
    public struct Failure: Error, Sendable, Equatable {
        public let message: String
        public init(_ message: String) { self.message = message }
    }

    /// The WatchConnectivity side, injected (it does not exist on macOS, where the tests run): whether an application
    /// context can be sent now (activated, paired, Watch app installed), and sending one.
    public struct Link {
        public var canSend: @MainActor () -> Bool
        public var send: @MainActor ([String: Any]) throws -> Void
        public init(canSend: @escaping @MainActor () -> Bool, send: @escaping @MainActor ([String: Any]) throws -> Void) {
            self.canSend = canSend
            self.send = send
        }
    }

    /// The station to serve a Watch request for. `ContentView` keeps it in sync with the board's station; the app
    /// starts it from the same saved keys `AppSettings` reads, so a Watch message that wakes the app in the background
    /// (before any screen is drawn) is answered for the right station.
    public var currentStation: Station
    /// The transit-mode filter for a Watch request's arrivals (Settings' mode toggles); nil means every mode.
    public var enabledModesQueryParam: String?

    /// The trip the Commute/Board tabs are following (Change 10): "ONE-OFF TRIP", "TO WORK" or "HOME"; nil when no
    /// commute is configured.
    public private(set) var tripLabel: String?
    public private(set) var tripFrom: String?
    public private(set) var tripTo: String?

    /// The last board pushed, kept so a trip change, a Watch (re)install or an activation can re-send it at once.
    private var lastDepartures: [Departure] = []
    private var lastStationName: String?
    /// R176: when the last board's data is from, so a re-send (a trip change, an activation) does not make it look new.
    private var lastDataAsOf: Date?
    private var journeys: [WatchJourneyPayload] = []

    private let fetch: Fetch
    private let link: Link
    private let now: @MainActor () -> Date

    public init(currentStation: Station, fetch: @escaping Fetch, link: Link, now: @escaping @MainActor () -> Date) {
        self.currentStation = currentStation
        self.fetch = fetch
        self.link = link
        self.now = now
    }

    /// The next few planned journeys for the active trip, so the Watch can show a one-off trip even when the origin
    /// station has no departures right now. Re-sends only when they changed.
    public func setJourneys(_ routes: [JourneyRoute]) {
        let mapped = routes.prefix(3).map { route -> WatchJourneyPayload in
            let rides = route.legs
                .filter { $0.mode != "walking" }
                .compactMap { $0.lineName ?? $0.label }
                .filter { !$0.isEmpty }
            return WatchJourneyPayload(departureTime: route.departureTime, arrivalTime: route.arrivalTime,
                                       durationMinutes: route.durationMinutes, summary: rides.joined(separator: " › "),
                                       changes: route.transferNote)
        }
        guard mapped.map(\.departureTime) != journeys.map(\.departureTime) || mapped.count != journeys.count else { return }
        journeys = mapped
        resendLast()
    }

    /// Re-sends only when the trip changed.
    public func setTrip(label: String?, from: String?, to: String?) {
        guard label != tripLabel || from != tripFrom || to != tripTo else { return }
        tripLabel = label
        tripFrom = from
        tripTo = to
        resendLast()
    }

    /// Re-sends the most recent board with the current trip (nothing before the first board).
    public func resendLast() {
        guard let name = lastStationName else { return }
        pushApplicationContext(departures: lastDepartures, stationName: name, dataAsOf: lastDataAsOf)
    }

    /// Pushes the latest board to the Watch so the complication can refresh without the Watch app open (unified product
    /// audit 2026-10-06, item I). Called on every successful board refresh. `updateApplicationContext`, not
    /// `sendMessage`: the latest state is delivered in the background even when the Watch isn't reachable. Best effort:
    /// a failed push is retried by the next board refresh, and is not surfaced to the rider.
    ///
    /// `dataAsOf` (R176, R186): when the board's data is from (`BoardData.dataAsOf`); it is the context's `sentAt`, which
    /// the Watch counts its freshness from. nil: the push time (a board with no data time of its own).
    public func pushApplicationContext(departures: [Departure], stationName: String, dataAsOf: Date? = nil) {
        lastDepartures = departures
        lastStationName = stationName
        // R176 (nil path): a board with no data time of its own is dated by its first push, so a later re-send carries
        // that age and not a fresh now().
        lastDataAsOf = dataAsOf ?? now()
        guard link.canSend() else { return }
        do {
            // The DEBUG "[LC-VERIFY] watch push OK" line is written by the Device adapter after the real send (logging is
            // device work, P2; it was here in v4).
            try link.send(contextPayload(departures: departures, stationName: stationName, dataAsOf: dataAsOf))
        } catch {
            // Best effort (above): the next successful board load pushes again.
        }
    }

    /// The application context for a board: the departures, the station, when it was sent (the Watch shows how fresh
    /// it is) and the trip.
    func contextPayload(departures: [Departure], stationName: String, dataAsOf: Date? = nil) throws -> [String: Any] {
        let pushed = now()
        // Never newer than the push: a data time after now (two clocks apart) is now.
        let sentAt = dataAsOf.map { min($0, pushed) } ?? pushed
        var context: [String: Any] = [
            "departuresJSON": try JSONEncoder().encode(departures),
            "stationName": stationName,
            "sentAt": sentAt.timeIntervalSince1970,
        ]
        context.merge(tripPayload()) { _, new in new }
        return context
    }

    /// The trip fields as WatchConnectivity-safe plist values.
    func tripPayload() -> [String: Any] {
        var out: [String: Any] = [:]
        if let tripLabel { out["tripLabel"] = tripLabel }
        if let tripFrom { out["tripFrom"] = tripFrom }
        if let tripTo { out["tripTo"] = tripTo }
        do {
            out["journeysJSON"] = try JSONEncoder().encode(journeys)
        } catch {
            // Plain value types always encode; with none, the Watch shows no journeys, as before.
        }
        return out
    }

    /// The reply to a Watch message: the station's departures and the trip for a "departures" request, otherwise (or
    /// when the fetch fails or is cancelled) an error the Watch shows. Always exactly one reply.
    public func handle(_ message: [String: Any]) async -> [String: Any] {
        guard message["request"] as? String == "departures" else { return ["error": "Unknown request"] }
        let station = currentStation
        let modes = enabledModesQueryParam
        do {
            let departures = try await fetch(station.id, modes)
            var reply: [String: Any] = ["departuresJSON": try JSONEncoder().encode(departures), "stationName": station.name]
            reply.merge(tripPayload()) { _, new in new }
            return reply
        } catch let failure as Failure {
            return ["error": failure.message]
        } catch {
            return ["error": error.localizedDescription]
        }
    }

    /// Answers a Watch message through `reply`, exactly once (R17 review condition: every message gets one reply,
    /// including when the fetch throws or the task is cancelled).
    public func respond(to message: [String: Any], reply: @escaping ([String: Any]) -> Void) async {
        reply(await handle(message))
    }
}
