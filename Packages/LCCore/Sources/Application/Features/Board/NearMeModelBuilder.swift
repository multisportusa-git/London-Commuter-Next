import Domain
import Foundation

/// Change 252b (lane N): `NearMeStore` state to the `NearMeModel` the screen draws. Pure given its inputs, so the card,
/// the list and the status line are tested without a screen. Words are Phrases; every number and name is data.
public enum NearMeModelBuilder {
    public struct Inputs: Sendable {
        /// The saved stations (the list's "Saved" section).
        public var saved: [Station]
        public var radiusM: Int
        /// Which of Home / Work are set and not this station (the host decides, as NearbyView.onwardTarget did).
        public var detours: [NearMeCard.Detour]
        public var now: Date
        /// The Settings > Modes choice as the broker's `modes` param (nil = every mode): the list names no stop that no
        /// enabled mode serves (P1-E-4).
        public var modesParam: String?
        /// The station list shipped in the app (Device loads it; nil: the broker's names only).
        public var gazetteer: StationGazetteer?
        public init(saved: [Station] = [], radiusM: Int = 1500, detours: [NearMeCard.Detour] = [], now: Date,
                    modesParam: String? = nil, gazetteer: StationGazetteer?) {
            self.saved = saved; self.radiusM = radiusM; self.detours = detours; self.now = now; self.modesParam = modesParam
            self.gazetteer = gazetteer
        }
    }

    /// K82A: the station and linked twin's modes a LABEL may name: those Settings > Transit Modes leaves on (a station with DLR off no
    /// longer reads "DLR" in its row, marker or card). Data (ids, walks, boards) is untouched; a station with no `modes` is as it was.
    static func labelled(_ s: Station, extra: [String], param: String?) -> (station: Station, extra: [String]) {
        guard param != nil, let own = s.modes else { return (s, extra) }
        var copy = s
        copy.modes = ModeSelection.visibleModes(own + extra.filter { !own.contains($0) }, param: param)
        return (copy, [])
    }

    /// At a station: a fix this close, and this good, puts the rider's halo on the station and draws no separate dot.
    static let atStationMetres = 30.0
    static let maxFixAge: TimeInterval = 180
    static let maxCardRows = 3
    static let maxLineChips = 10
    static let maxOperators = 3

    /// A walk time is the rider's own walk. Round a dropped pin the distances are the pin's, not the rider's, so none is claimed.
    @MainActor
    static func walkMinutes(_ store: NearMeStore, _ s: Station) -> Int? {
        store.pin == nil ? store.walkMinutes(for: s) : nil
    }

