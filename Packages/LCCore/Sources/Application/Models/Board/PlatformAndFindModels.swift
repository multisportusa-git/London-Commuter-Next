import Domain
import Foundation

// Screen models for the platform view (platformHero) and find a board
// (screenTitle, search, stationList), S3.3. Value types; drawn fields are
// `Sourced` or `Phrase` (F3).

/// One platform as its indicator reads: the number, the next trains (the
/// first with its calling points), the direction and coaches of the first.
public struct PlatformViewModel: Sendable, Equatable {
    public let station: Sourced<String>
    public let platform: Sourced<String>
    /// "Platform 1", or "Stop M" at a bus stop.
    public let title: Phrase
    /// The direction every row shown shares (sign word, then the italic heading and its arrow); nil when they differ,
    /// and each row then carries its own.
    public let direction: TripDirectionModel?
    public let coaches: Phrase?
    /// The next trains on this platform, soonest first (at most three).
    public let rows: [BoardRowModel]
    public let callingTitle: Phrase
    public let freshness: BoardFreshness
    public let provider: Phrase
    /// "District and Circle": the primary line combined with alsoLines for tube platforms sharing a platform sign.
    /// nil for a single-line platform or non-tube modes.
    public let lines: Sourced<String>?
    /// The TfL "towards" landmark for a tube or rail platform ("Tower Hill"); nil for bus stops and when not provided.
    public let towards: Sourced<String>?

    public init(station: Sourced<String>, platform: Sourced<String>, title: Phrase,
                direction: TripDirectionModel?, coaches: Phrase?, rows: [BoardRowModel],
                callingTitle: Phrase, freshness: BoardFreshness, provider: Phrase,
                lines: Sourced<String>? = nil, towards: Sourced<String>? = nil) {
        self.station = station; self.platform = platform; self.title = title
        self.direction = direction; self.coaches = coaches; self.rows = rows
        self.callingTitle = callingTitle; self.freshness = freshness; self.provider = provider
        self.lines = lines; self.towards = towards
    }

    public var first: BoardRowModel? { rows.first }
}

extension BoardModel {
    /// The platform view for `platform`, or nil when no train is shown on it.
    public func platformView(_ platform: String) -> PlatformViewModel? {
        let rows = platformGroups.first { $0.platform.value == platform }?.rows ?? []
        guard let first = rows.first, let p = first.platform else { return nil }
        // One direction for the platform only when every train or bus shown goes that way: two routes at one bus stop
        // can head apart (the 486 NW, the 380 SW), and the stop's title must not claim one for both.
        let shown = Array(rows.prefix(3))
        let isTubePlatform = first.pointKind == .platform || first.pointKind == .unknown
        let allLineNames = ([first.line.value] + first.alsoLines).filter { !$0.isEmpty }
        let lines: Sourced<String>? = (isTubePlatform && !first.alsoLines.isEmpty)
            ? Sourced(BoardModel.platformLinesLabel(allLineNames), source: first.line.source, asOf: first.line.asOf)
            : nil
        let towards: Sourced<String>? = first.signageTowards
            .map { Sourced($0, source: first.line.source, asOf: first.line.asOf) }
        return PlatformViewModel(
            station: station, platform: p, title: first.platformPhrase,
            direction: shown.allSatisfy { $0.direction == first.direction } ? first.direction : nil,
            coaches: first.coaches, rows: shown,
            callingTitle: Phrase(.boardCallingPointsTitle), freshness: freshness, provider: provider,
            lines: lines, towards: towards)
    }
}

extension BoardModel {
    /// The platform screen's model for `platform` whether or not a train is shown on it (Change 170): with trains, the
    /// same as `platformView`; with none (loading, empty, refused, or the board moved on), the platform's title and no
    /// rows, so the screen draws its state line (`stateLine`, from this board) instead of nothing. `platformView` stays
    /// nil there: the live app still falls back to the board.
    public func platformScreenModel(_ platform: String) -> PlatformViewModel {
        if let view = platformView(platform) { return view }
        let kind = pointKinds[platform] ?? .platform
        return PlatformViewModel(
            station: station, platform: Sourced(platform, source: .userEntered, asOf: .distantPast), title: kind.phrase(platform),
            direction: nil, coaches: nil, rows: [], callingTitle: Phrase(.boardCallingPointsTitle), freshness: freshness, provider: provider)
    }
}

