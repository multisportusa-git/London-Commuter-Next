import Foundation

/// Station search text as the matcher compares it (Change 229): what a hurried thumb types and what TfL calls the
/// place, brought to one form. Pure; no network, no locale beyond folding accents.
public enum SearchText {
    /// The fewest letters or digits a query needs before it is searched (JB: suggestions after two letters).
    public static let minimumCharacters = 2
    /// The longest query searched; the broker refuses more than 100 characters (R383).
    public static let maximumCharacters = 100

    /// Words that say what kind of place it is, not which one ("Bank DLR Station" is Bank).
    static let stopwords: Set<String> = ["the", "for", "and", "underground", "station", "stn", "rail", "dlr", "tram", "stop"]

    /// Ways of writing one word. A name's word matches a query word written any of these ways.
    private static let groups: [[String]] = [
        ["st", "saint"], ["st", "street"], ["rd", "road"], ["sq", "square"], ["jct", "junction", "junc", "jn"],
        ["ct", "court"], ["x", "cross"], ["ldn", "london"], ["intl", "international", "int"], ["n", "north"],
        ["s", "south"], ["e", "east"], ["w", "west"], ["t", "terminal", "terminals"], ["pk", "park"], ["ln", "lane"],
        ["gdns", "gardens"], ["hts", "heights"], ["mt", "mount"], ["gt", "great"], ["upr", "upper"], ["ave", "avenue"],
        ["pl", "place"], ["hse", "house"], ["grn", "green"], ["ctr", "centre", "center"], ["arpt", "airport"],
    ]
    private static let formsByWord: [String: [String]] = {
        var map: [String: [String]] = [:]
        for group in groups {
            for word in group {
                for other in group where !(map[word]?.contains(other) ?? false) { map[word, default: []].append(other) }
            }
        }
        return map
    }()

    /// Every way of writing `word`, itself first.
    static func forms(_ word: String) -> [String] {
        guard let more = formsByWord[word] else { return [word] }
        return [word] + more.filter { $0 != word }
    }

    /// Lower-case ASCII words: accents folded, apostrophes and full stops dropped ("King's" -> "kings", "St." -> "st"),
    /// "&" read as "and", letters and digits split ("t5" -> "t", "5"), everything else a space.
    public static func words(_ text: String) -> [String] {
        let capped = String(text.prefix(maximumCharacters * 2))
        let folded = capped.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil).lowercased()
        var out: [String] = []
        var current: [UInt8] = []
        var currentIsDigit = false
        func flush() {
            if !current.isEmpty, let w = String(bytes: current, encoding: .ascii) { out.append(w) }
            current.removeAll(keepingCapacity: true)
        }
        for scalar in folded.unicodeScalars {
            switch scalar {
            case "'", "\u{2019}", "\u{2018}", "`", ".":
                continue
            case "&", "+":
                flush(); out.append("and")
            case "a"..."z", "0"..."9":
                let isDigit = scalar.value >= 48 && scalar.value <= 57
                if !current.isEmpty && isDigit != currentIsDigit { flush() }
                currentIsDigit = isDigit
                current.append(UInt8(scalar.value))
            default:
                flush()
            }
        }
        flush()
        return out
    }

    /// The words a query or name is matched on: `words` without the stopwords. A name that is only stopwords keeps them.
    public static func keyWords(_ text: String) -> [String] {
        let all = words(text)
        let kept = all.filter { !stopwords.contains($0) }
        return kept.isEmpty ? all : kept
    }

    /// Whether a query has enough to search (two letters or digits, R383: punctuation or emoji alone is nothing).
    public static func isSearchable(_ query: String) -> Bool {
        words(query).reduce(0) { $0 + $1.count } >= minimumCharacters
    }

    /// Edits a word of this length may be away from a name's word and still match it: none up to three letters,
    /// one up to seven, two beyond.
    static func allowedEdits(_ length: Int) -> Int {
        length <= 3 ? 0 : (length <= 7 ? 1 : 2)
    }

    /// Optimal-string-alignment distance (insertions, deletions, substitutions, swaps of neighbours), stopping early
    /// once it is over `limit` (returns limit + 1 then).
    static func editDistance(_ a: [UInt8], _ b: [UInt8], limit: Int) -> Int {
        if abs(a.count - b.count) > limit { return limit + 1 }
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var before = [Int](repeating: 0, count: b.count + 1)
        var previous = Array(0...b.count)
        var row = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            row[0] = i
            var best = row[0]
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                var v = min(previous[j] + 1, row[j - 1] + 1, previous[j - 1] + cost)
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] { v = min(v, before[j - 2] + 1) }
                row[j] = v
                best = min(best, v)
            }
            if best > limit { return limit + 1 }
            (before, previous, row) = (previous, row, before)
        }
        return min(previous[b.count], limit + 1)
    }

    /// A rough sound of the words run together, for names spelt as heard ("lester square", "suthark"): soft c as s,
    /// ph as f, then the first letter and the consonants after it, vowels, h, w and y dropped, repeats collapsed.
    static func soundKey(_ words: [String]) -> String {
        var s = Array(words.joined().utf8)
        var out: [UInt8] = []
        var i = 0
        func at(_ k: Int) -> UInt8? { k < s.count ? s[k] : nil }
        while i < s.count {
            let c = s[i]
            switch c {
            case UInt8(ascii: "p") where at(i + 1) == UInt8(ascii: "h"): out.append(UInt8(ascii: "f")); i += 2; continue
            case UInt8(ascii: "c"):
                if let n = at(i + 1), [UInt8(ascii: "e"), UInt8(ascii: "i"), UInt8(ascii: "y")].contains(n) { out.append(UInt8(ascii: "s")) }
                else if at(i + 1) == UInt8(ascii: "k") { out.append(UInt8(ascii: "k")); i += 2; continue }
                else { out.append(UInt8(ascii: "k")) }
            case UInt8(ascii: "q"): out.append(UInt8(ascii: "k"))
            case UInt8(ascii: "x"): out.append(contentsOf: [UInt8(ascii: "k"), UInt8(ascii: "s")])
            case UInt8(ascii: "z"): out.append(UInt8(ascii: "s"))
            default: out.append(c)
            }
            i += 1
        }
        s = out
        guard let first = s.first else { return "" }
        var key: [UInt8] = [first]
        let quiet: Set<UInt8> = Set("aeiouyhw".utf8)
        for c in s.dropFirst() where !quiet.contains(c) {
            if key.last != c { key.append(c) }
        }
        return String(decoding: key, as: UTF8.self)
    }
}