    @MainActor
    public static func build(_ store: NearMeStore, _ inputs: Inputs) -> NearMeModel {
        let now = inputs.now
        let linked = store.linked
        let pinnedStations = store.pinned.filter { $0.coordinate?.isUsablePlace == true }
        let source = sourceOf(store.status, now: now)

        let markers: [NearMeMarker] = pinnedStations.enumerated().map { i, s in
            let selected = s.id == store.selected?.id
            let extra = linked[s.id]?.modes ?? []
            return NearMeMarker(id: s.id, name: Sourced(StationSearchCleanup.displayName(s.name), source: source, asOf: now),
                                coordinate: NearMeCoordinate(latitude: s.lat ?? 0, longitude: s.lon ?? 0),
                                glyphs: { let l = labelled(s, extra: extra, param: inputs.modesParam); return StationGlyph.fullCluster(for: l.station, extra: l.extra) }(), walkMinutes: walkMinutes(store, s),
                                isSelected: selected, isBusStop: NearMeReach.isBusStop(s) && !selected,
                                labelPriority: selected ? 0 : i + 1, tubeLines: tubeLines(s, gazetteer: inputs.gazetteer))
        }

        // A fix older than this is not drawn as where the rider is now (the walk times above are from the store's own fix).
        let rider = store.fix.flatMap { f -> NearMeRider? in
            if let at = f.at, now.timeIntervalSince(at) > maxFixAge { return nil }
            let c = NearMeCoordinate(latitude: f.lat, longitude: f.lon)
            // A bus stop that is not selected is only a dot (no halo to draw), so the rider is never "at" it; an unknown accuracy is not good.
            let at = (f.accuracy ?? .infinity) <= 50 ? pinnedStations.first(where: {
                guard let sc = $0.coordinate else { return false }
                if NearMeReach.isBusStop($0) && $0.id != store.selected?.id { return false }
                return RoutePath.metres(Coordinate(latitude: f.lat, longitude: f.lon), sc) <= atStationMetres
            })?.id : nil
            return NearMeRider(coordinate: c, accuracyMetres: f.accuracy, atStationID: at)
        }

        // KF: a selected place the filter hides has no card until the filter lets it back (the selection itself is kept).
        let card = store.selected.flatMap { store.matchesFilter($0, linked: linked) ? $0 : nil }.map { cardModel($0, store: store, linked: linked, inputs: inputs, source: source) }
        let (status, generalEmpty, generalListNote) = statusLines(store, radiusM: inputs.radiusM)
        let frame = framing(store, markers: markers)

        // M0-FIX3 (Change 300): with Location on, the empty map panel says what the map shows, never "turn on Location".
        let mapEmpty = card == nil ? mapEmptyPanel(store, markers: markers, pinnedStations: pinnedStations, framing: frame) : nil
        let emptyCard = mapEmpty?.phrase ?? generalEmpty
        // The list keeps the general words: "No stops on the map" is the map's, not an empty list's.
        let listNote = generalListNote ?? (mapEmpty != nil ? generalEmpty : nil)

        let filteredOut = filteredOutCounts(store, linked: linked, saved: inputs.saved)

        return NearMeModel(
            title: Phrase(.nearMeTitle), mode: store.mode == .map ? .map : .list, status: status,
            pinBanner: store.pin != nil,
            lookupOrigin: store.lastLookupOrigin.map { NearMeCoordinate(latitude: $0.lat, longitude: $0.lon) }, markers: markers, rider: rider,
            pin: store.pin.map { NearMeCoordinate(latitude: $0.lat, longitude: $0.lon) },
            framing: frame, framingRevision: store.framingRevision,
            card: card, emptyCard: card == nil ? emptyCard : nil,
            sections: sections(store, linked: linked, inputs: inputs, source: source),
            // F2: every mode off (Transit Modes, or Underground the only one left with Maps > Underground nearby off) is said, not a bare empty list.
            listNote: ModeSelection.isNone(param: inputs.modesParam) ? Phrase(.stateModesOff) : listNote,
            modeFilter: store.modeFilter, filteredOutMarkers: filteredOut.markers, filteredOutRows: filteredOut.rows,
            emptyNearest: mapEmpty?.nearest,
            modesOff: Set(StationModeFilter.allCases.filter { !$0.isOn(under: store.find.modesParam) }))
    }

