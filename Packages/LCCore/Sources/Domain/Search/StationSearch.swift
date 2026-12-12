import Foundation

/// How a name answers a query, best first (Change 229).
public enum StationMatchTier: Int, Sendable, Comparable {
    /// Every word, in order ("kings cross st pancras"; "charing x").
    case exact
    /// The name starts with the query, the last word perhaps half typed ("kings x", "walthams").
    case prefix
    /// Every word starts a word of the name, in any order ("liv st", "st pancras").
    case words
    /// A name it goes by that is not in its names ("kx"), or its CRS code ("ctn").
    case alias
    /// A word or two mistyped ("kngs cross", "picadilly").
    case typo
    /// Spelt as heard ("lester square", "suthark").
    case sound

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

/// What the ranker knows about the person (Change 229): their saved and recent stations, and where they are.
public struct StationSearchContext: Sendable, Equatable {
    public var favouriteIDs: Set<String>
    /// Most recent first.
    public var recentIDs: [String]
    public var lat: Double?
    public var lon: Double?

    public init(favouriteIDs: Set<String> = [], recentIDs: [String] = [], lat: Double? = nil, lon: Double? = nil) {
        self.favouriteIDs = favouriteIDs
        self.recentIDs = recentIDs
        self.lat = lat
        self.lon = lon
    }
}

/// The answer from the app's own station list, before the broker answers.
public struct LocalStationSearch: Sendable, Equatable {
    /// Best first, at most `StationSearch.localLimit`.
    public let stations: [Station]
    /// How the best one matched; nil with no match.
    public let topTier: StationMatchTier?
    /// The name the query was read as, when the best match is an alias, a typo or a sound ("kngs cross" -> King's
    /// Cross & St Pancras International): said above the list, so the person sees why it is first.
    public let correctedName: String?
    /// What to ask the broker first: the query as typed, always (a typo guess must never hide a real answer: "london
    /// eye" is a pier, not Liverpool Street).
    public let brokerQuery: String
    /// Also asked, when the best match is a short name or alias ("kx"): the name TfL knows it by.
    public let alsoAsk: String?
    /// Asked only if the typed query finds nothing, when the best match is a typo or a sound ("kngs cross": TfL's
    /// search has no typo tolerance).
    public let askIfEmpty: String?
    /// Whether the best match is one to open on Return: exact, prefix, words or alias; a typo or a sound is only shown.
    public let topIsSure: Bool
}

/// Change 246: what Return opens. `rows` is the list as shown (local rows, then the broker's); `topIsSure` is the local
/// answer's flag. Only a sure top (exact, prefix, words, alias) is opened; a guess, a typo, or a broker-only answer is
/// left alone.
public enum ReturnKey {
    public static func target(rows: [Station], topIsSure: Bool) -> Station? { topIsSure ? rows.first : nil }
}

/// Station search (Change 229): the matcher, the ranker and the merge with the broker's answer. Pure.
public struct StationSearch: Sendable {
    /// Local rows shown at most (one-handed: the answer is in the first few).
    public static let localLimit = 8

    private struct Name: Sendable {
        /// Words of the name, its bracketed qualifier's words last ("Edgware Road (Bakerloo)").
        let words: [[UInt8]]
        let forms: [[[UInt8]]]
        /// How many of `words` are the name itself (the rest are its qualifier).
        let mainCount: Int
        let sound: String
    }

    private struct Indexed: Sendable {
        let entry: StationGazetteer.Entry
        let names: [Name]
        let aliases: [[String]]
        /// More lines and modes: a bigger place, first among equals ("ki": King's Cross before Kidbrooke).
        let importance: Int
        let memberIDs: Set<String>
    }

    private let index: [Indexed]

    public init(gazetteer: StationGazetteer) {
        index = gazetteer.entries.map { e in
            Indexed(entry: e, names: e.names.map(Self.indexName), aliases: (e.aliases ?? []).map { SearchText.keyWords($0) },
                    importance: e.lines.count + e.modes.count, memberIDs: Set([e.id] + (e.ids ?? [])))
        }
    }


