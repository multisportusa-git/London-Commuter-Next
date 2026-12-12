import Foundation

/// V-D2 (K39 lane KC, JB 20 Oct 21:2x): the broker's unavailable notices cannot be made to happen on the live broker (a hub's
/// DLR station failing, Darwin with no board), so a QA run names them and the app's own transport adds them to the answers
/// it names, on the real phone with live data: no broker change, no deploy. Read from `-qaUnavailable` (DEBUG; callers keep
/// their guards, this type only parses and edits):
///
///     -qaUnavailable "modes=dlr,national-rail;stops=940GZZDLWHM;board=services;at=HUBWEH,CTN"
///     -qaUnavailable dlr                  (a bare list is the modes, at every station)
///
/// `modes` → `X-Unavailable-Modes` (R208), `stops` → `X-Unavailable-Stops` (R316), `board` (services | replacement-bus) →
/// `X-Board-Unavailable` (R212, the legacy board) and the contract-2 board's `servicesUnavailable`; `at` limits it to those
/// stations (none: every station). Anything unreadable is left out; with nothing usable there is no fault at all.
public struct QAUnavailable: Equatable, Sendable {
    public let modes: [String]
    public let stops: [String]
    public let board: BoardUnavailable?
    /// The station ids whose answers get the notices; [] for every station.
    public let stations: [String]

    public init?(_ raw: String?) {
        var modes: [String] = [], stops: [String] = [], stations: [String] = []
        var board: BoardUnavailable?
        for part in (raw ?? "").split(separator: ";") {
            let pair = part.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            switch (pair.count == 2 ? pair[0].lowercased() : "modes", pair.last ?? "") {
            case ("modes", let v): modes = UnavailableModes.parse(v)
            case ("stops", let v): stops = UnavailableStops.parse(v)
            case ("at", let v): stations = UnavailableStops.parse(v)
            case ("board", let v): board = BoardUnavailable.parse(v)
            default: continue
            }
        }
        guard !modes.isEmpty || !stops.isEmpty || board != nil else { return nil }
        self.modes = modes
        self.stops = stops
        self.board = board
        self.stations = stations
    }

    public init?(launch: DebugLaunch) { self.init(launch.string(.qaUnavailable)) }

    /// Whether the answer at `path` gets the notices: a station's `/arrivals` or `/board`, at a named station (or any).
    public func applies(toPath path: String) -> Bool {
        let parts = path.split(separator: "/").map(String.init)
        guard parts.count >= 3, let last = parts.last, last == "arrivals" || last == "board",
              parts[parts.count - 3] == "stations" else { return false }
        return stations.isEmpty || stations.contains(parts[parts.count - 2])
    }

    /// The value of `header` on an answer this applies to: the broker's own first, then each added one it does not
    /// already name. Any other header, or one with nothing added, is the broker's.
    public func value(_ header: String, real: String?) -> String? {
        let added: [String] = switch header.lowercased() {
        case UnavailableModes.header.lowercased(): modes
        case UnavailableStops.header.lowercased(): stops
        case BoardUnavailable.header.lowercased(): board.map { [$0 == .services ? "services" : "replacement-bus"] } ?? []
        default: []
        }
        guard !added.isEmpty else { return real }
        let own = (real ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let ownKeys = Set(own.map { $0.lowercased() })
        let joined = own + added.filter { !ownKeys.contains($0.lowercased()) }
        return joined.joined(separator: ",")
    }

    /// The headers this adds to an answer, given the broker's own (`real`), for every header it names.
    public func headers(real: (String) -> String?) -> [String: String] {
        var out: [String: String] = [:]
        for name in [UnavailableModes.header, UnavailableStops.header, BoardUnavailable.header] {
            if let v = value(name, real: real(name)), v != real(name) { out[name] = v }
        }
        return out
    }

    /// The contract-2 `/board` body with `servicesUnavailable: true` when a board notice is named; any body that is not
    /// a JSON object, or with no board notice named, is returned as it came.
    public func boardBody(_ body: Data) -> Data {
        guard board != nil, var object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else { return body }
        object["servicesUnavailable"] = true
        return (try? JSONSerialization.data(withJSONObject: object)) ?? body
    }
}