    /// M0-FIX3 (Change 300, P2-S-1): what the card slot says on the map when nothing is selected and the lookup is not in trouble,
    /// with Location on (a fix, or a dropped pin). Nil: the general words stand (no place to talk about, or Location really off).
    /// - A place of the selected modes is on the map: "Tap a station on the map."
    /// - None is, all are beyond what the map frames round the rider: "No Underground stops on the map." and the nearest one to show.
    @MainActor
    static func mapEmptyPanel(_ store: NearMeStore, markers: [NearMeMarker], pinnedStations: [Station], framing: NearMeModel.Framing)
        -> (phrase: Phrase, nearest: NearMeEmptyNearest?)? {
        switch store.status {
        case .idle, .loaded: break
        default: return nil
        }
        guard store.fix != nil || store.pin != nil, !markers.isEmpty else { return nil }
        // Round a dropped pin (or with no rider box) the map frames the nearest places: they are on it.
        guard framing.riderCentred, let fix = store.fix else { return (Phrase(.nearMeCardPick), nil) }
        let lats = framing.points.map(\.latitude), lons = framing.points.map(\.longitude)
        guard let minLat = lats.min(), let maxLat = lats.max(), let minLon = lons.min(), let maxLon = lons.max() else { return nil }
        let eps = 1e-6
        let onMap = markers.contains {
            $0.coordinate.latitude >= minLat - eps && $0.coordinate.latitude <= maxLat + eps
                && $0.coordinate.longitude >= minLon - eps && $0.coordinate.longitude <= maxLon + eps
        }
        if onMap { return (Phrase(.nearMeCardPick), nil) }

        let rider = Coordinate(latitude: fix.lat, longitude: fix.lon)
        func metres(_ s: Station) -> Double {
            if let c = s.coordinate { return RoutePath.metres(rider, c) }
            return s.distanceM.map(Double.init) ?? .infinity
        }
        let phrase = store.modeFilter.isEmpty ? Phrase(.nearMeCardNoneOnMapAny)
            : Phrase(.nearMeCardNoneOnMap, text: ["modes": StationModeFilter.names(store.modeFilter)])
        guard let nearest = pinnedStations.min(by: { metres($0) < metres($1) }) else { return (phrase, nil) }
        let name = StationSearchCleanup.displayName(nearest.name)
        let label = walkMinutes(store, nearest).map { Phrase(.nearMeCardNearest, text: ["name": name, "n": String($0)]) }
            ?? Phrase(.nearMeCardNearestNoWalk, text: ["name": name])
        return (phrase, NearMeEmptyNearest(id: nearest.id, label: label))
    }

    /// KF: what the mode filter hides, for the empty state: mappable places (a linked rail twin is not a place of its own) and
    /// list rows (saved and near). Nothing selected: nothing hidden.
    @MainActor
    static func filteredOutCounts(_ store: NearMeStore, linked: [String: Station], saved: [Station]) -> (markers: Int, rows: Int) {
        guard !store.modeFilter.isEmpty else { return (0, 0) }
        let twins = Set(linked.values.map(\.id))
        let places = store.nearby.filter { !twins.contains($0.id) }
        let markers = places.filter { $0.coordinate?.isUsablePlace == true && !store.matchesFilter($0, linked: linked) }.count
        let rows = places.filter { !store.matchesFilter($0, linked: linked) }.count + saved.filter { !store.matchesFilter($0, linked: linked) }.count
        return (markers, rows)
    }

    // MARK: Status

    @MainActor
    static func statusLines(_ store: NearMeStore, radiusM: Int) -> (NearMeModel.Status?, Phrase?, Phrase?) {
        let pinned = store.pin != nil
        let hasRows = !store.nearby.isEmpty
        // M0-FIX3: "turn on Location" only while Location is not on (no fix, no dropped pin): with one, only the search is left to say.
        let search = Phrase(store.fix != nil || pinned ? .nearMeCardSearchOnly : .nearMeCardEmpty)
        switch store.status {
        case .idle, .loaded:
            return (nil, search, nil)
        case .noLocation:
            return (NearMeModel.Status(text: Phrase(.nearMeStatusNoLocation), busy: false, action: .openSettings), search,
                    Phrase(.findNearbyNoLocation))
        case .loading:
            let key: CopyKey = pinned ? .nearMeStatusFindingPin : hasRows ? .nearMeStatusUpdating : .nearMeStatusFinding
            return (NearMeModel.Status(text: Phrase(key), busy: true), pinned ? Phrase(.nearMeStatusFindingPin) : search, nil)
        case .empty(let r):
            let none = Phrase(.nearMeCardNone, text: ["radius": String(r > 0 ? r : radiusM)])
            return (nil, none, none)
        case .offline(let since):
            let text = since.map { Phrase(.findNearbyOffline, text: ["time": clock($0)]) } ?? Phrase(.findNearbyOfflineNone)
            return (NearMeModel.Status(text: text, busy: false), search, hasRows ? nil : Phrase(.findNearbyOfflineNone))
        case .failed:
            return (NearMeModel.Status(text: Phrase(.nearMeStatusFailed), busy: false), search, hasRows ? nil : Phrase(.findNearbyFailed))
        }
    }

    // MARK: Framing

