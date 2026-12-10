import Domain
import Foundation

/// Reading and writing what the rider saved by hand (Home, Work, saved
/// stations and routes) so that nothing the app does on its own can lose it
/// (robustness ledger R18, R19; JB's standing rule: never change the saved
/// Home/Work).
///
/// - An unreadable value is not the same as no value: it is left where it
///   is, and a copy is kept under `<key>.unreadable`.
/// - A write that fails to encode keeps what was saved; only the rider
///   clearing a value (writing nil) removes it.
/// - A saved list loses only the entries it can't read, and the original is
///   copied to `<key>.backup` before anything can write over it.
/// - The build-10 migration runs once, and only on a phone that never saved
///   a Home or Work.
public enum SavedPrefs {

    static let build10MigrationKey = "commute.build10Migrated"
    public enum Read<T> {
        case absent
        case value(T)
        /// Something is stored but doesn't decode (a corrupt value, or one
        /// written by a newer build): the raw text, to keep.
        case unreadable(String)

        public var value: T? {
            if case .value(let v) = self { return v }
            return nil
        }
    }

    /// A JSON string value, as `CommuteStore` stores it.
    public static func read<T: Decodable>(_ type: T.Type, key: String, in defaults: any KeyValueStore) -> Read<T> {
        guard let stored = defaults.object(forKey: key) else { return .absent }
        guard let json = stored as? String else { return .unreadable(String(describing: stored)) }
        guard let data = json.data(using: .utf8), let value = try? JSONDecoder().decode(type, from: data) else {
            return .unreadable(json)
        }
        return .value(value)
    }

    /// Keeps the first unreadable copy under `<key>.unreadable`; a later one
    /// never replaces it. R278: a later, different one is kept beside it under
    /// `<key>.unreadable.latest` (the newest replaces the previous newest), so
    /// a second loss is not lost.
    public static func keepUnreadable(_ raw: String, key: String, in defaults: any KeyValueStore) {
        let copy = key + ".unreadable"
        guard let first = defaults.object(forKey: copy) else {
            defaults.set(raw, forKey: copy)
            return
        }
        guard (first as? String) != raw, defaults.string(forKey: copy + ".latest") != raw else { return }
        defaults.set(raw, forKey: copy + ".latest")
    }

    /// nil removes the value (the rider cleared it). A value that won't
    /// encode leaves what is stored and returns false. While a QA launch
    /// argument supplies the value (`launchOverride`), nothing is written:
    /// the session's value never replaces the rider's saved one.
    @discardableResult
    public static func write<T: Encodable>(_ value: T?, key: String, in defaults: any KeyValueStore,
                                           launchOverride: Bool = false) -> Bool {
        guard !launchOverride else { return false }
        guard let value else {
            defaults.removeObject(forKey: key)
            return true
        }
        guard let data = try? JSONEncoder().encode(value), let json = String(data: data, encoding: .utf8) else {
            return false
        }
        defaults.set(json, forKey: key)
        return true
    }


    /// True once, on a phone where neither `commute.home` nor `commute.work`
    /// was ever written; every later call is false. A Home or Work that is
    /// stored but unreadable counts as saved: the migration never runs over
    /// it, and clearing Home later never brings an old station back.
    public static func shouldRunBuild10Migration(in defaults: any KeyValueStore) -> Bool {
        guard !defaults.bool(forKey: build10MigrationKey) else { return false }
        defaults.set(true, forKey: build10MigrationKey)
        return defaults.object(forKey: "commute.home") == nil && defaults.object(forKey: "commute.work") == nil
    }

    /// A list stored as JSON data (`savedStations`, `savedRoutes`). Entries
    /// that don't decode are left out; if any were (or the whole value is
    /// unreadable), the stored data is copied to `<key>.backup` first, once.
    public static func readList<T: Decodable>(_ type: T.Type, key: String, in defaults: any KeyValueStore) -> [T] {
        guard let data = defaults.data(forKey: key) else { return [] }
        let entries = try? JSONDecoder().decode([Lossy<T>].self, from: data)
        let items = entries?.compactMap(\.value) ?? []
        if entries == nil || items.count != entries?.count {
            // R244: the first backup is never replaced; a later, different loss is kept beside it as the newest.
            let backup = key + ".backup"
            if let first = defaults.data(forKey: backup) {
                if first != data, defaults.data(forKey: backup + ".latest") != data { defaults.set(data, forKey: backup + ".latest") }
            } else {
                defaults.set(data, forKey: backup)
            }
        }
        return items
    }

    /// R244: the restore path for a saved list that lost entries. The readable entries of the newest backup
    /// (`<key>.backup.latest`), else of the first (`<key>.backup`); nil when there is none or nothing in it reads. It writes
    /// nothing: the caller (the rider, in a restore action) decides what to save.
    public static func restoreList<T: Decodable>(_ type: T.Type, key: String, in defaults: any KeyValueStore) -> [T]? {
        for backup in [key + ".backup.latest", key + ".backup"] {
            guard let data = defaults.data(forKey: backup),
                  let entries = try? JSONDecoder().decode([Lossy<T>].self, from: data) else { continue }
            let items = entries.compactMap(\.value)
            if !items.isEmpty { return items }
        }
        return nil
    }

    /// Coordinates for a saved station that has none, from search results:
    /// only from the same station (same id). A station elsewhere with the same
    /// name ("Rainham" in Essex for "Rainham" in Kent) never moves it. The
    /// saved name and id are kept.
    public static func coordinateMatch(for station: Station, in found: [Station]) -> Station? {
        guard let match = found.first(where: { $0.id == station.id && $0.lat != nil && $0.lon != nil }) else {
            return nil
        }
        var fixed = station
        fixed.modes = station.modes ?? match.modes
        fixed.lat = match.lat
        fixed.lon = match.lon
        return fixed
    }

    /// R283 (Change 201): what to save after a coordinate lookup that awaited the broker. Only the same station as is saved
    /// NOW (the rider may have changed or cleared Home meanwhile), and only while it still has no coordinates; only the
    /// coordinates (and missing modes) are added to what is saved now. nil: change nothing.
    public static func applyingCoordinates(_ fixed: Station?, to current: Station?) -> Station? {
        guard let fixed, let current, current.id == fixed.id, current.coordinate == nil,
              let lat = fixed.lat, let lon = fixed.lon else { return nil }
        var out = current
        out.lat = lat
        out.lon = lon
        out.modes = current.modes ?? fixed.modes
        return out
    }

    private struct Lossy<T: Decodable>: Decodable {
        let value: T?
        init(from decoder: Decoder) throws { value = try? T(from: decoder) }
    }
}