public struct StationRowModel: Sendable, Equatable, Identifiable {
    public let id: String
    public let name: Sourced<String>
    /// The lines or modes that call there ("Southeastern · Thameslink").
    public let lines: Sourced<String>?
    /// "4 min walk · 320 m" (nearby only).
    public let walk: Phrase?
    public let isFavourite: Bool
    /// The mode this row's glyph draws (Change 133): its own, not one train glyph for every station.
    public let glyph: StationGlyph
    /// "Stop L": which stop of a bus stop's name this is (Change 143: the two sides of a road share a name). nil for a
    /// station, and for a stop whose letter is missing or a placeholder.
    public let stop: Phrase?
    /// Which way the stop faces. The sign on its flag ("towards Charlton"), drawn alone in regular type; only with no
    /// flag, the heading TfL gives the stop, as the app's worked-out bound with its arrow (CLAUDE.md, Change 124).
    public let direction: TripDirectionModel?
    /// KF: every mode the place serves, for the Stations filter (the glyph above is only the lead one). Empty: unknown.
    public var filterModes: Set<StationModeFilter> = []
    /// The Underground lines that call there (official names, KG2): each draws its own line colour in the Standard look.
    public var tubeLines: [String] = []

    /// What VoiceOver reads for the row: the glyph is hidden, so the mode is said here (a bus stop, a tram stop ...).
    /// The lines text is left out when it only repeats that mode ("Bus stop", not "Bus stop, Bus"). The stop letter
    /// and the flag follow, so two stops of one name sound different. A favourite says so right after its name.
    public var accessibilityLabel: String {
        let spokenMode = glyph.phrase?.text(.spoken)
        var spokenLines = lines?.value
        if spokenMode != nil, let l = lines?.value {
            let parts = l.components(separatedBy: " · ")
            if parts.allSatisfy(glyph.ownLineNames.contains) { spokenLines = nil }
        }
        // The star beside a favourite is decorative (hidden): the label says it (KL, P1-C-4).
        let spokenFavourite = isFavourite ? Phrase(.stationFavourite).text(.spoken) : nil
        return [name.value, spokenFavourite, spokenMode, stop?.text(.spoken), direction?.text(.spoken), spokenLines, walk?.text(.spoken)]
            .compactMap { $0 }.joined(separator: ", ")
    }
}

/// Which glyph leads a find-a-board row. Same symbols and lead order as the app's mode badges (own-drawn SF Symbols,
/// never operator logos); `neutral` when nothing says what the place serves.
public enum StationGlyph: String, Sendable, Equatable, CaseIterable {
    case tube, elizabethLine, overground, dlr, nationalRail, tram, riverBus, cableCar, bus, neutral

    public var symbolName: String {
        switch self {
        case .tube: "tram.fill.tunnel"
        case .elizabethLine, .overground, .nationalRail: "train.side.front.car"
        case .dlr: "lightrail.fill"
        case .tram: "tram.fill"
        case .riverBus: "ferry.fill"
        case .cableCar: "cablecar.fill"
        case .bus: "bus.fill"
        case .neutral: "mappin.circle.fill"
        }
    }

    /// Which mode leads when a place serves several: the one you would call it by, so a hub is never a bus unless every
    /// mode there is a bus (the rule the board header uses). Same order as the app's mode badges.
    private static let priority: [StationGlyph] = [.tube, .elizabethLine, .overground, .dlr, .nationalRail, .tram, .riverBus, .cableCar, .bus]

    private static func glyph(forMode mode: String) -> StationGlyph? {
        switch mode {
        case "tube": .tube
        case "elizabeth-line": .elizabethLine
        case "overground": .overground
        case "dlr": .dlr
        case "national-rail", "rail": .nationalRail
        case "tram": .tram
        case "river-bus": .riverBus
        case "cable-car": .cableCar
        case "bus": .bus
        default: nil
        }
    }

