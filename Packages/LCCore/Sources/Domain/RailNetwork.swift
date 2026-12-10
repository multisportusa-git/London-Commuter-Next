import Foundation

// Change 101: London's rail track, shipped with the app.
//
// JB, 2026-10-14, after the 13 Oct Thameslink was drawn as a straight line
// up to 432 m from the track his GPS was on: correct it, don't rely on a
// remedy at run time. scripts/build-rail-track.py takes every TfL rail line
// and National Rail operator in Greater London, station by station, and
// routes each pair of neighbouring stations along OpenStreetMap's surveyed
// rail lines (TfL's Journey Planner paths were tried first: a fifth of them
// had spikes or chords). (c) OpenStreetMap contributors, ODbL; credited on
// the trackers and in Settings. Here that network draws any run of stops: each
// stretch between two stops is the stored track (through the network when
// a fast train runs past stations), so no line between two known stations
// is ever straight. Built once; the Watch never asks for it.

public final class RailNetwork: Sendable {
    public struct Station: Sendable {
        public let id: String
        public let name: String
        public let coordinate: Coordinate
    }

    public let stations: [Station]
    private let byId: [String: Int]
    /// Track between neighbouring stations, keyed both ways.
    private let edges: [Int: [Int: [Coordinate]]]
    /// For matching a stop to a station by place (Darwin calls have no NaPTAN id).
    private let grid: [Int64: [Int]]


