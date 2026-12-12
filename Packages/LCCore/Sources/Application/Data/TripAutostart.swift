import Foundation

/// A134: whether the Commute tab's "Track" action starts the trip session directly (true) or opens a pre-board
/// preview first (false, the default). Missing key or a non-Bool value reads as false — the safe default keeps the
/// preview step unless the rider explicitly enables direct start. A launch argument (`-trip.autoStart YES`) sits in the
/// argument domain as a String, so "yes"/"true"/"1" (any case) read as true.
public enum TripAutostart {
    public static let key = "trip.autoStart"

    /// The saved setting. Missing key or damaged value → false; launch-argument strings parse.
    public static func read(_ defaults: any KeyValueStore) -> Bool {
        switch defaults.object(forKey: key) {
        case nil: return false
        case let b as Bool: return b
        case let s as String: return ["yes", "true", "1"].contains(s.lowercased())
        default: return false
        }
    }

    /// Persists the setting (only the Settings toggle calls this).
    public static func write(_ on: Bool, to defaults: any KeyValueStore) {
        defaults.set(on, forKey: key)
    }
}
