import Foundation

/// The name a station is shown under. A provider id ("940GZZLUALD", "CTN", "HUBKGX") is never a name (KL5: an Aldgate board's
/// header said "940GZZLUALD"): when the name handed over is blank, is the id itself or has the shape of one, the app's own
/// station list gives the place's name as the board draws it ("Aldgate"); a place it does not know is named plainly.
public enum StationDisplayName {
    /// What a place the app cannot name is called, rather than its id.
    public static let unknown = "This station"

    /// Whether `name` is a placeholder for `id`: blank, the id itself, or an id-shaped code (NaPTAN 490/400, TfL 940G/930G, rail
    /// 910G, a hub). Real names have spaces or lower-case letters, which ids never do.
    public static func isPlaceholder(_ name: String, for id: String) -> Bool {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if n.isEmpty { return true }
        if n.caseInsensitiveCompare(id.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame { return true }
        guard n.range(of: "^[A-Z0-9]+$", options: .regularExpression) != nil else { return false }
        return ["940G", "930G", "910G", "490", "400", "HUB"].contains { n.hasPrefix($0) }
    }

    /// `name` when it is a real name; else the station list's name for `id`; else `unknown`. Never the id.
    public static func shown(name: String, id: String, gazetteer: StationGazetteer?) -> String {
        guard isPlaceholder(name, for: id) else { return name }
        let key = id.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty,
           let entry = gazetteer?.entries.first(where: { $0.id == key || $0.ids?.contains(key) == true }),
           let first = entry.names.first {
            let shown = StationSearchCleanup.shownName(first)
            if !isPlaceholder(shown, for: key) { return shown }
        }
        return unknown
    }
}