    public init?(json data: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawStations = object["stations"] as? [[Any]], let ids = object["stationIds"] as? [String],
              let rawSegments = object["segments"] as? [[Any]], ids.count == rawStations.count else { return nil }
        var stations: [Station] = []
        for (row, id) in zip(rawStations, ids) {
            guard row.count == 3, let name = row[0] as? String,
                  let lat = (row[1] as? NSNumber)?.doubleValue, let lon = (row[2] as? NSNumber)?.doubleValue else { return nil }
            let coordinate = Coordinate(latitude: lat, longitude: lon)
            // A station that is not a place would trap the grid cell below (Int64 of NaN): the file is bad.
            guard coordinate.isUsablePlace else { return nil }
            stations.append(Station(id: id, name: name, coordinate: coordinate))
        }
        var edges: [Int: [Int: [Coordinate]]] = [:]
        for row in rawSegments {
            guard row.count == 3, let a = (row[0] as? NSNumber)?.intValue, let b = (row[1] as? NSNumber)?.intValue,
                  let encoded = row[2] as? String, stations.indices.contains(a), stations.indices.contains(b) else { continue }
            let path = Self.decode(encoded)
            guard path.count > 1 else { continue }
            edges[a, default: [:]][b] = path
            edges[b, default: [:]][a] = path.reversed()
        }
        var grid: [Int64: [Int]] = [:]
        for (i, s) in stations.enumerated() { grid[Self.cell(s.coordinate), default: []].append(i) }
        self.stations = stations
        self.byId = Dictionary(ids.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        self.edges = edges
        self.grid = grid
    }

    public var segmentCount: Int { edges.values.reduce(0) { $0 + $1.count } / 2 }

    /// The station a stop is: by its NaPTAN id, else the nearest within
    /// `radius` metres of its place.
    public func station(id: String?, coordinate: Coordinate?, radius: Double = 250) -> Int? {
        if let id, let i = byId[id] { return i }
        guard let c = coordinate, c.isUsablePlace, radius.isFinite else { return nil }
        let here = LocationFix(latitude: c.latitude, longitude: c.longitude)
        var best: (Int, Double)?
        let key = Self.cell(c)
        for dy: Int64 in -1...1 { for dx: Int64 in -1...1 {
            for i in grid[key + dy * 1_000_000 + dx] ?? [] {
                let s = stations[i].coordinate
                let d = here.distance(from: LocationFix(latitude: s.latitude, longitude: s.longitude))
                if d <= radius, d < (best?.1 ?? .infinity) { best = (i, d) }
            }
        }}
        return best?.0
    }

    /// The track through these stops, in order, and how many of the stretches
    /// between them came from the network (the rest are straight, where the
    /// network has nothing: outside London, or a stop it does not know).
    public func track(ids: [String?], coordinates: [Coordinate?]) -> (path: [Coordinate], onTrack: Int, stretches: Int) {
        let n = max(ids.count, coordinates.count)
        let matched = (0..<n).map { station(id: ids.indices.contains($0) ? ids[$0] : nil,
                                            coordinate: coordinates.indices.contains($0) ? coordinates[$0] : nil) }
        func place(_ k: Int) -> Coordinate? {
            (coordinates.indices.contains(k) ? coordinates[k] : nil).flatMap { $0.isUsablePlace ? $0 : nil } ?? matched[k].map { stations[$0].coordinate }
        }
        var path: [Coordinate] = []
        var onTrack = 0, stretches = 0
        func append(_ piece: [Coordinate]) {
            var piece = piece
            if let last = path.last, let first = piece.first, Self.metres(last, first) < 1 { piece.removeFirst() }
            path += piece
        }
        // A stretch on the track starts and ends on it (at the stations'
        // points), not at a stop's own coordinate a few metres off.
        for k in 1..<max(n, 1) {
            stretches += 1
            if let a = matched[k - 1], let b = matched[k], let piece = route(a, b) {
                append(piece)
                onTrack += 1
            } else {
                if path.isEmpty, let p = place(k - 1) { path.append(p) }
                if let p = place(k) { append([p]) }
            }
        }
        if path.isEmpty, n > 0, let p = place(0) { path.append(p) }
        return (path, onTrack, stretches)
    }

    /// Track from station a to station b: the stored stretch, else the
    /// shortest way through the network (a fast train past stations),
    /// within 2.5x the straight distance.
    func route(_ a: Int, _ b: Int) -> [Coordinate]? {
        if a == b { return [stations[a].coordinate] }
        if let direct = edges[a]?[b] { return direct }
        let straight = Self.metres(stations[a].coordinate, stations[b].coordinate)
        let limit = max(straight * 2.5, straight + 2_000)
        var dist: [Int: Double] = [a: 0]
        var previous: [Int: Int] = [:]
        var open: Set<Int> = [a]
        while let u = open.min(by: { dist[$0, default: .infinity] < dist[$1, default: .infinity] }) {
            open.remove(u)
            if u == b { break }
            let du = dist[u] ?? .infinity
            if du > limit { return nil }
            for (v, piece) in edges[u] ?? [:] {
                let dv = du + Self.length(piece)
                if dv < dist[v, default: .infinity] { dist[v] = dv; previous[v] = u; open.insert(v) }
            }
        }
        guard dist[b] != nil else { return nil }
        var chain = [b]
        while let p = previous[chain.last!] { chain.append(p) }
        chain.reverse()
        var out: [Coordinate] = []
        for (u, v) in zip(chain, chain.dropFirst()) {
            guard var piece = edges[u]?[v] else { return nil }
            if !out.isEmpty { piece.removeFirst() }
            out += piece
        }
        return out
    }

    // MARK: Helpers

    /// The grid cell of a usable place. Callers check `isUsablePlace` first: Int64 of NaN or infinity traps.
    static func cell(_ c: Coordinate) -> Int64 {
        guard c.isUsablePlace else { return 0 }
        return Int64((c.latitude * 200).rounded(.down)) * 1_000_000 + Int64((c.longitude * 200).rounded(.down))
    }

    static func metres(_ a: Coordinate, _ b: Coordinate) -> Double {
        RoutePath.metres(a, b)
    }

    static func length(_ path: [Coordinate]) -> Double {
        zip(path, path.dropFirst()).reduce(0) { $0 + metres($1.0, $1.1) }
    }

    /// Google encoded polyline, 1e5 precision.
    static func decode(_ s: String) -> [Coordinate] {
        var out: [Coordinate] = []
        var lat = 0, lon = 0
        var bytes = Array(s.utf8)[...]
        func next() -> Int? {
            var result = 0, shift = 0
            while let byte = bytes.popFirst() {
                let v = Int(byte) - 63
                result |= (v & 0x1F) << shift
                shift += 5
                if v < 0x20 { return (result & 1) != 0 ? ~(result >> 1) : result >> 1 }
            }
            return nil
        }
        while let dlat = next(), let dlon = next() {
            // Wrapping adds: a corrupt string can ask for steps that overflow Int, which would trap. The point it
            // lands on is then simply not a place and is dropped.
            lat = lat &+ dlat; lon = lon &+ dlon
            let point = Coordinate(latitude: Double(lat) / 1e5, longitude: Double(lon) / 1e5)
            if point.isUsablePlace { out.append(point) }
        }
        return out
    }
}