    private static func indexName(_ raw: String) -> Name {
        var main = raw
        var qualifier = ""
        if let open = raw.firstIndex(of: "("), let close = raw[open...].firstIndex(of: ")") {
            main = String(raw[..<open]) + " " + String(raw[raw.index(after: close)...])
            qualifier = String(raw[raw.index(after: open)..<close])
        }
        let mainWords = SearchText.keyWords(main)
        let qualifierWords = SearchText.words(qualifier).filter { !SearchText.stopwords.contains($0) }
        let all = mainWords + qualifierWords
        return Name(words: all.map { Array($0.utf8) }, forms: all.map { SearchText.forms($0).map { Array($0.utf8) } },
                    mainCount: mainWords.count, sound: SearchText.soundKey(mainWords))
    }

    // MARK: Matching

    private struct Hit {
        let tier: StationMatchTier
        let edits: Int
        /// Words of the name the query did not touch.
        let extra: Int
        /// Sort rank: the tier's, but an alias typed in full ("e and c") ranks with the exact names.
        var rank: Int

        init(tier: StationMatchTier, edits: Int, extra: Int, rank: Int? = nil) {
            self.tier = tier
            self.edits = edits
            self.extra = extra
            self.rank = rank ?? tier.rawValue
        }
    }

    private static func hasPrefix(_ word: [UInt8], _ prefix: [UInt8]) -> Bool {
        word.count >= prefix.count && word.starts(with: prefix)
    }

    private static func match(_ q: [[UInt8]], _ n: Name) -> Hit? {
        guard !q.isEmpty, !n.words.isEmpty else { return nil }
        let main = n.mainCount
        // Exact and prefix: the name's own words, in order.
        if q.count <= main {
            let leading = (0..<(q.count - 1)).allSatisfy { i in n.forms[i].contains(q[i]) }
            if leading {
                let last = q.count - 1
                if q.count == main, n.forms[last].contains(q[last]) { return Hit(tier: .exact, edits: 0, extra: 0) }
                if n.forms[last].contains(where: { hasPrefix($0, q[last]) }) { return Hit(tier: .prefix, edits: 0, extra: main - q.count) }
            }
        }
        // Change 244 (D3): two to four letters that are the initials of the name's words ("lb": London Bridge). A guess
        // (tier .typo, so Return never opens it), below any prefix or alias.
        if q.count == 1, (2...4).contains(q[0].count), main == q[0].count,
           (0..<main).allSatisfy({ i in n.forms[i].contains { $0.first == q[0][i] } }) {
            return Hit(tier: .typo, edits: 0, extra: 0)
        }
        // Words in any order, then typos: each query word takes a word of the name of its own.
        var used = [Bool](repeating: false, count: n.words.count)
        var edits = 0
        var touchedMain = 0
        for (k, word) in q.enumerated() {
            let isLast = k == q.count - 1
            var best: (j: Int, cost: Int)?
            for j in n.words.indices where !used[j] {
                let cost = wordCost(word, n.forms[j], partial: isLast)
                if let c = cost, best == nil || c < best!.cost { best = (j, c); if c == 0 { break } }
            }
            guard let b = best else { return nil }
            used[b.j] = true
            edits += b.cost
            if b.j < main { touchedMain += 1 }
        }
        // Two mistakes in a whole query is a typo; more is a different place.
        if edits > 2 { return nil }
        return Hit(tier: edits == 0 ? .words : .typo, edits: edits, extra: max(0, main - touchedMain))
    }

    /// 0 when `word` is one of `forms` or starts one; the edits when it is a typo of one (for the last, perhaps half
    /// typed word, of its start); nil when it is neither.
    private static func wordCost(_ word: [UInt8], _ forms: [[UInt8]], partial: Bool) -> Int? {
        if forms.contains(where: { hasPrefix($0, word) }) { return 0 }
        let allowed = SearchText.allowedEdits(word.count)
        guard allowed > 0 else { return nil }
        var best: Int?
        for f in forms where f.first == word.first {
            var d = SearchText.editDistance(word, f, limit: allowed)
            // The last word may be half typed: it may be one edit from the start of a longer word as long as itself
            // or one longer (never a shorter start, which would match anything: "soho" is not "sho...").
            if partial, f.count > word.count {
                for length in word.count...min(f.count, word.count + 1) {
                    // `editDistance` returns limit + 1 when over the limit: that is not a match at two edits.
                    let p = SearchText.editDistance(word, Array(f.prefix(length)), limit: 1)
                    if p <= 1 { d = min(d, p) }
                }
            }
            if d <= allowed, best == nil || d < best! { best = d }
        }
        return best
    }

