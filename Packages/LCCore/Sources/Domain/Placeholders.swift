import Foundation

// Placeholders are missing values (ledger R11, data spike 14 Oct).
//
// Where TfL has no value it often sends a stand-in instead of leaving the key out, and the app drew the stand-in as
// data: the string "null" for a bus stop's platformName or towards (Repository Road, 490015312W), "Platform
// Unknown" on 33 of 48 Overground rows at Highbury, a tube row with no destinationName at all, a direction that is
// null or "" for the trains that end here. Every field that reaches a screen goes through here first: a
// placeholder is missing (nil, or "" where the field is a plain String), and a missing value is never drawn.

public enum Placeholder: Sendable {
    /// What a feed writes when it means "nothing": compared lower-case, whole string.
    private static let words: Set<String> = [
        "", "null", "(null)", "<null>", "nil", "none", "undefined", "unknown", "n/a", "-", "--", "\u{2013}", "\u{2014}",
    ]

    /// True for a value that is no value.
    public static func isMissing(_ raw: String?) -> Bool { clean(raw) == nil }

    /// The value trimmed, or nil when it is a placeholder (or absent).
    public static func clean(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        return words.contains(trimmed.lowercased()) ? nil : trimmed
    }

    /// A platform or a bus stop's letter: "Platform Unknown", "Platform null" and a bare "Platform" are as missing as "null", and
    /// so is a mark where the stop has no letter (K20: TfL writes "-", "->" or "->E", an arrow meaning "eastbound, no letter";
    /// the board drew a badge with a dash in it).
    public static func platform(_ raw: String?) -> String? {
        guard let value = clean(raw) else { return nil }
        let lower = value.lowercased()
        if lower == "platform" { return nil }
        for label in ["platform ", "stop "] where lower.hasPrefix(label) {
            let rest = String(value.dropFirst(label.count))
            return clean(rest) == nil || isNoLetterMark(rest) ? nil : value
        }
        return isNoLetterMark(value) ? nil : value
    }

    /// A dash or an arrow (alone or with a compass letter after it), or anything with no letter or digit in it, is no letter.
    private static func isNoLetterMark(_ value: String) -> Bool {
        let t = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = t.first else { return true }
        if "-\u{2010}\u{2011}\u{2012}\u{2013}\u{2014}\u{2015}\u{2212}<>\u{2190}\u{2192}\u{21D0}\u{21D2}".contains(first) { return true }
        return !t.contains { $0.isLetter || $0.isNumber }
    }

    /// An official direction sign word (Northbound, Inner Rail ...): null and "" are none.
    public static func direction(_ raw: String?) -> String? { clean(raw) }

    /// A vehicle id (train number, registration, fleet number, RID) that can name one vehicle. R127 (Change 162): TfL
    /// gives the tube train number "000" as a stand-in (two thirds of Metropolitan rows, every DLR row); an all-zero
    /// id names no train, and keyed on it every "000" train was one run. Missing, like the words above.
    public static func vehicleID(_ raw: String?) -> String? {
        guard let value = clean(raw) else { return nil }
        return value.allSatisfy { $0 == "0" } ? nil : value
    }

    /// A destination name: a missing key, "null" or "" is none.
    /// TfL title-cases the joining word of "towards Blackheath Village or North Greenwich" to "Or" (R184); a place name
    /// never contains a capital-O "Or" between two words, so it is drawn as the word it is.
    public static func destination(_ raw: String?) -> String? {
        clean(raw)?.replacingOccurrences(of: " Or ", with: " or ")
    }
}
