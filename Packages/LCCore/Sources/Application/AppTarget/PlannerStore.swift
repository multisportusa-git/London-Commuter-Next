import Domain
import Foundation
import Observation

/// Q3 (JB 23 Oct): the Planner tab's two ends. The start is the phone's position until the rider (or the landing page)
/// names one; the landing page may leave a destination and a start by name, looked up here.
@Observable
@MainActor
public final class PlannerStore {
    static let prefillKey = "planner.prefillDestination"
    static let prefillStartKey = "planner.prefillStart"

    public private(set) var origin: Station?
    public private(set) var destination: Station?
    /// Why a place the landing page left could not be looked up.
    public private(set) var notice: String?
    @ObservationIgnored private var originEdited = false
    @ObservationIgnored private let broker: any BrokerAPI
    @ObservationIgnored private let defaults: any KeyValueStore

    public init(broker: any BrokerAPI, defaults: any KeyValueStore) {
        self.broker = broker
        self.defaults = defaults
    }

    public func chooseOrigin(_ station: Station) { origin = station; originEdited = true }
    public func chooseDestination(_ station: Station) { destination = station }

    /// The start is the phone's position until the rider edits it.
    public func follow(_ fix: LocationFix?) {
        guard !originEdited, let fix else { return }
        origin = Station(id: "", name: "Current location", lat: fix.coordinate.latitude, lon: fix.coordinate.longitude)
    }

    /// The tab is shown, at `fix`: the position first, so a landing place that came without a start has one, then what
    /// the landing page left. True when it left a destination and both ends are known: the search runs by itself.
    public func open(at fix: LocationFix?) async -> Bool {
        let hadPrefill = defaults.string(forKey: Self.prefillKey) != nil
        follow(fix)
        await takePrefillStart()
        await takePrefill()
        return hadPrefill && trip != nil
    }

    /// The one-off trip to plan, once both ends are known.
    public var trip: Trip? {
        guard let origin, let destination else { return nil }
        return Trip(origin: origin, destination: destination, direction: nil, reason: "One-off trip")
    }

    /// Q4's landing page leaves a place name here. It is looked up; the key is cleared only once a place is found, and a
    /// destination the rider has already chosen is never overwritten.
    private func takePrefill() async {
        guard let name = defaults.string(forKey: Self.prefillKey), !name.isEmpty else { return }
        guard let pick = await lookUp(name) else {
            notice = "Couldn't look up \(name). Search for it in To."
            return
        }
        defaults.removeObject(forKey: Self.prefillKey)
        notice = nil
        if destination == nil { destination = pick }
    }

    /// Q4's landing page may also leave a start place name; same rules as the destination, and it replaces the GPS start.
    private func takePrefillStart() async {
        guard let name = defaults.string(forKey: Self.prefillStartKey), !name.isEmpty else { return }
        guard let pick = await lookUp(name) else {
            notice = "Couldn't look up \(name). Search for it in From."
            return
        }
        defaults.removeObject(forKey: Self.prefillStartKey)
        if !originEdited { chooseOrigin(pick) }
    }

    /// The place of that name, else the broker's first answer; nil when it has none or can't be asked.
    private func lookUp(_ name: String) async -> Station? {
        guard let found = try? await broker.searchStations(query: name) else { return nil }
        return found.first { $0.name.caseInsensitiveCompare(name) == .orderedSame } ?? found.first
    }
}
