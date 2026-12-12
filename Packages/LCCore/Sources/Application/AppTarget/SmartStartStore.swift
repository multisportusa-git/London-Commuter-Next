import Domain
import Foundation
import Observation

/// The station the rider is standing at, as the broker's nearby list has it (a bus stop or a pier is not one).
public struct NearestStation: Sendable {
    private let broker: any BrokerAPI
    public init(broker: any BrokerAPI) { self.broker = broker }

    /// nil: none near enough (`DetourOrigin`), or the lookup failed. `metres`: how far the broker looks.
    func at(_ fix: LocationFix, within metres: Metres) async -> Station? {
        guard let near = try? await broker.fetchNearbyStations(lat: fix.coordinate.latitude, lon: fix.coordinate.longitude,
                                                               radius: Int(metres))
        else { return nil }
        return DetourOrigin.nearest(to: fix, among: near)
    }
}

/// Q5 (JB 23 Oct): at a TfL or rail stop the app only ASKS whether to start (`SmartStart`'s rules); no position starts a
/// journey by itself.
@Observable
@MainActor
public final class SmartStartStore {
    /// What leaves from the station asked about; nil until it has loaded.
    public private(set) var departures: [Departure]?
    @ObservationIgnored private var checkedAt = Date.distantPast
    @ObservationIgnored private var asked: [String: Date] = [:]
    @ObservationIgnored private let broker: any BrokerAPI
    @ObservationIgnored private let now: () -> Date

    public init(broker: any BrokerAPI, now: @escaping () -> Date) {
        self.broker = broker; self.now = now
    }

    /// What may forbid a question: the Settings switch, the lock, a trip, the question already open.
    public struct Rider {
        let enabled: Bool, locked: Bool, onBoard: Bool, sheetOpen: Bool
        public init(enabled: Bool, locked: Bool, onBoard: Bool, sheetOpen: Bool) {
            self.enabled = enabled; self.locked = locked; self.onBoard = onBoard; self.sheetOpen = sheetOpen
        }
    }

    /// The station to ask about at this fix, or nil. `rider` is read again once the lookup has answered.
    public func station(at fix: LocationFix?, rider: () -> Rider) async -> Station? {
        let before = rider()
        guard let fix, SmartStart.mayCheck(enabled: before.enabled, locked: before.locked, onBoard: before.onBoard,
                                           sheetOpen: before.sheetOpen, horizontalAccuracy: fix.horizontalAccuracy,
                                           speed: fix.speed, secondsSinceCheck: now().timeIntervalSince(checkedAt)) else { return nil }
        checkedAt = now()
        guard let here = await NearestStation(broker: broker).at(fix, within: SmartStart.atStopMetres), let c = here.coordinate,
              RoutePath.metres(fix.coordinate, Coordinate(latitude: c.latitude, longitude: c.longitude)) <= SmartStart.atStopMetres,
              SmartStart.mayAsk(lastAsked: asked[here.id], now: now()) else { return nil }
        let after = rider()
        guard !after.sheetOpen, !after.locked, !after.onBoard else { return nil }
        asked[here.id] = now()
        departures = nil
        return here
    }

    /// The trip's direction when it starts at this station: the question is then "start your commute?".
    public static func knownDirection(_ trip: Trip?, at station: Station) -> CommuteDirection? {
        trip?.origin.id == station.id ? trip?.direction : nil
    }

    public func loadDepartures(at station: Station) async {
        departures = (try? await broker.fetchArrivals(for: station.id)) ?? []
    }
}