    /// The words VoiceOver says for the glyph (the glyph itself is hidden); nil for neutral.
    public var phrase: Phrase? {
        switch self {
        case .tube: Phrase(.stationModeTube)
        case .elizabethLine: Phrase(.stationModeElizabethLine)
        case .overground: Phrase(.stationModeOverground)
        case .dlr: Phrase(.stationModeDlr)
        case .nationalRail: Phrase(.stationModeRail)
        case .tram: Phrase(.stationModeTram)
        case .riverBus: Phrase(.stationModePier)
        case .cableCar: Phrase(.stationModeCableCar)
        case .bus: Phrase(.stationModeBus)
        case .neutral: nil
        }
    }

    /// How the row's "lines" text names this glyph's own mode (`FindBoardModel.modeName`): spoken once as the mode, so
    /// a lines value made only of these adds nothing.
    var ownLineNames: Set<String> {
        switch self {
        case .tube: ["Underground"]
        case .elizabethLine: ["Elizabeth line"]
        case .overground: ["Overground"]
        case .dlr: ["DLR"]
        case .nationalRail: ["National Rail"]
        case .tram: ["Tram"]
        case .riverBus: ["River"]
        case .cableCar: ["cable-car"]
        case .bus: ["Bus"]
        case .neutral: []
        }
    }

    /// The leading glyph among mode strings (the broker's `modes`, or a board's row modes); nil when none is recognised
    /// (a walking leg, a replacement bus, "unknown").
    public static func lead(modes: [String]) -> StationGlyph? {
        let found = modes.compactMap(glyph(forMode:))
        return priority.first(where: found.contains)
    }

    /// The row's glyph. Modes from the broker's search win; with none recognised, the broker's marker kind, then the
    /// NaPTAN or CRS id prefix (490 bus stop, 940GZZLU tube, 940GZZDL DLR, 940GZZCR tram, 930G pier, 910G rail, three
    /// capitals a National Rail CRS). Nothing says anything: a neutral pin, never a guessed train.
    public static func lead(for station: Station) -> StationGlyph {
        if let lead = lead(modes: station.modes ?? []) { return lead }
        switch station.kind {
        case "bus-stop", "bus-station": return .bus
        case "pier": return .riverBus
        default: break
        }
        let id = station.id
        if StationSearchCleanup.isNationalRailCRS(id) { return .nationalRail }
        if id.hasPrefix("490") || id.hasPrefix("400") { return .bus }
        if id.hasPrefix("940GZZLU") { return .tube }
        if id.hasPrefix("940GZZDL") { return .dlr }
        if id.hasPrefix("940GZZCR") { return .tram }
        if id.hasPrefix("930G") { return .riverBus }
        if id.hasPrefix("910G") { return .nationalRail }
        return .neutral
    }
}

public enum FindBoardSection: String, Sendable, Equatable {
    case results, favourites, recent, nearby

    public var title: Phrase? {
        switch self {
        case .results: nil
        case .favourites: Phrase(.boardFavourites)
        case .recent: Phrase(.boardRecent)
        case .nearby: Phrase(.boardNearby)
        }
    }
}

public struct FindBoardModel: Sendable, Equatable {
    public let title: Phrase
    public let subtitle: Phrase
    public let prompt: Phrase
    public let query: Sourced<String>
    public let sections: [(section: FindBoardSection, rows: [StationRowModel])]
    /// Loading, nothing found, offline, or how a mistyped query was read ("Showing King's Cross ... for 'kngs
    /// cross'", Change 229); nil otherwise.
    public let searchState: Phrase?
    /// Whether Return may open the first result (a guess at a mistyped name is shown, never opened by a stray press).
    public let topHitSure: Bool

    public static func == (a: FindBoardModel, b: FindBoardModel) -> Bool {
        a.query == b.query && a.searchState == b.searchState && a.sections.map(\.section) == b.sections.map(\.section)
            && a.sections.map(\.rows) == b.sections.map(\.rows)
    }

