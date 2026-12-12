import Foundation

// L2 defect B (25 Oct 2026): TfL's line sequence can list a station twice, side by side: the hub ("HUBWEH", "West Ham",
// chainage 19412) and the station itself ("940GZZLUWHM", "West Ham Underground Station", 19414). A trip opened from the
// hub's board boards at the hub id while the train's calls name the station id, so the stop list showed West Ham twice
// (before boarding "still to come" twice; on board "passed, You board here" AND "the next stop").

extension LineSequence {
    /// Within this many metres along the line (or apart, without chainage) a hub and a station of one name are one place.
    public static let hubSamePlaceMetres: Double = 250

    /// The sequence with each hub entry (id "HUB...") and the station next to it of the same place (`TripPlan.placeKey`,
    /// within `hubSamePlaceMetres`) made one stop. Of the pair the id in `keep` (the leg's boarding or alighting id) stays,
    /// else the station's own id (the one vehicles call at); a missing position is taken from the other. `aliases` maps
    /// each dropped id to the one kept. Never two non-hub stops (a bus stop pair of one name across the road), never two
    /// places, never two entries apart.
    public func collapsingHubDuplicates(keep: Set<String>) -> (sequence: LineSequence, aliases: [String: String]) {
        var out: [LineStation] = []
        var aliases: [String: String] = [:]
        var index = stationIndex
        var i = 0
        while i < stations.count {
            let a = stations[i]
            if i + 1 < stations.count, Self.samePlace(a, stations[i + 1]) {
                let b = stations[i + 1]
                let hubIsA = Self.isHub(a.id)
                let station = hubIsA ? b : a, hub = hubIsA ? a : b
                var kept = keep.contains(hub.id) && !keep.contains(station.id) ? hub : station
                let other = kept.id == hub.id ? station : hub
                if kept.lat == nil || kept.lon == nil { kept.lat = other.lat; kept.lon = other.lon }
                if kept.chainage == nil { kept.chainage = other.chainage }
                aliases[other.id] = kept.id
                // The requested station's index follows the entry it now is.
                if stationIndex > i + 1 { index -= 1 } else if stationIndex == i + 1 { index = out.count }
                out.append(kept)
                i += 2
                continue
            }
            out.append(a)
            i += 1
        }
        guard !aliases.isEmpty else { return (self, [:]) }
        return (LineSequence(lineId: lineId, lineName: lineName, direction: direction, stations: out, stationIndex: index, path: path),
                aliases)
    }

    static func isHub(_ id: String) -> Bool { id.uppercased().hasPrefix("HUB") }

    static func samePlace(_ a: LineStation, _ b: LineStation) -> Bool {
        guard isHub(a.id) != isHub(b.id), a.id != b.id else { return false }
        let key = TripPlan.placeKey(a.name)
        guard !key.isEmpty, key == TripPlan.placeKey(b.name) else { return false }
        if let ca = a.chainage, let cb = b.chainage, ca.isFinite, cb.isFinite { return abs(ca - cb) <= hubSamePlaceMetres }
        if let la = a.lat, let oa = a.lon, let lb = b.lat, let ob = b.lon {
            let dy = (la - lb) * 111_320, dx = (oa - ob) * 111_320 * cos(la * .pi / 180)
            return (dx * dx + dy * dy).squareRoot() <= hubSamePlaceMetres
        }
        return true
    }
}
