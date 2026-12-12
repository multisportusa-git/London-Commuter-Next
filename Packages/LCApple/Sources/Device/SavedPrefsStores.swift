import Application
import Domain
import Foundation

/// Device: which UserDefaults suite a run uses (QA scratch suites), moved out of SavedPrefs (trial T3).
extension SavedPrefs {

    /// R277: where a QA run's commute values live (never the rider's prefs).
    public static let qaScratchSuite = "com.coresf.londoncommuter.qa-scratch"
    /// R277 (review): where a QA run's app settings live (last station, route, appearance, saved lists).
    public static let qaSettingsScratchSuite = "com.coresf.londoncommuter.qa-scratch.settings"
    /// Set in a scratch once it is seeded, so a `-qaResume` relaunch keeps what the run did.
    static let qaSeededKey = "qa.scratch.seeded"

    /// The store a commute session reads and writes. A QA run (`DebugLaunch.isQASession`: any QA launch argument) gets
    /// a scratch copy of the rider's `commute.*` keys: a flip, a detour, a pin, "evening reverses", a saved route or the
    /// migration flag it writes never reach JB's prefs. The scratch starts again from the rider's values at each QA
    /// launch, except a `-qaResume` relaunch (the protocol's "app killed mid-leg"), which keeps it. Every other session
    /// gets `defaults` itself.
    public static func commuteStore(for defaults: UserDefaults, qaSession: Bool, resume: Bool = false,
                                    scratchSuite: String = qaScratchSuite) -> UserDefaults {
        guard qaSession else { return defaults }
        let seed = defaults.dictionaryRepresentation().filter { $0.key.hasPrefix("commute.") }
        return scratch(scratchSuite, seed: seed, resume: resume) ?? ephemeral(seed: seed)
    }

    /// `commuteStore` for `AppSettings`: the scratch is seeded with every key of the rider's own prefs domain
    /// (`domain`, the app's bundle id), so a QA run's station, route, period or appearance change is never saved.
    public static func settingsStore(for defaults: UserDefaults, domain: String, qaSession: Bool, resume: Bool = false,
                                     once: Bool = false, scratchSuite: String = qaSettingsScratchSuite) -> UserDefaults {
        guard qaSession else { return defaults }
        let seed = defaults.persistentDomain(forName: domain) ?? [:]
        return scratch(scratchSuite, seed: seed, resume: resume, once: once) ?? ephemeral(seed: seed)
    }

    /// Suites seeded by this process (K81 audit PREF-4 review): AppSettings, AppDefaults and RecentStations share one settings
    /// scratch; whichever opens it second with `once` keeps what the first seeded and wrote.
    nonisolated(unsafe) private static var seededThisProcess = Set<String>()
    private static let seededLock = NSLock()

    /// A QA session whose named scratch will not open (K81 audit PREF-4): a throwaway store of its own, seeded the same,
    /// never the rider's prefs. The name is unique, so nothing it holds outlives the run.
    static func ephemeral(seed: [String: Any]) -> UserDefaults {
        let name = "com.coresf.londoncommuter.qa-scratch.ephemeral.\(UUID().uuidString)"
        // A unique name never opens as nil (only the bundle id and the global domain do); the last fallback is unreachable.
        let store = UserDefaults(suiteName: name) ?? UserDefaults(suiteName: name + ".2") ?? .standard
        store.removePersistentDomain(forName: name)
        for (key, value) in seed { store.set(value, forKey: key) }
        return store
    }

    /// The scratch suite, seeded with `seed` unless this is a resume of a run that already seeded it. nil only if the
    /// suite cannot open: the names are fixed and are neither the app's own domain nor the global one.
    private static func scratch(_ name: String, seed: [String: Any], resume: Bool, once: Bool = false) -> UserDefaults? {
        guard let scratch = UserDefaults(suiteName: name) else { return nil }
        seededLock.lock()
        defer { seededLock.unlock() }
        if resume, scratch.bool(forKey: qaSeededKey) { seededThisProcess.insert(name); return scratch }
        if once, seededThisProcess.contains(name), scratch.bool(forKey: qaSeededKey) { return scratch }
        seededThisProcess.insert(name)
        scratch.removePersistentDomain(forName: name)
        for (key, value) in seed { scratch.set(value, forKey: key) }
        scratch.set(true, forKey: qaSeededKey)
        return scratch
    }
}