    /// Builds the find-a-board model. With a query, the search results; with
    /// none, favourites, recent and nearby (walking distance from `walkMetresPerMinute`).
    /// Change 229: `local` is the answer from the app's own station list, shown first, above the broker's `results`
    /// (which the store has already cleared of what `local` has); `searching` says whether the query is searched at
    /// all (the store searches from two letters; nil: any text); `correctedName` is the station a mistyped query was
    /// read as, said above the list; `topHitSure` is false when the first result is only a guess at a typo, which Return
    /// then leaves alone.
    public static func make(
        query: String, results: LoadState<[Station]>, favourites: [Station], nearby: [Station], favouriteIDs: Set<String>,
        now: Date, local: [Station] = [], recent: [Station] = [], searching: Bool? = nil, correctedName: String? = nil,
        topHitSure: Bool = true, nearbyNote: Phrase? = nil, nearbyCachedSince: Date? = nil
    ) -> FindBoardModel {
        // KS2: a National Rail twin on the same spot as a TfL station is one place (the Near me list's rule), so a DLR / Overground /
        // Underground hub with a twin shows under the Rail pill in search too. Worked out once, over every station the model is given.
        let known: [Station] = (results.value ?? []) + local + nearby + favourites + recent
        let twins = NearMeReach.linkedRail(in: known)
        func row(_ s: Station, source: Source, nearby: Bool) -> StationRowModel {
            let lines = Self.linesText(s).map { Sourced($0, source: source, asOf: now) }
            let walk: Phrase? = nearby ? s.distanceM.map { m in
                Phrase(.stationWalk, [
                    "min": .text(String(max(1, Int((Double(m) / 80).rounded())))),
                    "distance": .phrase(m < 1000 ? Phrase(.distanceMetres, text: ["n": String(m / 10 * 10)])
                        : Phrase(.distanceKm, text: ["n": String(format: "%.1f", Double(m) / 1000)])),
                ])
            } : nil
            var model = StationRowModel(
                id: s.id, name: Sourced(StationSearchCleanup.displayName(s.name), source: source, asOf: now),
                lines: lines, walk: walk, isFavourite: favouriteIDs.contains(s.id), glyph: StationGlyph.lead(for: s),
                stop: Placeholder.platform(s.stopLetter).map { BoardingPointKind.stopLetter.phrase($0) },
                direction: Self.stopDirection(towards: s.towards, heading: s.heading), filterModes: StationModeFilter.modes(of: s, extra: twins[s.id]?.modes ?? []))
            model.tubeLines = StationGlyph.undergroundLines(in: s.lines)
            return model
        }
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        var sections: [(FindBoardSection, [StationRowModel])] = []
        var state: Phrase?
        if !(searching ?? !trimmed.isEmpty) {
            if !favourites.isEmpty { sections.append((.favourites, favourites.map { row($0, source: .userEntered, nearby: false) })) }
            let shownRecent = recent.filter { !favouriteIDs.contains($0.id) }
            if !shownRecent.isEmpty { sections.append((.recent, shownRecent.map { row($0, source: .userEntered, nearby: false) })) }
            // Change 239: Near me. Rows kept from an earlier lookup (offline, failed) are marked cached with their age, never live.
            let nearSource: Source = nearbyCachedSince.map { .cached(age: .seconds(max(0, now.timeIntervalSince($0)))) } ?? .liveTfL
            if !nearby.isEmpty { sections.append((.nearby, nearby.map { row($0, source: nearSource, nearby: true) })) }
            state = nearbyNote
        } else {
            // The app's own list is reference data shipped with it, like a timetable: not live, never old.
            let localRows = local.map { row($0, source: .timetable, nearby: false) }
            let note = correctedName.map { Phrase(.findBestMatch, text: ["name": $0, "query": trimmed]) }
            func show(_ rows: [StationRowModel]) { if !rows.isEmpty { sections.append((.results, rows)) } }
            switch results {
            case .loading:
                show(localRows)
                state = localRows.isEmpty ? Phrase(.stateLoading) : note
            case .loaded(let r):
                let rows = localRows + r.map { row($0, source: .liveTfL, nearby: false) }
                show(rows)
                state = rows.isEmpty ? Phrase(.stateEmptySearch) : note
            case .stale(let r, let age):
                // Old results stay, with their age (data-honesty rule 4); an empty old answer is still "no match".
                let rows = localRows + r.map { row($0, source: .cached(age: age), nearby: false) }
                show(rows)
                if rows.isEmpty { state = Phrase(.stateEmptySearch) }
                else if r.isEmpty { state = note }
                else { state = Phrase(.stateStale, ["age": .phrase(BoardFormat.age(TimeInterval(age.components.seconds)))]) }
            case .offline(let last, let since):
                // The last results stay, said to be old; with none, the app's own stations, said to be all there is;
                // with neither, it says nothing was loaded.
                let old = last ?? []
                let rows = localRows + old.map { row($0, source: .cached(age: .seconds(max(0, now.timeIntervalSince(since)))), nearby: false) }
                show(rows)
                if rows.isEmpty { state = Phrase(.stateOfflineNoData) }
                else if old.isEmpty { state = Phrase(.stateOfflineStationsOnly) }
                else { state = Phrase(.stateOffline, text: ["time": BoardFormat.clock(since)]) }
            case .failed:
                show(localRows)
                state = Phrase(.stateSearchFailed)
            case .empty:
                show(localRows)
                state = localRows.isEmpty ? Phrase(.stateEmptySearch) : note
            }
        }
        return FindBoardModel(
            title: Phrase(.journeyBoard), subtitle: Phrase(.boardSubtitle), prompt: Phrase(.boardSearchPrompt),
            query: Sourced(query, source: .userEntered, asOf: now), sections: sections, searchState: state,
            topHitSure: topHitSure)
    }

