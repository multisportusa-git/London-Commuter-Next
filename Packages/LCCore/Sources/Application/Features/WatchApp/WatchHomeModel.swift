import Observation
import Domain
import Foundation

// LC Next watch carry-over (PREP rehearsal, 10 Dec): the logic half of v4 LondonCommuterWatch/WatchConnectivityClient.swift.
// v4 mixed the WCSession delegate, UserDefaults cache, App Group write, WidgetKit reload and `Date()` into one class that
// the view observed. Here the rules (apply a context, refresh, what error to show, what the complication gets) live on
// the main actor with every outside effect injected through `WatchPorts`; WatchDevice supplies the real ones.

/// The Watch's outside world, injected by the Watch shell (WatchDevice builds the real one).
public struct WatchPorts {
    /// The phone link (WatchConnectivity on the Watch).
    public struct Link {
        public var isActivated: @MainActor () -> Bool
        public var isReachable: @MainActor () -> Bool
        /// The context the phone last delivered (empty when none).
        public var receivedContext: @MainActor () -> [String: Any]
        /// Sends a request; exactly one of the two callbacks is called, on the main actor. A failure comes as the error
        /// itself: what the rider reads is worded here, never by the adapter (v3.3 FD1).
        public var send: @MainActor (_ message: [String: Any],
                                     _ reply: @escaping @MainActor ([String: Any]) -> Void,
                                     _ failure: @escaping @MainActor (any Error) -> Void) -> Void
        public init(isActivated: @escaping @MainActor () -> Bool, isReachable: @escaping @MainActor () -> Bool,
                    receivedContext: @escaping @MainActor () -> [String: Any],
                    send: @escaping @MainActor ([String: Any], @escaping @MainActor ([String: Any]) -> Void,
                                                @escaping @MainActor (any Error) -> Void) -> Void) {
            self.isActivated = isActivated
            self.isReachable = isReachable
            self.receivedContext = receivedContext
            self.send = send
        }
    }

    public var link: Link
    /// The Watch app's own cache of the last snapshot (v4: `UserDefaults.standard["watch.snapshot.v1"]`).
    public var loadCache: @MainActor () -> WatchSnapshot?
    public var saveCache: @MainActor (WatchSnapshot) -> Void
    /// The App Group hand-off to the complication, then a WidgetKit reload (v4: `SharedDepartureStore.save` +
    /// `WidgetCenter.reloadAllTimelines()`).
    public var publishComplication: @MainActor (ComplicationSnapshot) -> Void
    public var now: @MainActor () -> Date

    public init(link: Link, loadCache: @escaping @MainActor () -> WatchSnapshot?, saveCache: @escaping @MainActor (WatchSnapshot) -> Void,
                publishComplication: @escaping @MainActor (ComplicationSnapshot) -> Void, now: @escaping @MainActor () -> Date) {
        self.link = link
        self.loadCache = loadCache
        self.saveCache = saveCache
        self.publishComplication = publishComplication
        self.now = now
    }

    /// No phone, no storage, a fixed time: previews and tests.
    public static func inert(now: Date) -> WatchPorts {
        WatchPorts(link: Link(isActivated: { false }, isReachable: { false }, receivedContext: { [:] }, send: { _, _, f in f(NoPhone()) }),
                   loadCache: { nil }, saveCache: { _ in }, publishComplication: { _ in }, now: { now })
    }
    private struct NoPhone: LocalizedError { var errorDescription: String? { "No phone" } }
}

// R-INT (10 Dec): @Observable, as the CORE closure made every Application model (ra): no Combine in CORE.
@Observable
@MainActor
public final class WatchHomeModel {
    public var snapshot = WatchSnapshot()
    public private(set) var isLoading = false
    public private(set) var errorMessage: String?

    @ObservationIgnored private let ports: WatchPorts

    public init(ports: WatchPorts) {
        self.ports = ports
        if let cached = ports.loadCache() { snapshot = cached }
    }

    public var now: Date { ports.now() }

    /// The phone's rows with the phone's timing (Change 200, R224): gone trains dropped, status words kept.
    public var board: [WatchBoard.Row] { WatchBoard.rows(snapshot.departures, now: now, listedAt: snapshot.sentAt) }

    /// R225: the data is older than 20 minutes (or of unknown age): rows are kept, with their age.
    public var isStale: Bool { !snapshot.departures.isEmpty && WatchBoard.isStale(dataAsOf: snapshot.sentAt, now: now) }

    public var journeys: [WatchJourneyPayload] { snapshot.upcomingJourneys(now: now) }

    /// A phone push, the activation's waiting context, or a reply. Leaves `isLoading` and `errorMessage` alone: this can
    /// arrive at any time, including mid-way through an interactive refresh.
    public func applyContext(_ context: [String: Any]) {
        guard let data = context["departuresJSON"] as? Data,
              let decoded = try? JSONDecoder().decode([Departure].self, from: data) else { return }
        var next = snapshot
        next.departures = decoded
        if let name = context["stationName"] as? String { next.stationName = name }
        next.tripLabel = context["tripLabel"] as? String
        next.tripFrom = context["tripFrom"] as? String
        next.tripTo = context["tripTo"] as? String
        if let jdata = context["journeysJSON"] as? Data,
           let journeys = try? JSONDecoder().decode([WatchJourneyPayload].self, from: jdata) {
            next.journeys = journeys
        } else {
            next.journeys = []
        }
        // Review 1 (O): a context without its time has an unknown age (nil), never "now".
        let now = ports.now()
        next.sentAt = WatchBoard.complicationPayload(departures: [], sentAt: context["sentAt"], now: now).dataAsOf
        snapshot = next
        ports.saveCache(next)
        // R225 (Change 200): the complication's age is the context's own `sentAt`.
        let payload = WatchBoard.complicationPayload(departures: decoded, sentAt: context["sentAt"], now: now)
        let formatter = Clock.iso8601()
        let items = zip(payload.picks, payload.times).map { pick, time in
            ComplicationSnapshot.Item(line: pick.line, destination: pick.destination, platform: pick.platform,
                                      expectedAt: formatter.string(from: time))
        }
        ports.publishComplication(ComplicationSnapshot(stationName: next.stationName, upcoming: items,
                                                       dataAsOf: payload.dataAsOf, savedAt: now))
    }

    public func refresh() {
        let link = ports.link
        guard link.isActivated() else {
            errorMessage = snapshot.hasNothing ? "Not connected to iPhone" : nil
            return
        }
        // Show whatever the phone already delivered, even if it can't be reached right now.
        let waiting = link.receivedContext()
        if !waiting.isEmpty { applyContext(waiting) }
        guard link.isReachable() else {
            errorMessage = snapshot.hasNothing ? "Open London Commuter on your iPhone" : nil
            return
        }
        isLoading = true
        errorMessage = nil
        link.send(["request": "departures"], { [weak self] reply in
            self?.handle(reply: reply)
        }, { [weak self] error in
            guard let self else { return }
            self.isLoading = false
            self.errorMessage = self.snapshot.hasNothing ? error.localizedDescription : nil
        })
    }

    private func handle(reply: [String: Any]) {
        isLoading = false
        if reply["departuresJSON"] is Data {
            applyContext(reply.merging(["sentAt": ports.now().timeIntervalSince1970]) { _, new in new })
            errorMessage = nil
        } else if let message = reply["error"] as? String {
            errorMessage = message
        } else {
            errorMessage = "No data"
        }
    }
}
