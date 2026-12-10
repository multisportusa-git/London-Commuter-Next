import Foundation

/// The persisted Labs "Look" (ADR-032, presentation brief section 3 item 3): which template (from P2 also which theme)
/// the app starts in, under the new key `labs.look.v1` (no renames, ADR-011). Only CommuterData touches UserDefaults
/// (F2): the composition root reads it (and again after every Settings › Look save: Change 295, template and theme
/// apply live) and hands the raw id to the template registry, which falls back to Commuter for anything it doesn't
/// know. The `classic` choice still applies at the next launch (`LabsFlags.isClassicRun` is fixed per run).
///
/// Stored as a dictionary, `["template": "line"]`. Reading never writes: a value that isn't a dictionary, or whose
/// `template` / `theme` isn't a string, is reported as unreadable and left where it is (as `SavedPrefs` does), and the
/// app starts in Commuter.
///
/// Change 222: `"classic": true` is the Classic option (the original screens; JB, 17 Oct). It sits beside the saved pair
/// rather than replacing `template`, so leaving Classic returns to that pair and an older build (which ignores the
/// field) still reads a valid look. It is removed, not set false, when the rider leaves Classic; a `classic` that isn't
/// a Bool makes the value unreadable.
public struct LabsLook {
    public static let key = "labs.look.v1"

    /// What the rider chose.
    public struct Choice: Equatable, Sendable {
        public var template: String?
        public var theme: String?
        /// The Classic option is chosen (Change 222). nil: not saved (read) or leave as stored (write).
        public var classic: Bool?

        public init(template: String? = nil, theme: String? = nil, classic: Bool? = nil) {
            self.template = template
            self.theme = theme
            self.classic = classic
        }
    }

    public enum Read: Equatable, Sendable {
        case absent
        case value(Choice)
        /// Something is stored but it isn't a dictionary, or a known field isn't a string (a corrupt value).
        case unreadable

        public var choice: Choice? {
            if case .value(let c) = self { return c }
            return nil
        }
    }

    private let defaults: any KeyValueStore

    public init(defaults: any KeyValueStore) {
        self.defaults = defaults
    }

    public func read() -> Read {
        guard let stored = defaults.object(forKey: Self.key) else { return .absent }
        guard let dict = stored as? [String: Any] else { return .unreadable }
        // Only the known fields are type-checked; a later build's fields, of any type, are ignored and kept.
        var choice = Choice()
        for field in Self.knownFields {
            guard let value = dict[field] else { continue }
            guard let text = value as? String else { return .unreadable }
            if field == "template" { choice.template = text } else { choice.theme = text }
        }
        if let value = dict[Self.classicField] {
            // A real boolean only: an NSNumber 0 or 1 (or 1.0) also bridges to Bool, and is a corrupt value here.
            guard CFGetTypeID(value as CFTypeRef) == CFBooleanGetTypeID(), let on = value as? Bool else { return .unreadable }
            choice.classic = on
        }
        return .value(choice)
    }

    private static let knownFields = ["template", "theme"]
    private static let classicField = "classic"

    /// The Classic option is saved (Change 222); false when absent or unreadable.
    public var isClassic: Bool { read().choice?.classic == true }

    /// The stored template id, or nil (absent or unreadable).
    public var template: String? { read().choice?.template }

    /// Saves `choice`, merged into what is stored: a nil field leaves the stored one as it is, and a later build's
    /// fields are kept (a template-only write keeps the stored theme). Over a value that isn't a dictionary at all, it
    /// starts afresh. Only the Settings row (P1) calls this.
    public func write(_ choice: Choice) {
        var dict = (defaults.object(forKey: Self.key) as? [String: Any]) ?? [:]
        if let t = choice.template { dict["template"] = t }
        if let t = choice.theme { dict["theme"] = t }
        if let c = choice.classic {
            if c { dict[Self.classicField] = true } else { dict.removeValue(forKey: Self.classicField) }
        }
        defaults.set(dict, forKey: Self.key)
    }
}
