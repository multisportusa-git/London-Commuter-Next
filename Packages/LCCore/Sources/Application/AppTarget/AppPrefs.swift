import Domain
import Foundation
import Observation

/// T6 (v4's `@AppStorage` properties in the app target, moved): the few settings screens bound straight to stored keys,
/// as one shared, observable value over the composition root's stores. v4 kept the tab order in the app's store
/// (`AppDefaults.current`, the QA scratch copy in a QA run) and the three journey switches and the map-toggle hint in
/// the standard store; the same split is kept. One instance is shared, so a change on one screen redraws the others.
@Observable
@MainActor
public final class AppPrefs {
    private let app: any KeyValueStore
    private let standard: any KeyValueStore

    public var tabOrder: String { didSet { app.set(tabOrder, forKey: TabBarItem.storageKey) } }
    public var smartStart: Bool { didSet { standard.set(smartStart, forKey: Self.smartStartKey) } }
    public var tripAutoStart: Bool { didSet { standard.set(tripAutoStart, forKey: TripAutostart.key) } }
    public var includeWalkTime: Bool { didSet { standard.set(includeWalkTime, forKey: WalkTimeSetting.key) } }
    public var hasSeenMapToggle: Bool { didSet { standard.set(hasSeenMapToggle, forKey: Self.mapToggleKey) } }

    public static let smartStartKey = "journey.smartStart"
    public static let mapToggleKey = "stationSearch.hasSeenMapToggle"

    public init(app: any KeyValueStore, standard: any KeyValueStore) {
        self.app = app; self.standard = standard
        tabOrder = app.string(forKey: TabBarItem.storageKey) ?? TabBarItem.encode(TabBarItem.defaultOrder)
        smartStart = standard.object(forKey: Self.smartStartKey) as? Bool ?? true
        tripAutoStart = standard.object(forKey: TripAutostart.key) as? Bool ?? false
        includeWalkTime = standard.object(forKey: WalkTimeSetting.key) as? Bool ?? true
        hasSeenMapToggle = standard.object(forKey: Self.mapToggleKey) as? Bool ?? false
    }
}
