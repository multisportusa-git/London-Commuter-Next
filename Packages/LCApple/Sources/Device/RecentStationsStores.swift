import Application
import Domain
import Foundation

/// Device: which UserDefaults the recents live in.
extension RecentStations {
    public static let standard = RecentStations(defaults: UserDefaults.standard)

    /// The recents a session reads and writes (Change 244, R277): a QA launch gets the settings scratch (seeded with the
    /// rider's whole prefs domain, so it starts from their recents) and never writes `find.recentStations` into theirs.
    /// `resume: true`: `AppSettings` has already seeded the scratch at launch; this must not wipe what it wrote.
    public static func session(defaults: UserDefaults, domain: String,
                               qaSession: Bool, scratchSuite: String = SavedPrefs.qaSettingsScratchSuite) -> RecentStations {
        RecentStations(defaults: SavedPrefs.settingsStore(for: defaults, domain: domain, qaSession: qaSession, resume: true,
                                                          scratchSuite: scratchSuite))
    }

    /// The app's own: the rider's prefs and this app's domain, read here (a default argument would be read in the caller).
    public static func session(qaSession: Bool) -> RecentStations {
        session(defaults: .standard, domain: Bundle.main.bundleIdentifier ?? "", qaSession: qaSession)
    }

    /// A store of its own, apart from the app's, emptied (tests); nil when the suite cannot be made.
    public static func suite(_ suiteName: String) -> RecentStations? {
        guard let d = UserDefaults(suiteName: suiteName) else { return nil }
        d.removePersistentDomain(forName: suiteName)
        return RecentStations(defaults: d)
    }
}
