import Application
import Foundation
import WidgetKit

// LC Next (PREP watch rehearsal, 10 Dec): the storage half of v4 SharedDepartureStore.swift and the cache in
// WatchConnectivityClient.swift, as a Device adapter. Keys and JSON are v4's. The group is LC Next's own:
// both apps can be on one Watch, and in v4's group each would overwrite the other's complication.
public enum AppGroupStore {
    /// Must match `com.apple.security.application-groups` in both the Watch app's and the complication's entitlements.
    public static let appGroupID = "group.com.coresf.londoncommuter.next"
    static let complicationKey = "widget.nextDeparture"
    static let cacheKey = "watch.snapshot.v1"

    private static var group: UserDefaults? { UserDefaults(suiteName: appGroupID) }

    // MARK: Watch app cache (standard defaults, as v4)

    public static func loadCache() -> WatchSnapshot? {
        guard let data = UserDefaults.standard.data(forKey: cacheKey) else { return nil }
        return try? JSONDecoder().decode(WatchSnapshot.self, from: data)
    }

    public static func saveCache(_ snapshot: WatchSnapshot) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        UserDefaults.standard.set(data, forKey: cacheKey)
    }

    // MARK: Complication hand-off (App Group)

    /// The Watch app's write, then a face refresh (v4: save + `WidgetCenter.reloadAllTimelines()`).
    public static func publish(_ snapshot: ComplicationSnapshot) {
        if let group, let data = try? JSONEncoder().encode(snapshot) {
            group.set(data, forKey: complicationKey)
        }
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// The complication's read. nil: the Watch app has never stored anything (the face says "Open app").
    public static func loadComplication() -> ComplicationSnapshot? {
        guard let group, let data = group.data(forKey: complicationKey) else { return nil }
        return try? JSONDecoder().decode(ComplicationSnapshot.self, from: data)
    }
}

/// The wall clock, read here only (Domain and Application never call `Date()`).
public enum WatchWallClock {
    public static func now() -> Date { Date() }
}
