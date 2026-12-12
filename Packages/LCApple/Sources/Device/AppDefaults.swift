import Application
import Domain
import Foundation

/// K81 audit PREF-4: the prefs behind every value that is not a commute key or an AppSettings key: the glyph colour choice,
/// the saved Look, the notice choices. A launch from the home screen uses the rider's own (`.standard`).
/// A QA launch (`DebugLaunch.isQASession`: any `-qa*`, `-template`, `-theme`, `-now`, `-replay` argument) gets the
/// settings scratch (R277), seeded from the rider's values: a Settings toggle in a QA run (Look, Labs, glyph colours) then
/// never reaches JB's prefs. Before this, a QA run's Look and Labs picks were saved to the phone (the audit's PREF-1/PREF-2:
/// glyph colour 'theme', every new screen switched off).
public enum AppDefaults {
    /// The prefs `launch` should use. `-qaResume` keeps the run's scratch; any other QA launch starts it again from `defaults`.
    public static func resolve(launch: DebugLaunch, defaults: UserDefaults = .standard,
                               domain: String = Bundle.main.bundleIdentifier ?? "", once: Bool = false,
                               scratchSuite: String = SavedPrefs.qaSettingsScratchSuite) -> UserDefaults {
        SavedPrefs.settingsStore(for: defaults, domain: domain, qaSession: launch.isQASession,
                                 resume: launch.resumesQASession, once: once, scratchSuite: scratchSuite)
    }

    /// This process's prefs, chosen once (every store shares one scratch, so what a QA run writes it also reads back). A
    /// release build never has a QA launch argument to read: always the rider's.
    public static let current: any KeyValueStore = {
        #if DEBUG
        return resolve(launch: .current, once: true)
        #else
        return standard
        #endif
    }()

    /// The rider's own prefs.
    public static let standard: any KeyValueStore = UserDefaults.standard

    /// The commute keys' store: a QA run works on a scratch copy of them (R277; `-qaResume` keeps the run's). Opened once,
    /// when the app's graph is built.
    public static func commute(_ launch: DebugLaunch) -> any KeyValueStore {
        #if DEBUG
        return SavedPrefs.commuteStore(for: .standard, qaSession: launch.isQASession, resume: launch.resumesQASession)
        #else
        return standard
        #endif
    }
}
