import Foundation

/// Client-side tidy-up of station search results. TfL's search returns
/// every stop point matching the text: a station "hub" plus each bus stop
/// letter under the same name (e.g. six "Liverpool Street Station" bus
/// stops), river piers, and National Rail stations anywhere in Britain
/// ("Liver" -> Liverpool Lime Street). Newer brokers already clean this
/// and send `modes`; this also handles an older broker by reading the
/// TfL id prefix.
public enum StationSearchCleanup: Sendable {
    // "bus" added alongside Settings' transit-mode toggles: the broker
    // now includes bus stops in search results (internal/stations.
    // boardModes), and this client-side list gates which results even
    // reach the screen, so it has to stay a superset of the broker's own
    // list or a mode the broker just started sending would be silently
    // dropped here again.
    private static let boardModes = ["tube", "elizabeth-line", "overground", "dlr", "tram", "bus"]
    private static let suffixes = [" Underground Station", " DLR Station", " Rail Station", " Tram Stop", " Station"]

    public static func isNationalRailCRS(_ id: String) -> Bool {
        id.count == 3 && id.allSatisfy { $0.isASCII && $0.isUppercase }
    }

    public static func displayName(_ raw: String) -> String {
        let shouted = isShouted(raw)
        for suffix in suffixes {
            let tail = shouted ? suffix.uppercased() : suffix
            if raw.hasSuffix(tail) {
                let rest = String(raw.dropLast(tail.count))
                return shouted ? titleCased(rest) : rest
            }
        }
        return shouted ? titleCased(raw) : raw
    }

    /// R65: TfL sends a DLR short-working's destination in capitals ("CANNING TOWN"). A name that is wholly upper case
    /// and has more than one word, or at least four letters, is drawn like the other names ("Canning Town"). Mixed case
    /// is left alone, as are short single words ("DLR").
    static func isShouted(_ name: String) -> Bool {
        let letters = name.filter(\.isLetter)
        return !letters.isEmpty && letters == letters.uppercased() && letters != letters.lowercased()
            && (letters.count >= 4 || name.contains(" "))
    }

    /// Each word with its first letter upper case and the rest lower ("KING'S CROSS" -> "King's Cross"); a word with
    /// a digit ("T5") is kept as it is.
    static func titleCased(_ name: String) -> String {
        name.split(separator: " ", omittingEmptySubsequences: false).map { word -> String in
            if word.contains(where: \.isNumber) { return String(word) }
            var out = "", startOfWord = true
            for ch in word {
                out += startOfWord ? String(ch) : String(ch).lowercased()
                startOfWord = !ch.isLetter && ch != "'" && ch != "\u{2019}"
            }
            return out
        }.joined(separator: " ")
    }

    /// True when a progress stop's name is an unresolved raw TIPLOC or CRS code — the broker sent the
    /// stop's id directly as its name because it could not look up a human name.
    /// Requires name == id: a resolved name (even if all-caps, e.g. "CHARLTON" with id "CTN") differs from
    /// its id and is therefore never masked — safety-floor: never hide a name the broker resolved.
    public static func isRawCode(name: String, id: String) -> Bool {
        guard name == id else { return false }
        let s = name.trimmingCharacters(in: .whitespaces)
        guard s.count >= 3, s.count <= 8 else { return false }
        return s.allSatisfy { $0.isASCII && $0.isLetter && $0.isUppercase }
    }

    /// A stop or station name as the trip screens draw and speak it (R48, Change 125: the board's rule, "West Ham
    /// Underground Station" -> "West Ham"); a name that would be left blank is kept as it is.
    public static func shownName(_ name: String) -> String {
        let s = displayName(name)
        return s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? name : s
    }

    /// Whether a result has a departure board at all.
    public static func isBoardStation(_ s: Station) -> Bool {
        if isNationalRailCRS(s.id) { return true }
        if let modes = s.modes { return modes.contains { boardModes.contains($0) } }
        // Older broker (no modes): bus stops are 490…/400…, piers 930G….
        return !(s.id.hasPrefix("490") || s.id.hasPrefix("400") || s.id.hasPrefix("930G"))
    }

    /// The legacy station list's tidy-up (Change 229): rows with a board that `include` lets through, names cleaned,
    /// a station named twice shown once (the hub kept). Every other field stays: before, each row was rebuilt from id,
    /// name and modes alone, so a bus stop lost its letter and "towards" and the second side of a road, sharing the
    /// name, was dropped as a duplicate, leaving one side that may be the wrong way.
    public static func tidy(_ raw: [Station], include: (Station) -> Bool) -> [Station] {
        var out: [Station] = []
        var index: [String: Int] = [:]
        for s in raw where isBoardStation(s) && include(s) {
            let cleaned = s.named(displayName(s.name))
            let side = [s.stopLetter, s.towards].compactMap { $0 }.joined(separator: "|").lowercased()
            let key = cleaned.name.lowercased() + (isNationalRailCRS(s.id) ? "#nr" : "") + (side.isEmpty ? "" : "#" + side)
            if let i = index[key] {
                if s.id.hasPrefix("HUB") && !out[i].id.hasPrefix("HUB") { out[i] = cleaned }
                continue
            }
            index[key] = out.count
            out.append(cleaned)
        }
        return out
    }
}

/// The Find a Station sheet's rows under Settings > Transit Modes.
extension StationSearchCleanup {
    /// Whether a result matches Settings' enabled transit modes (`enabledModes`, the app's tokens: "rail" is the broker's
    /// "national-rail"). A result with no `modes` field at all (older broker) always matches, the same lenient fallback
    /// `isBoardStation` above takes: there's nothing here to filter against.
    static func matches(_ s: Station, enabledModes: Set<String>) -> Bool {
        let enabledTokens = Set(enabledModes.map { $0 == "rail" ? "national-rail" : $0 })
        if isNationalRailCRS(s.id) { return enabledTokens.contains("national-rail") }
        guard let modes = s.modes else { return true }
        return !Set(modes).isDisjoint(with: enabledTokens)
    }

    /// Change 229: `tidy`, which keeps each bus stop's letter and "towards" and both sides of a road (rebuilding rows
    /// from id, name and modes lost the side, and dropped the second side as a duplicate of the first, so the one left
    /// could be the wrong way).
    public static func clean(_ raw: [Station], enabledModes: Set<String>) -> [Station] {
        tidy(raw) { matches($0, enabledModes: enabledModes) }
    }
}

extension Station {
    /// The same station under another name, every other field kept.
    func named(_ name: String) -> Station {
        var s = Station(id: id, name: name, modes: modes, lat: lat, lon: lon, distanceM: distanceM, kind: kind)
        s.lines = lines
        s.stopLetter = stopLetter
        s.towards = towards
        s.heading = heading
        return s
    }
}

/// Station names as the commute screens show them.
public func lcDisplayName(_ name: String) -> String {
    StationSearchCleanup.displayName(name)
}