    /// The rider-centred box (R125) when there is a fix and no pin; else the five nearest non-bus stations, the selected one
    /// and the pin.
    @MainActor
    static func framing(_ store: NearMeStore, markers: [NearMeMarker]) -> NearMeModel.Framing {
        func coord(_ c: Coordinate) -> NearMeCoordinate { NearMeCoordinate(latitude: c.latitude, longitude: c.longitude) }
        let selected = markers.first(where: \.isSelected)?.coordinate
        if store.pin == nil, let fix = store.fix {
            let stops = store.pinned.compactMap(\.coordinate)
            let box = StationMapFraming.framePoints(rider: Coordinate(latitude: fix.lat, longitude: fix.lon), stops: stops,
                                                    selected: selected.map { Coordinate(latitude: $0.latitude, longitude: $0.longitude) })
            if !box.isEmpty {
                // M0-FIX3: a place the rider asked to be shown ("Nearest: ...") is framed with the rider though it is past the box.
                if let shown = store.shownID, let target = markers.first(where: { $0.id == shown && $0.isSelected })?.coordinate {
                    return .init(points: box.map(coord) + [target], riderCentred: false)
                }
                return .init(points: box.map(coord), riderCentred: true)
            }
        }
        var points = markers.filter { !$0.isBusStop }.prefix(5).map(\.coordinate)
        if let selected { points.append(selected) }
        if let pin = store.pin { points.append(NearMeCoordinate(latitude: pin.lat, longitude: pin.lon)) }
        return .init(points: Array(points), riderCentred: false)
    }

    // MARK: List

    @MainActor
    static func sections(_ store: NearMeStore, linked: [String: Station], inputs: Inputs, source: Source) -> [NearMeListSection] {
        // A saved station has no lookup of its own: its walk is from the rider's fix to where it stands, not the distance it was
        // saved with (that was from wherever the rider was then). A station also in this lookup uses the lookup's number.
        func savedWalk(_ s: Station) -> Int? {
            guard store.pin == nil else { return nil }
            if let fresh = store.nearby.first(where: { $0.id == s.id }) { return walkMinutes(store, fresh) }
            // The same rule as the rider's dot: an old fix is not where the rider is now (RV N8 6).
            guard let fix = store.fix, fix.at.map({ inputs.now.timeIntervalSince($0) <= maxFixAge }) ?? true else { return nil }
            // A walk past the stations search's reach (Home or Work across London) is not a walk anyone takes: say nothing (RV N8 2).
            guard let c = s.coordinate, c.isUsablePlace,
                  RoutePath.metres(Coordinate(latitude: fix.lat, longitude: fix.lon), c) <= Double(NearMeReach.wideRadius(setting: 0, aroundYou: true))
            else { return nil }
            var here = s
            here.distanceM = nil
            return walkMinutes(store, here)
        }
        func row(_ stored: Station, saved: Bool) -> NearMeListRow {
            let s = withLatestRoutes(stored, store: store)
            let lab = labelled(s, extra: linked[s.id]?.modes ?? [], param: inputs.modesParam)
            let rowSource: Source = saved ? .userEntered : source
            let walk = saved ? savedWalk(s) : walkMinutes(store, s)
            return NearMeListRow(id: s.id, name: Sourced(StationSearchCleanup.displayName(s.name), source: rowSource, asOf: inputs.now),
                                 glyphs: StationGlyph.fullCluster(for: lab.station, extra: lab.extra),
                                 walk: walk.map { Phrase(.nearMeWalk, text: ["n": String($0)]) }, isSaved: saved,
                                 lines: NearMePoint.lines(for: lab.station, extra: lab.extra).map { Sourced($0, source: rowSource, asOf: inputs.now) },
                                 stop: NearMePoint.stop(letter: s.stopLetter), direction: NearMePoint.direction(towards: s.towards, heading: s.heading),
                                 tubeLines: tubeLines(s, gazetteer: inputs.gazetteer))
        }
        var out: [NearMeListSection] = []
        let savedShown = inputs.saved.filter { ModeSelection.matches($0, param: inputs.modesParam) && store.matchesFilter($0, linked: linked) }
        if !savedShown.isEmpty {
            out.append(NearMeListSection(kind: .saved, title: Phrase(.nearMeSectionSaved), rows: savedShown.map { row($0, saved: true) }))
        }
        let hidden = Set(linked.values.map(\.id))
        // Settings > Modes (modesParam) and the Stations pills (store.matchesFilter) both apply: a row must pass each.
        let near = store.nearby.filter { !hidden.contains($0.id) && ModeSelection.matches($0, param: inputs.modesParam) && store.matchesFilter($0, linked: linked) }.map { row($0, saved: false) }
        if !near.isEmpty {
            switch store.title {
            case .nearYou: out.append(NearMeListSection(kind: .near, title: Phrase(.nearMeSectionNear), rows: near))
            case .nearPin: out.append(NearMeListSection(kind: .pin, title: Phrase(.nearMeSectionPin), rows: near))
            case .lastFound(let text):
                out.append(NearMeListSection(kind: .lastFound, title: Phrase(.nearMeSectionLastFound, text: ["text": text]), titleDetail: text, rows: near))
            }
        }
        return out
    }

