import Foundation

/// The persisted "Look" (ADR-032, presentation brief section 3 item 3): which template and theme the app draws in, under the
/// key `labs.look.v1` (no renames, ADR-011: the name is older than the Labs switches' removal, and an upgrading rider's choice
/// stays readable). The composition root reads it (and again after every Settings › Look save: Change 295, template and theme
/// apply live) and hands the raw ids to the registries, which fall back to their defaults for anything they don't know.
///
/// Stored as a dictionary, `["template": "line", "theme": "wayfinder"]`. Reading never writes: a value that isn't a
/// dictionary, or whose `template` / `theme` isn't a string, is reported as unreadable and left where it is (as `SavedPrefs`
/// does), and the app starts in the default look. Fields this build doesn't know (a later build's; an older build's
/// `classic`, the dropped original screens) are ignored and kept.
public struct LabsLook {
    public static let key = "labs.look.v1"

    /// What the rider chose.
    public struct Choice: Equatable, Sendable {
        public var template: String?
        public var theme: String?

        public init(template: String? = nil, theme: String? = nil) {
            self.template = template
            self.theme = theme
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
        return .value(choice)
    }

    private static let knownFields = ["template", "theme"]

    /// The stored template id, or nil (absent or unreadable).
    public var template: String? { read().choice?.template }

    /// Saves `choice`, merged into what is stored: a nil field leaves the stored one as it is, and a later build's
    /// fields are kept (a template-only write keeps the stored theme). Over a value that isn't a dictionary at all, it
    /// starts afresh. Only the Settings row (P1) calls this.
    public func write(_ choice: Choice) {
        var dict = (defaults.object(forKey: Self.key) as? [String: Any]) ?? [:]
        if let t = choice.template { dict["template"] = t }
        if let t = choice.theme { dict["theme"] = t }
        defaults.set(dict, forKey: Self.key)
    }
}