    private func hit(_ q: [[UInt8]], qWords: [String], qSound: String, _ item: Indexed) -> Hit? {
        var best: Hit?
        func take(_ h: Hit) {
            if let b = best, (b.rank, b.tier, b.edits, b.extra) <= (h.rank, h.tier, h.edits, h.extra) { return }
            best = h
        }
        for n in item.names {
            if let h = Self.match(q, n) { take(h) }
        }
        // An alias typed in full ("e and c", "kx") ranks with the exact names; a CRS code is only an alias.
        if item.aliases.contains(qWords) { take(Hit(tier: .alias, edits: 0, extra: 0, rank: StationMatchTier.exact.rawValue)) }
        else if best.map({ $0.tier > .alias }) ?? true,
                qWords.count == 1, qWords[0].count == 3, item.entry.isNationalRail, qWords[0].uppercased() == item.entry.id {
            take(Hit(tier: .alias, edits: 0, extra: 0))
        }
        // Spelt as heard: the whole name's sound, equal, from five letters on.
        if best == nil, qSound.count >= 4, qWords.joined().count >= 5 {
            for n in item.names where n.sound == qSound {
                take(Hit(tier: .sound, edits: 0, extra: 0))
            }
        }
        return best
    }

    // MARK: Ranking

    /// Context weight: saved, recent, close by.
    private static func boost(_ e: StationGazetteer.Entry, _ ctx: StationSearchContext) -> Int {
        var b = 0
        if ctx.favouriteIDs.contains(e.id) { b += 4 }
        if let i = ctx.recentIDs.firstIndex(of: e.id), i < 10 { b += 2 }
        if let la = ctx.lat, let lo = ctx.lon, let ela = e.lat, let elo = e.lon {
            let m = Self.metres(la, lo, ela, elo)
            if m <= 500 { b += 2 } else if m <= 1500 { b += 1 }
        }
        return b
    }

    static func metres(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        let r = 6_371_000.0, rad = Double.pi / 180
        let dLat = (lat2 - lat1) * rad, dLon = (lon2 - lon1) * rad
        let a = sin(dLat / 2) * sin(dLat / 2) + cos(lat1 * rad) * cos(lat2 * rad) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * r * atan2(sqrt(a), sqrt(1 - a))
    }

    /// The local answer for `query`: best first. Empty below two letters (R383).
    public func local(_ query: String, context: StationSearchContext = StationSearchContext()) -> LocalStationSearch {
        let typed = String(query.trimmingCharacters(in: .whitespacesAndNewlines).prefix(SearchText.maximumCharacters))
        guard SearchText.isSearchable(typed) else {
            return LocalStationSearch(stations: [], topTier: nil, correctedName: nil, brokerQuery: typed, alsoAsk: nil,
                                      askIfEmpty: nil, topIsSure: false)
        }
        let qWords = Array(SearchText.keyWords(typed).prefix(8))
        let q = qWords.map { Array($0.utf8) }
        let qSound = SearchText.soundKey(qWords)
        var found: [(item: Indexed, hit: Hit, boost: Int)] = []
        for item in index {
            if let h = hit(q, qWords: qWords, qSound: qSound, item) { found.append((item, h, Self.boost(item.entry, context))) }
        }
        found.sort { a, b in
            // Typos and sounds: the closer reading first, then the name with fewer words left over ("grenwich" is
            // Greenwich, not North Greenwich); the bigger place breaks a tie. Clean matches: the bigger place first
            // ("ki": King's Cross), then fewer words left over.
            let fuzzy = a.hit.tier >= .typo
            let ka = (a.hit.rank, -a.boost, a.hit.edits, fuzzy ? a.hit.extra : 0, -a.item.importance, a.hit.extra)
            let kb = (b.hit.rank, -b.boost, b.hit.edits, fuzzy ? b.hit.extra : 0, -b.item.importance, b.hit.extra)
            if ka != kb { return ka < kb }
            // A TfL place before the National Rail board of the same name (London Bridge: the hub, then LBG).
            if a.item.entry.isNationalRail != b.item.entry.isNationalRail { return !a.item.entry.isNationalRail }
            return (a.item.entry.names.first ?? "", a.item.entry.id) < (b.item.entry.names.first ?? "", b.item.entry.id)
        }
        Self.pairNationalRail(&found)
        let top = found.first
        let rows = found.prefix(Self.localLimit).map { $0.item.entry.station }
        let read = top.flatMap { $0.hit.tier >= .alias ? $0.item.entry : nil }
        let corrected = read.map { StationSearchCleanup.shownName($0.names.first ?? $0.id) }
        // TfL finds a station by its station's own name ("King's Cross St. Pancras"), not always by the hub's.
        let ask = read.map { StationSearchCleanup.shownName($0.names.count > 1 ? $0.names[1] : $0.names[0]) } ?? typed
        let name = String(ask.prefix(SearchText.maximumCharacters))
        let extra = read != nil && name.lowercased() != typed.lowercased()
        return LocalStationSearch(stations: rows, topTier: top?.hit.tier, correctedName: corrected, brokerQuery: typed,
                                  alsoAsk: extra && top?.hit.tier == .alias ? name : nil,
                                  askIfEmpty: extra && top?.hit.tier != .alias ? name : nil,
                                  topIsSure: top.map { $0.hit.tier <= .alias } ?? false)
    }