    /// A stop whose own record has no routes (saved before the broker sent them, or restored from an old cache) takes the routes of
    /// the latest nearby answer; with none known it is left as it is (N9, K24: never invent a route).
    @MainActor
    static func withLatestRoutes(_ s: Station, store: NearMeStore) -> Station {
        let listed = store.nearby.first(where: { $0.id == s.id })
        if let fresh = listed?.lines, !fresh.isEmpty {
            var copy = s
            copy.lines = fresh
            return copy
        }
        // The latest answer lists this bus stop with no routes. That is "no regular buses" only when the answer carries route data
        // (the stop's list is explicitly empty, or a neighbouring stop has routes); an answer with none anywhere (an old broker, an
        // old cache restored at launch) means "don't know", and the row keeps "Bus". Never a wrong answer shown as right.
        if let listed, NearMeReach.isBusStop(listed), listed.kind != "bus-station",
           listed.lines != nil || store.nearby.contains(where: { NearMeReach.isBusStop($0) && !($0.lines ?? []).isEmpty }) {
            guard s.lines?.isEmpty ?? true else { return s }   // a saved copy with its own routes keeps them
            var copy = s
            copy.lines = []
            return copy
        }
        if let seen = store.routes(for: s.id) {
            var copy = s
            copy.lines = seen
            return copy
        }
        return s
    }

    // MARK: Card

    @MainActor
    static func cardModel(_ s: Station, store: NearMeStore, linked: [String: Station], inputs: Inputs, source: Source) -> NearMeCard {
        let now = inputs.now
        let dep = store.departures
        let mine = dep.stationID == s.id
        let rows: [Departure] = mine ? dep.rows : []
        let fetched = dep.fetchedAt ?? now
        let depSource: Source = dep.freshness == .live ? .liveTfL : .cached(age: .seconds(max(0, now.timeIntervalSince(fetched))))
        let walk = walkMinutes(store, s)
        // A distance measured from where a saved list was found is not the rider's walk (RV364 finding 2): none under a last-found list.
        var lastFound = false
        if case .lastFound = store.title { lastFound = true }
        let km = lastFound ? nil : s.distanceM.map(distanceText)
        let distance = km.map { store.pin != nil ? Phrase(.nearMeFromPin, text: ["distance": $0]) : Phrase(.nearMeWalkDistance, text: ["distance": $0]) }
        let extra = linked[s.id]?.modes ?? []

        var chips: [NearMeCard.LineChip] = []
        for d in rows where d.mode != "national-rail" && d.mode != "rail" {
            let chip = NearMeCard.LineChip(line: d.line, mode: d.mode)
            if !chips.contains(chip), chips.count < NearMeModelBuilder.maxLineChips { chips.append(chip) }
        }
        var operators: [String] = []
        if linked[s.id] != nil {
            for d in rows { if let o = d.operatorName, !o.isEmpty, !operators.contains(o), operators.count < maxOperators { operators.append(o) } }
        }

        let cardRows: [NearMeCard.Row] = rows.prefix(maxCardRows).enumerated().map { i, d in
            let label = DirectionLabel.legacy(sign: d.direction, workedOut: nil)
            let direction = label.map(TripDirectionModel.init).flatMap { $0.isEmpty ? nil : $0 }
            return NearMeCard.Row(
                id: i, line: d.line, mode: d.mode,
                destination: Sourced(StationSearchCleanup.displayName(d.destination), source: depSource, asOf: fetched),
                direction: direction, point: NearMePoint.phrase(mode: d.mode, point: d.platform),
                countdown: Sourced(d.countdownText(now: now, listedAt: dep.fetchedAt), source: depSource, asOf: fetched))
        }

        return NearMeCard(
            stationID: s.id, name: Sourced(StationSearchCleanup.displayName(s.name), source: source, asOf: now),
            stop: NearMePoint.stop(letter: s.stopLetter), direction: NearMePoint.direction(towards: s.towards, heading: s.heading),
            walk: walk.map { Phrase(.nearMeWalk, text: ["n": String($0)]) }, distance: distance,
            glyphs: { let l = labelled(s, extra: extra, param: inputs.modesParam); return StationGlyph.fullCluster(for: l.station, extra: l.extra) }(), kind: kindLabel(s), operators: operators, lineChips: chips,
            rows: cardRows, notes: notes(s, dep: dep, mine: mine, hasRows: !rows.isEmpty, fetched: dep.fetchedAt),
            openBoard: Phrase(.nearMeOpenBoard), detours: inputs.detours,
            tubeLines: tubeLines(s, gazetteer: inputs.gazetteer))
    }

