import Foundation

/// The stations the app knows without asking (Change 229): every station on a TfL rail line, one entry per TfL hub,
/// and the National Rail stations the broker searches. Built by scripts/build-station-gazetteer.py and shipped in the
/// app (Resources/station-gazetteer.json), so search answers from two letters, with typos, offline. Bus stops are not
/// in it; the broker finds them.
public struct StationGazetteer: Sendable {
    public struct Entry: Sendable, Equatable, Decodable {
        /// What the broker's board takes: a TfL hub ("HUBKGX"), a TfL station ("940GZZLUOXC") or a CRS code ("CTN").
        public let id: String
        /// The name shown first, then every other name the place goes by (its stations' TfL names).
        public let names: [String]
        /// Official line names, in TfL's order of modes.
        public let lines: [String]
        /// Board modes ("tube", "dlr", "overground", "elizabeth-line", "tram", "national-rail").
        public let modes: [String]
        public let lat: Double?
        public let lon: Double?
        /// The TfL stations a hub stands for (the broker may answer with one of them, not the hub).
        public let ids: [String]?
        /// What Londoners type for it that is not in a name ("kx").
        public let aliases: [String]?

        public init(id: String, names: [String], lines: [String] = [], modes: [String], lat: Double? = nil, lon: Double? = nil,
                    ids: [String]? = nil, aliases: [String]? = nil) {
            self.id = id
            self.names = names
            self.lines = lines
            self.modes = modes
            self.lat = lat
            self.lon = lon
            self.ids = ids
            self.aliases = aliases
        }

        /// A National Rail station: its id is a CRS code.
        public var isNationalRail: Bool { StationSearchCleanup.isNationalRailCRS(id) }

        /// The entry as a search result.
        public var station: Station {
            var s = Station(id: id, name: names.first ?? id, modes: modes, lat: lat, lon: lon, kind: "station")
            s.lines = lines.isEmpty ? nil : lines
            return s
        }
    }

    private struct File: Decodable { let stations: [Entry] }

    public let entries: [Entry]
    /// Official line names by the id the broker answers with: an entry's own id and every TfL station id a hub stands for.
    private let linesByID: [String: [String]]

    public init(entries: [Entry]) {
        // An entry with no id or name could not be opened or shown (R384).
        let kept = entries.filter { !$0.id.isEmpty && !($0.names.first ?? "").trimmingCharacters(in: .whitespaces).isEmpty }
        self.entries = kept
        var index: [String: [String]] = [:]
        for e in kept where !e.lines.isEmpty {
            for id in [e.id] + (e.ids ?? []) where index[id] == nil { index[id] = e.lines }
        }
        linesByID = index
    }

    /// The official line names of a place the broker named by `id` (a TfL station, a hub or a CRS code); nil when the list does
    /// not know it. The broker sends line names only for bus stops, so the app reads a station's lines from here (KG2).
    public func lines(forID id: String) -> [String]? { linesByID[id] }

    /// nil when the data cannot be read (R384: search then falls back to the broker alone).
    public init?(json: Data) {
        guard let file = try? JSONDecoder().decode(File.self, from: json), !file.stations.isEmpty else { return nil }
        self.init(entries: file.stations)
    }

}
