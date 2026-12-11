import Application
import Domain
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

    public static func loadCache() -> WatchSnapshot? { loadCache(from: .standard) }

    public static func saveCache(_ snapshot: WatchSnapshot) { saveCache(snapshot, to: .standard) }

    // The store is a parameter here so a test can use its own (the app's standard defaults and App Group are not a
    // test's to write); the key and the JSON are decided in these functions only.
    static func loadCache(from defaults: UserDefaults) -> WatchSnapshot? {
        guard let data = defaults.data(forKey: cacheKey) else { return nil }
        return try? JSONDecoder().decode(WatchSnapshot.self, from: data)
    }

    static func saveCache(_ snapshot: WatchSnapshot, to defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        defaults.set(data, forKey: cacheKey)
    }

    // MARK: Complication hand-off (App Group)

    /// The Watch app's write, then a face refresh (v4: save + `WidgetCenter.reloadAllTimelines()`).
    public static func publish(_ snapshot: ComplicationSnapshot) {
        if let group { store(snapshot, in: group) }
        WidgetCenter.shared.reloadAllTimelines()
    }

    static func store(_ snapshot: ComplicationSnapshot, in group: UserDefaults) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        group.set(data, forKey: complicationKey)
    }

    /// The complication's read. nil: the Watch app has never stored anything (the face says "Open app").
    public static func loadComplication() -> ComplicationSnapshot? {
        group.flatMap { loadComplication(from: $0) }
    }

    static func loadComplication(from group: UserDefaults) -> ComplicationSnapshot? {
        guard let data = group.data(forKey: complicationKey) else { return nil }
        return try? JSONDecoder().decode(ComplicationSnapshot.self, from: data)
    }
}

/// The wall clock, read here only (Domain and Application never call `Date()`).
/// Never inlined, so a Release build keeps the reading here too (as `Clock.formatter`).
public enum WatchWallClock {
    @inline(never) public static func now() -> Date { Date() }
}

extension WatchQA {
    /// This run's `-qaWatch...` arguments (DEBUG); nil in a release build.
    @inline(never) public static func process() -> WatchQA? {
        #if DEBUG
        return WatchQA(arguments: ProcessInfo.processInfo.arguments)
        #else
        return nil
        #endif
    }
}