    /// The Underground lines a station is served by. The broker lists line names only for bus stops, so a nearby station's come
    /// from the gazetteer shipped in the app (by its id, or a hub's TfL station ids); the broker's own names win when it sends any.
    static func tubeLines(_ s: Station, gazetteer: StationGazetteer?) -> [String] {
        let own = StationGlyph.undergroundLines(in: s.lines)
        return own.isEmpty ? StationGlyph.undergroundLines(in: gazetteer?.lines(forID: s.id)) : own
    }

    static func kindLabel(_ s: Station) -> Phrase? {
        switch s.kind {
        case "bus-stop": Phrase(.nearMeKindBusStop)
        case "bus-station": Phrase(.nearMeKindBusStation)
        case "pier": Phrase(.nearMeKindPier)
        default: nil
        }
    }

    /// What the card says about its departures, never silence: loading, old, unavailable, empty, or a partial list.
    static func notes(_ s: Station, dep: NearMeStore.Departures, mine: Bool, hasRows: Bool, fetched: Date?) -> [Phrase] {
        guard mine else { return [Phrase(.nearMeDeparturesLoading)] }
        var out: [Phrase] = []
        switch dep.freshness {
        case .none, .loading:
            if !hasRows { out.append(Phrase(.nearMeDeparturesLoading)) }
        case .live:
            if !hasRows { out.append(Phrase(NearMeReach.isBusStop(s) ? .nearMeDeparturesNoneStop : .nearMeDeparturesNone)) }
        case .old:
            out.append(Phrase(.nearMeDeparturesStale, text: ["time": fetched.map(clock) ?? "earlier"]))
        case .unavailable:
            out.append(Phrase(.nearMeDeparturesUnavailable))
        }
        if let notice = dep.notice, !notice.isEmpty { out.append(Phrase(.nearMeDeparturesNotice, text: ["notice": notice])) }
        if dep.linkedRailMissing { out.append(Phrase(.nearMeDeparturesRailUnavailable)) }
        return out
    }

    // MARK: Small helpers

    static func sourceOf(_ status: NearMeStore.Status, now: Date) -> Source {
        if case .offline(let since?) = status { return .cached(age: .seconds(max(0, now.timeIntervalSince(since)))) }
        return .liveTfL
    }

    static func distanceText(_ metres: Int) -> String {
        metres < 1000 ? "\(max(0, metres)) m" : String(format: "%.1f km", Double(metres) / 1000)
    }

    /// 08:14, London time (the app's times are London's).
    static func clock(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.timeZone = TimeZone(identifier: "Europe/London")
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }
}
