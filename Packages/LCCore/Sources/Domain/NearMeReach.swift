import Foundation

// Change 252a (lane N): how far the Stations map reaches and what it pins, as the legacy NearbyView kept it inline
// (NearbyView.swift lines 179-238, 737-826), so the new Near me tab matches it and the rules can be tested without a
// screen. Plain functions on `Station`; no UI, no storage.

public enum NearMeReach {
    /// What the map draws: this many stations and this many bus stops (nearest first), plus whatever is selected.
    public static let maxStations = 40
    public static let maxBusStops = 20

    /// A bus stop, as opposed to a station: the broker's kind, else its modes, else the NaPTAN prefix of its id.
    public static func isBusStop(_ station: Station) -> Bool {
        if let kind = station.kind { return kind == "bus-stop" }
        let modes = station.modes ?? []
        return modes == ["bus"] || (modes.isEmpty && station.id.hasPrefix("490"))
    }

    /// The stations search. Stations are sparse: at least 3 km around you (so Woolwich's DLR, Elizabeth line and piers
    /// show from Charlton), 1.5 km around a dropped pin (twice as quick; the 3 km search took about 8 s, Change 97).
    public static func wideRadius(setting: Int, aroundYou: Bool) -> Int { max(setting, aroundYou ? 3000 : 1500) }

    /// The bus stop search. Bus stops are dense: your radius, never past 600 m.
    public static func busRadius(setting: Int) -> Int { min(setting, 600) }

    /// The two searches as one list, nearest first: the stations search's stations (its bus stops are dropped; the bus
    /// search owns them) and the bus search's stops not already listed. A place with no distance sorts last.
    public static func merge(wide: [Station], buses: [Station]) -> [Station] {
        var stations = wide.filter { !isBusStop($0) }
        let known = Set(stations.map(\.id))
        var seen = known
        for bus in buses where isBusStop(bus) && seen.insert(bus.id).inserted { stations.append(bus) }
        // Stable: equal distances keep the order they arrived in.
        return stations.enumerated().sorted {
            let a = $0.element.distanceM ?? .max, b = $1.element.distanceM ?? .max
            return a != b ? a < b : $0.offset < $1.offset
        }.map(\.element)
    }

    /// A National Rail entry standing on the same spot as a TfL station of the same name (Woolwich Arsenal: DLR
    /// interchange + Southeastern) is one place on the map. Keyed by the TfL station's id.
    public static func linkedRail(in stations: [Station]) -> [String: Station] {
        var links: [String: Station] = [:]
        let tfl = stations.filter { !StationSearchCleanup.isNationalRailCRS($0.id) && !isBusStop($0) && $0.coordinate?.isUsablePlace == true }
        for rail in stations where StationSearchCleanup.isNationalRailCRS(rail.id) {
            guard let rc = rail.coordinate, rc.isUsablePlace else { continue }
            let key = TripPlan.placeKey(rail.name)
            if let match = tfl.first(where: { station in
                guard let c = station.coordinate, TripPlan.placeKey(station.name) == key else { return false }
                return RoutePath.metres(c, rc) < 400
            }) {
                links[match.id] = rail
            }
        }
        return links
    }

    /// What the map pins: the nearest stations and bus stops up to the caps, bus stops first (so stations draw on top
    /// of them), and the selected place whether or not it made the cut. A linked National Rail entry is hidden (it is
    /// the same place as its TfL station); a place with no coordinate is not mappable.
    public static func pinned(nearby: [Station], links: [String: Station], selected: Station?) -> [Station] {
        let hidden = Set(links.values.map(\.id))
        let mapped = nearby.filter { $0.coordinate != nil && !hidden.contains($0.id) }
        let buses = Array(mapped.filter(isBusStop).prefix(maxBusStops))
        var stations = Array(mapped.filter { !isBusStop($0) }.prefix(maxStations))
        if let selected, selected.coordinate != nil, !(buses + stations).contains(where: { $0.id == selected.id }) {
            if isBusStop(selected) { return buses + [selected] + stations }
            stations.append(selected)
        }
        return buses + stations
    }

    /// The first thing shown: a rail or tube station nearby beats the bus stop outside the door; with only bus stops,
    /// the nearest. Only a place that can be drawn.
    public static func defaultSelection(_ stations: [Station]) -> Station? {
        // A linked National Rail entry is hidden on the map and its trains come in under the TfL entry: never the default.
        let hidden = Set(linkedRail(in: stations).values.map(\.id))
        let mapped = stations.filter { $0.coordinate != nil && !hidden.contains($0.id) }
        return mapped.first { !isBusStop($0) } ?? mapped.first
    }
}

public enum NearMeWalk {
    /// Whether the list is where the rider is, or only where stations were last found (R284).
    public enum Standing: Sendable, Equatable { case nearYou, lastFound }

    public static let metresPerMinute = 80.0
    /// Streets are not straight: a fix-to-station line is stretched by this before it is divided by the pace.
    public static let streetFactor = 1.3

    /// Walking minutes to `station`: the broker's distance at 80 m a minute, else the straight line from the fix
    /// stretched by 1.3; rounded up, never under 1. Nil when the list is only where stations were last found, or
    /// there is neither a distance nor a fix and a coordinate.
    public static func minutes(for station: Station, from fix: (lat: Double, lon: Double)?, standing: Standing) -> Int? {
        guard standing == .nearYou else { return nil }
        if let minutes = station.walkMinutes { return max(1, minutes) }
        guard let fix, let c = station.coordinate, c.isUsablePlace else { return nil }
        let here = Coordinate(latitude: fix.lat, longitude: fix.lon)
        guard here.isUsablePlace else { return nil }
        let metres = RoutePath.metres(here, c) * streetFactor
        guard metres.isFinite else { return nil }
        return max(1, Int((metres / metresPerMinute).rounded(.up)))
    }
}