    /// A bus stop's direction as its row shows it: the flag's "towards" when there is one (official signage, alone),
    /// else TfL's compass point for the stop as a worked-out bound; nil when neither is usable.
    static func stopDirection(towards: String?, heading: String?) -> TripDirectionModel? {
        if let towards = Placeholder.destination(towards) {
            return TripDirectionModel(sign: Phrase(.tripDirectionSign, ["sign": .phrase(Phrase(.boardTowards, text: ["place": towards]))]),
                                      headingPoint: nil)
        }
        guard let raw = Placeholder.clean(heading), let point = CompassPoint8(rawValue: raw.lowercased()), point != .unknown else { return nil }
        let model = TripDirectionModel(sign: nil, headingPoint: point)
        return model.isEmpty ? nil : model
    }

    /// The first search result, which Return opens (Change 229); nil with no query, no result, or a first result that is
    /// only a guess at a typo.
    public var topHit: StationRowModel? { topHitSure ? sections.first { $0.section == .results }?.rows.first : nil }

    /// A row's lines text: the official line names when the app's own list gives them ("Bakerloo · Northern", so the
    /// two Edgware Roads differ), National Rail after them; else the modes, as the broker gives them.
    static func linesText(_ s: Station) -> String? {
        // An empty list (not nil) is a bus stop the latest answer listed with no routes: an event-day stop (K24).
        if let lines = s.lines, lines.isEmpty, NearMeReach.isBusStop(s), s.kind != "bus-station" { return CopyKey.nearMeNoRegularBuses.text() }
        if let lines = s.lines, !lines.isEmpty {
            let shown: [String] = isBusStop(s) ? cappedRoutes(lines) : lines
            let rail: [String] = (s.modes ?? []).contains("national-rail") ? [modeName("national-rail")] : []
            return (shown + rail).joined(separator: " · ")
        }
        guard let modes = s.modes, !modes.isEmpty else { return nil }
        return modes.map(Self.modeName).joined(separator: " · ")
    }

    /// Only a bus stop's route numbers are counted off; a station's official line names are always all said.
    static func isBusStop(_ s: Station) -> Bool { s.kind == "bus-stop" || (s.modes ?? []) == ["bus"] }

    /// A row shows at most this many routes; the rest are counted ("+18"), so a 24-route stop never wraps tall (N9, K24).
    static let maxRoutesShown = 6

    /// The first `maxRoutesShown` routes, then "+N" for the others.
    static func cappedRoutes(_ lines: [String]) -> [String] {
        guard lines.count > maxRoutesShown else { return lines }
        return Array(lines.prefix(maxRoutesShown)) + ["+\(lines.count - maxRoutesShown)"]
    }

    /// The broker's mode names as the board writes them (official names
    /// are data, not copy).
    static func modeName(_ mode: String) -> String {
        switch mode {
        case "tube": "Underground"
        case "dlr": "DLR"
        case "overground": "Overground"
        case "elizabeth-line": "Elizabeth line"
        case "national-rail": "National Rail"
        case "bus": "Bus"
        case "tram": "Tram"
        case "river-bus": "River"
        default: mode
        }
    }
}
