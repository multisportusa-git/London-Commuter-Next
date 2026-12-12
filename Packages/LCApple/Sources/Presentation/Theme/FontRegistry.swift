import CoreText
import Foundation
import os

// Custom fonts (ADR-026, spec 10.1 type, presentation brief failure row 13). Fonts are a drawing concern of the UI, as
// in v4 (LC Next fix 10 Dec: the earlier `FontFiles` port and its settable global are gone). A theme ships its font files
// as its own target's resources and lists them in `Theme.fonts`; the file is found in that theme's own `Bundle.module`
// (as a theme's images and strings are). The Chassis registers them at runtime with `CTFontManagerRegisterFontsForURL`
// (process scope) when a `Look` with that theme is made, once per file however often it is asked, from any thread. A
// type role names the face by PostScript name (`FontFamily.custom`); when the face is not usable (file missing from the
// bundle, registration refused, name wrong) the role is drawn in the system font of the same text style, weight and
// fallback design, and the miss is recorded once per name (`loggedFallbacks`; Presentation writes no system log).
// Nothing here traps.

/// One font file a theme ships, and the PostScript name of the face in it.
public struct ThemeFont: Sendable, Equatable {
    public let postScriptName: String
    /// nil when the theme's bundle has no such file (the fallback is used).
    public let url: URL?

    public init(_ postScriptName: String, url: URL?) {
        self.postScriptName = postScriptName
        self.url = url
    }

    /// The file `file.ext` in `bundle` (a theme target's own `Bundle.module`), in `subdirectory`: a target's
    /// `resources: [.copy("Fonts")]` puts its files in a `Fonts` folder of the bundle, hence the default. A file that is
    /// not there gives a nil URL (the fallback is used).
    public init(_ postScriptName: String, file: String, extension ext: String = "ttf", subdirectory: String? = "Fonts", in bundle: Bundle) {
        self.init(postScriptName, url: bundle.url(forResource: file, withExtension: ext, subdirectory: subdirectory))
    }
}

/// Registers theme fonts and answers whether a face is usable. Thread-safe: registration is serialised (one CoreText
/// call per file, ever), and the availability cache is guarded by a short lock that is never held while CoreText runs.
/// It has no settable dependency: CoreText unless a test passes its own `register`/`lookup` to its own instance.
public final class FontRegistry: @unchecked Sendable {
    // @unchecked: every stored property is immutable; the mutable state sits behind `state` (OSAllocatedUnfairLock,
    // held only for dictionary reads and writes) and registration behind `registering` (a recursive lock, so a
    // re-entrant call can never deadlock or trap).

    /// What happened to one font file.
    public enum Outcome: Sendable, Equatable {
        /// Registered now.
        case registered
        /// CoreText already had it (registered earlier in this process).
        case alreadyAvailable
        /// No file: the theme's bundle lacks it. The fallback is used.
        case missingFile
        /// CoreText refused it (not a font, damaged). The fallback is used.
        case failed
    }

    /// The answer of one registration call.
    public struct Registration: Sendable, Equatable {
        public let ok: Bool
        /// The face is already there (CoreText's `alreadyRegistered` / `duplicatedName`): success, not failure.
        public let alreadyRegistered: Bool
        public init(ok: Bool, alreadyRegistered: Bool) { self.ok = ok; self.alreadyRegistered = alreadyRegistered }
    }

    /// The app's registry (`TypeRole.font` asks it): CoreText, built with no outside input.
    public static let shared = FontRegistry()

    private struct State {
        /// By file (its path, or "missing:<name>" with no URL).
        var outcomes: [String: Outcome] = [:]
        /// By PostScript name.
        var available: [String: Bool] = [:]
        /// Bumped by every successful registration; a lookup that started before one is not cached.
        var generation = 0
        var logged: [String: Int] = [:]
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let registering = NSRecursiveLock()
    private let registerFile: @Sendable (URL) -> Registration
    private let lookup: @Sendable (String) -> Bool

