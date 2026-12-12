import Foundation

/// R208: the broker's `/arrivals` names a part of a hub that failed (a child station, the hub's National Rail board) in
/// the `X-Unavailable-Modes` header ("dlr,national-rail"), because the body is the bare array every build reads. A list
/// with a whole mode missing must say so ("DLR times unavailable"), never look complete.
public enum UnavailableModes {
    public static let header = "X-Unavailable-Modes"

    /// The mode ids in the header, lowercased, in order, once each; [] for none or a blank header.
    public static func parse(_ raw: String?) -> [String] {
        var seen = Set<String>()
        return (raw ?? "").split(separator: ",").compactMap { part in
            let mode = part.trimmingCharacters(in: .whitespaces).lowercased()
            guard !mode.isEmpty, mode.count <= 40, seen.insert(mode).inserted else { return nil }
            return mode
        }
    }

    /// The failed modes the caller asked for: all of them when it asked for every mode (`asked` nil or blank), else
    /// those in its comma list ("rail" asks for National Rail).
    public static func missing(_ failed: [String], asked: String?) -> [String] {
        let wanted = Set(parse(asked))
        guard !wanted.isEmpty else { return failed }
        return failed.filter { wanted.contains($0) || ($0 == "national-rail" && wanted.contains("rail")) }
    }

    /// "DLR times unavailable", "DLR and National Rail times unavailable"; nil for none.
    public static func notice(_ modes: [String]) -> String? {
        let names = modes.map(label)
        guard let last = names.last else { return nil }
        let list = names.count == 1 ? last : names.dropLast().joined(separator: ", ") + " and " + last
        return list + " times unavailable"
    }

    /// The broker's own words for a mode (`internal/arrivals.modeLabel`).
    public static func label(_ mode: String) -> String {
        switch mode {
        case "tube": "Tube"
        case "dlr": "DLR"
        case "overground": "Overground"
        case "elizabeth-line": "Elizabeth line"
        case "tram": "Tram"
        case "bus": "Bus"
        case "river-bus": "River bus"
        case "national-rail": "National Rail"
        default: mode
        }
    }
}

/// R316: the TfL stop ids a hub's arrivals could not fetch (`X-Unavailable-Stops`, comma list). With them named, the
/// stops that answered keep their rows; without (an older broker, a mode that failed whole) the answer is refused as R208
/// has it.
public enum UnavailableStops {
    public static let header = "X-Unavailable-Stops"

    /// The stop ids in the header, in order, once each; [] for none or a blank header. An id longer than 64 characters
    /// is no id (the same bound the broker puts on the ones it takes).
    public static func parse(_ raw: String?) -> [String] {
        var seen = Set<String>()
        return (raw ?? "").split(separator: ",").compactMap { part in
            let id = part.trimmingCharacters(in: .whitespaces)
            guard !id.isEmpty, id.count <= 64, seen.insert(id).inserted else { return nil }
            return id
        }
    }
}

/// R212: `X-Board-Unavailable` on a National Rail `/arrivals`. The empty list the body carries is not "no departures":
/// Darwin has no board for the station ("services"), or only rail replacement buses run ("replacement-bus").
public enum BoardUnavailable: Equatable, Sendable {
    case services, replacementBus

    public static let header = "X-Board-Unavailable"

    public static func parse(_ raw: String?) -> BoardUnavailable? {
        switch (raw ?? "").trimmingCharacters(in: .whitespaces).lowercased() {
        case "services": .services
        case "replacement-bus": .replacementBus
        default: nil
        }
    }

    /// The line a legacy board shows above its rows.
    public var notice: String {
        switch self {
        case .services: "National Rail has no board for this station right now"
        case .replacementBus: "Only rail replacement buses are running"
        }
    }

    /// This notice and the modes notice (R208), each once, in one line; nil when neither.
    public static func joined(_ board: BoardUnavailable?, _ modes: String?) -> String? {
        switch (board?.notice, modes) {
        case (let a?, let b?): a == b ? a : "\(a); \(b)"
        case (let a?, nil): a
        case (nil, let b?): b
        case (nil, nil): nil
        }
    }
}