    /// "Victoria" then "London Victoria": a National Rail board goes right under the TfL place of the same name when
    /// that ranks above it, whatever small stops sort between them (R6: the pair is one place from two sources).
    private static func pairNationalRail(_ found: inout [(item: Indexed, hit: Hit, boost: Int)]) {
        func key(_ e: StationGazetteer.Entry) -> String {
            SearchText.keyWords(e.names.first ?? "").filter { $0 != "london" }.joined(separator: " ")
        }
        var i = 0
        while i < found.count {
            let nr = found[i]
            guard nr.item.entry.isNationalRail, let hub = found[..<i].lastIndex(where: { !$0.item.entry.isNationalRail && key($0.item.entry) == key(nr.item.entry) }),
                  hub + 1 < i else { i += 1; continue }
            found.remove(at: i)
            found.insert(nr, at: hub + 1)
            i += 1
        }
    }

    /// Whether a station from an earlier answer still answers `query` (R381: an old row is kept under a new query
    /// only when it matches the new query too).
    public static func stillMatches(_ station: Station, query: String) -> Bool {
        guard SearchText.isSearchable(query) else { return false }
        let q = SearchText.keyWords(query).prefix(8).map { Array($0.utf8) }
        return match(Array(q), indexName(station.name)).map { $0.tier <= .typo } ?? false
    }

    // MARK: Merge

    /// The rows shown: the local answer first, unchanged, then the broker's rows it did not already have (R386:
    /// nothing above the thumb moves when the broker answers). Of the broker's rows, stations before bus stops unless
    /// the query asks for a stop; otherwise in the broker's order, so the two sides of a road stay together.
    public func merge(local: [Station], broker: [Station], query: String) -> [(station: Station, isLocal: Bool)] {
        var have = Set<String>()
        for s in local {
            have.insert(s.id)
            if let item = index.first(where: { $0.entry.id == s.id }) { have.formUnion(item.memberIDs) }
        }
        let wantsStops = SearchText.words(query).contains { $0 == "stop" || $0 == "bus" }
        let rest = broker.filter { have.insert($0.id).inserted }
        let stations = rest.filter { !Self.isBusStop($0) }
        let stops = rest.filter(Self.isBusStop)
        let ordered = wantsStops ? stops + stations : stations + stops
        return local.map { ($0, true) } + ordered.map { ($0, false) }
    }

    /// A bus stop by its kind, or (a search answer may carry no kind) by being served by buses alone or having a
    /// stop letter.
    static func isBusStop(_ s: Station) -> Bool {
        if let kind = s.stationKind { return kind == .busStop }
        return s.modes == ["bus"] || s.stopLetter != nil
    }
}