    /// `register` and `lookup` default to CoreText; tests pass their own.
    public init(register: @escaping @Sendable (URL) -> Registration = FontRegistry.coreTextRegister,
                lookup: @escaping @Sendable (String) -> Bool = FontRegistry.coreTextHasFace) {
        self.registerFile = register
        self.lookup = lookup
    }

    /// Registers each file once; returns each face's outcome by PostScript name. Safe to call again and from any thread.
    @discardableResult
    public func register(_ fonts: [ThemeFont]) -> [String: Outcome] {
        registering.lock()
        defer { registering.unlock() }
        var result: [String: Outcome] = [:]
        for font in fonts {
            let key = Self.key(font)
            if let known = state.withLock({ $0.outcomes[key] }) {
                result[font.postScriptName] = known
                continue
            }
            let outcome: Outcome
            if let url = font.url, FileManager.default.fileExists(atPath: url.path) {
                let r = registerFile(url)
                outcome = r.ok ? .registered : (r.alreadyRegistered ? .alreadyAvailable : .failed)
            } else {
                outcome = .missingFile
            }
            state.withLock { s in
                s.outcomes[key] = outcome
                if outcome == .registered || outcome == .alreadyAvailable {
                    s.generation += 1
                    s.available = s.available.filter { $0.value }
                    // A lookup before registration (an early body) must not spend the one record (review SHOULD 6).
                    s.logged[font.postScriptName] = nil
                } else {
                    Self.markLogged(&s, font.postScriptName)
                }
            }
            result[font.postScriptName] = outcome
        }
        return result
    }

    /// The outcome of `font`'s file, nil until it has been registered.
    public func outcome(for font: ThemeFont) -> Outcome? {
        state.withLock { $0.outcomes[Self.key(font)] }
    }

    /// Whether the face `postScriptName` can be drawn; false is recorded once per name.
    public func isAvailable(_ postScriptName: String) -> Bool {
        let (cached, generation) = state.withLock { ($0.available[postScriptName], $0.generation) }
        if let cached { return cached }
        let found = lookup(postScriptName)
        state.withLock { s in
            if s.generation == generation { s.available[postScriptName] = found }
            if !found { Self.markLogged(&s, postScriptName) }
        }
        return found
    }

    /// How often each name's fallback was recorded (once each, by design).
    public var loggedFallbacks: [String: Int] { state.withLock { $0.logged } }

    private static func markLogged(_ s: inout State, _ name: String) {
        if s.logged[name] == nil { s.logged[name] = 1 }
    }

    private static func key(_ font: ThemeFont) -> String {
        font.url.map { $0.standardizedFileURL.path } ?? "missing:\(font.postScriptName)"
    }

    /// Whether a refused registration's CoreText error means the face is already there: the same file registered
    /// (`alreadyRegistered`) or a face of the same name already present (`duplicatedName`). Either is usable.
    public static func alreadyThere(errorCode: Int) -> Bool {
        errorCode == CTFontManagerError.alreadyRegistered.rawValue || errorCode == CTFontManagerError.duplicatedName.rawValue
    }

    /// CoreText registration, process scope.
    public static let coreTextRegister: @Sendable (URL) -> Registration = { url in
        var error: Unmanaged<CFError>?
        if CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error) {
            return Registration(ok: true, alreadyRegistered: false)
        }
        let code = error.map { CFErrorGetCode($0.takeRetainedValue()) } ?? 0
        return Registration(ok: false, alreadyRegistered: alreadyThere(errorCode: code))
    }

    /// Whether CoreText has a face with exactly this PostScript name (it substitutes another face for an unknown name,
    /// so the name is compared).
    public static let coreTextHasFace: @Sendable (String) -> Bool = { name in
        guard !name.isEmpty else { return false }
        let font = CTFontCreateWithName(name as CFString, 12, nil)
        return (CTFontCopyPostScriptName(font) as String) == name
    }
}
