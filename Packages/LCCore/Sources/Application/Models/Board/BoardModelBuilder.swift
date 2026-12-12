import Domain
import Foundation

extension BoardModel {
    /// Builds the board screen model from the feed's state. Pure: the same
    /// inputs give the same model (tested in CommuterChassisTests).
    ///
    /// - Parameters:
    ///   - stationName: the board's station, as the person chose it.
    ///   - isNationalRail: a CRS board (arrivals possible, reasons, coaches).
    ///   - stationGlyph: what the station's own id says it is (a bus stop, a Tube station), for the header when the board's rows
    ///     say nothing (no departures yet or at night: N9, K23). Rows still decide when there are some.
    ///   - state: the feed's state for the selected tab's board.
    ///   - modesOff: Settings holds no transit mode (P1-E-4): the board says so, never "No departures".
    ///   - hiddenModes: the app's mode tokens this stop serves that Settings > Transit Modes has switched off (M0-FIX1, P2-T-1): an
    ///     empty answer then says so, never "No departures" (the request left those modes out, so the stop is empty by the rider's own choice).
    ///   - routeMarks: each wire row's mark for the saved route, in the board's order; empty when nothing is marked.
    ///   - capabilities: what the provider serves; Arrivals is offered only
    ///     with `arrivalsBoard` (ADR-007).
    public static func make(
        stationName: String, isNationalRail: Bool, state: LoadState<BoardData>, capabilities: BrokerStatus,
        tab: BoardTab, filter: BoardFilter, expandedRowID: String?, stationGlyph: StationGlyph? = nil, modesOff: Bool = false,
        hiddenModes: [String] = [], routeMarks: [RouteMark?] = []
    ) -> BoardModel {
        var tabs: [BoardTab] = [.departures]
        if isNationalRail && capabilities.has(.arrivalsBoard) { tabs.append(.arrivals) }
        tabs.append(.platforms)
        let selectedTab = tabs.contains(tab) ? tab : .departures
        let provider = Phrase(isNationalRail ? .providerNationalRail : .providerTfL)
        let station = Sourced(stationName, source: .userEntered, asOf: .distantPast)

        let data = state.value
        let allRows = data.map { rows(from: $0, routeMarks: routeMarks) } ?? []
        let filters = filterChips(for: allRows)
        let selectedFilter = filters.contains(filter) ? filter : .all
        let shown = allRows.filter { matches($0, selectedFilter) }
        let onlyBuses = !allRows.isEmpty && allRows.allSatisfy { $0.mode == .bus }
        let hasReplacement = allRows.contains { $0.mode == .replacementBus }
        // A replacement bus is the station's own service: with only buses beside it the station keeps the train.
        let rowLead = StationGlyph.lead(modes: allRows.map { $0.mode.rawValue })
        let headerGlyph = (hasReplacement && (rowLead == nil || rowLead == .bus)) ? .nationalRail
            : rowLead ?? stationGlyph.flatMap { $0 == .neutral ? nil : $0 } ?? (isNationalRail ? .nationalRail : .neutral)

        var freshness: BoardFreshness
        var content: BoardContent
        switch state {
        case .loading:
            freshness = .none
            content = .loading
        case .loaded(let d):
            // The data's own time, never the fetch clock (R43): a fresh fetch of TfL data a minute old is a minute old.
            // R160: data already over two minutes old when it arrived is stale, never "Live" (the feed stopped moving).
            freshness = d.wasStaleAtFetch ? .stale(fetchedAt: d.dataAsOf) : .live(fetchedAt: d.dataAsOf)
            content = contentFor(d, all: allRows, shown: shown, tab: selectedTab, provider: provider)
        case .stale(let d, _):
            freshness = .stale(fetchedAt: d.dataAsOf)
            content = contentFor(d, all: allRows, shown: shown, tab: selectedTab, provider: provider)
        case .offline(let d, let since):
            freshness = .offline(since: since)
            // With nothing ever loaded there is no "last updated" time to give.
            content = d.map { contentFor($0, all: allRows, shown: shown, tab: selectedTab, provider: provider) } ?? .failed(Phrase(.stateOfflineNoData))
        case .failed:
            freshness = .none
            content = .failed(Phrase(.stateFailed, ["provider": .phrase(provider)]))
        case .empty:
            freshness = .none
            content = .empty(Phrase(selectedTab == .arrivals ? .stateEmptyArrivals : .stateEmptyBoard))
        }
        // M0-FIX1 (P2-T-1): an empty answer for a stop whose mode the rider switched off is not "no departures". Only the plain
        // empty board is replaced (rows, a failure, "can't show departures for this stop" and loading are each their own truth).
        if !hiddenModes.isEmpty, allRows.isEmpty,
           content == .empty(Phrase(.stateEmptyBoard)) || content == .empty(Phrase(.stateEmptyArrivals)) {
            content = .empty(modesHiddenPhrase(hiddenModes))
        }
        // The request carried modes=none: whatever came back (or has not yet) is the person's own choice, never "No departures".
        if modesOff {
            freshness = .none
            content = .empty(Phrase(.stateModesOff))
        }

        let messages = (data?.board.messages ?? []).map { Sourced($0.text, source: data?.source ?? .liveTfL, asOf: data?.fetchedAt ?? .distantPast) }

        // P1-C-5: the hint tells the rider to tap a departure; with no departures (empty, refused, loading) there is none.
        var footerHint: Phrase?
        if case .rows = content { footerHint = hint(onlyBuses: onlyBuses, hasCallingPoints: allRows.contains { !$0.callingPoints.isEmpty }) }

        // P3-B-2: a bus stop with no row yet (or none at all) is still a stop: its tab reads "Stops", never "Platforms".
        var model = BoardModel(
            station: station, tabs: tabs, selectedTab: selectedTab, filters: filters, selectedFilter: selectedFilter,
            content: content, platformGroups: groups(shown), messages: messages, freshness: freshness,
            provider: provider, hint: footerHint,
            expandedRowID: shown.contains { $0.id == expandedRowID } ? expandedRowID : nil,
            points: allRows.isEmpty && headerGlyph == .bus ? .stops : points(allRows), servesOnlyBuses: onlyBuses, headerGlyph: headerGlyph, pointKinds: pointKinds(allRows))
        model.lastFetchedAt = data?.fetchedAt
        return model
    }

    /// "Underground is switched off in Settings › Transit Modes" (one mode), "Underground and DLR are switched off ..." (several).
    static func modesHiddenPhrase(_ tokens: [String]) -> Phrase {
        let names = tokens.compactMap { token -> Phrase? in
            let filter: StationModeFilter? = switch token {
            case "tube": .tube
            case "overground": .overground
            case "dlr": .dlr
            case "elizabeth-line": .elizabethLine
            case "tram": .tram
            case "bus": .bus
            case "rail": .rail
            default: nil
            }
            return filter?.label
        }
        if names.count == 1, let one = names.first { return Phrase(.stateModeHidden, ["mode": .phrase(one)]) }
        let joined = names.dropLast().map { $0.text() }.joined(separator: ", ")
        let text = names.count > 1 ? joined + " and " + (names.last?.text() ?? "") : ""
        return names.isEmpty ? Phrase(.stateEmptyBoard) : Phrase(.stateModesHidden, text: ["modes": text])
    }

    /// The footer hint. A tap follows the vehicle; "Stops for calling points" is named only on a board that has some (a
    /// TfL board's rows carry none, so it never names a control that is not there; R89).
    static func hint(onlyBuses: Bool, hasCallingPoints: Bool) -> Phrase {
        switch (onlyBuses, hasCallingPoints) {
        case (true, true): Phrase(.boardHintBus)
        case (true, false): Phrase(.boardHintBusFollow)
        case (false, true): Phrase(.boardHint)
        case (false, false): Phrase(.boardHintFollow)
        }
    }

    static func contentFor(_ d: BoardData, all: [BoardRowModel], shown: [BoardRowModel], tab: BoardTab, provider: Phrase) -> BoardContent {
        if d.board.servicesUnavailable == true { return .empty(Phrase(.stateServicesUnavailable)) }
        // The broker knows the stop but no source can answer for it: say so; an empty list would read as "no trains" (KJ, P1-C-1).
        // Also a board that is empty while the broker lists a mode it could not get an answer for (a rail part that failed):
        // the empty list is not the whole answer (KJ2, review finding 2).
        if all.isEmpty && d.board.droppedRows == 0 && (d.board.stopStatus == "noSource" || !(d.board.missingModes ?? []).isEmpty) {
            return .empty(Phrase(.stateStopNoSource))
        }
        // The provider sent rows and none could be read (a bad row, a time nobody can parse): that is a failure to
        // show, never "No departures" (R24, audit P1-8).
        if all.isEmpty && (!d.board.rows.isEmpty || d.board.droppedRows > 0) {
            return .failed(Phrase(.stateFailed, ["provider": .phrase(provider)]))
        }
        if shown.isEmpty { return .empty(Phrase(d.board.isArrivals ? .stateEmptyArrivals : .stateEmptyBoard)) }
        return .rows(shown)
    }

    // MARK: Rows

    static func rows(from d: BoardData, routeMarks: [RouteMark?] = []) -> [BoardRowModel] {
        let src = d.source
        let at = d.fetchedAt
        func s<T: Sendable>(_ v: T) -> Sourced<T> { Sourced(v, source: src, asOf: at) }
        var seen: [String: Int] = [:]
        var seenKeys: [String: Int] = [:]
        var seenServiceIDs: Set<String> = []

        return d.board.rows.enumerated().compactMap { index, r -> BoardRowModel? in
            // A time with no UTC offset is London local time (Darwin, the planner); a row with only one of the two
            // times is still a row. Only a row with neither readable is dropped (the board then says so).
            // The steady time (R12), when the feed holds one for this service: a time that flips a minute every poll
            // is shown once. It only ever stands in for a live estimate the row has.
            let steady = r.memoryKey.flatMap { d.steadyExpected[$0] }
            let expected = date(r.expectedAt).map { raw in steady ?? raw }
            guard BoardRowIdentity.isReadable(r), let timetable = date(r.scheduledAt) ?? expected else { return nil }
            // R237: a row with no status is a TfL prediction (no timetable): its "scheduled" is the same raw prediction, and
            // drawn beside the steadied countdown it flipped a minute every poll (and read "late" when the held time was
            // later). The column is the steadied time the countdown counts to. A timetabled row (status) keeps its timetable.
            let hasStatus = !(r.status ?? "").isEmpty
            let scheduled = (!hasStatus && steady != nil) ? (expected ?? timetable) : timetable
            let cancelled = DepartureTiming.isCancelledStatus(r.status)
            let delayed = DepartureTiming.isDelayedStatus(r.status)
            let lastExpected = r.memoryKey.flatMap { d.lastExpected[$0] }
            let serviceId = Placeholder.clean(r.serviceId), vehicleId = Placeholder.vehicleID(r.vehicleId)
            if let sid = serviceId, !seenServiceIDs.insert(sid).inserted { return nil }

            // A status is drawn only when the provider gives one (National
            // Rail). TfL publishes predictions with no timetable, so "On
            // time" would be invented (data-honesty rule 1).
            let late = expected.map { $0.timeIntervalSince(scheduled) >= 60 } ?? false
            let status: Phrase?
            if cancelled {
                status = Phrase(.boardCancelled)
            } else if !hasStatus {
                status = nil
            } else if let expected, abs(expected.timeIntervalSince(scheduled)) >= 60 {
                status = Phrase(.boardExpected, text: ["time": BoardFormat.clock(expected)])
            } else if delayed && expected == nil {
                // Late with no estimate: say what it last expected, if we ever saw one (R22).
                status = lastExpected.map { Phrase(.boardDelayedLastExpected, text: ["time": BoardFormat.clock($0)]) } ?? Phrase(.boardDelayed)
            } else {
                status = Phrase(.boardOnTime)
            }

            // R304: a stand-in destination ("Check Front of Train") is no place; the row says so in words.
            let shown = r.shownDestination
            let destination = (shown.isEmpty && r.destinationIsStandIn) ? Phrase(.boardDestinationUnknown).text() : shown
            // A rail row's `via` is on its destinations, worded as the board prints it ("via Gravesend"). A tube row has one on the
            // row itself, a branch from TfL's towards ("Bank"): worded by Copy, never a guess when TfL names none (R400).
            var vias = (r.destinations ?? []).compactMap(\.via).filter { !$0.isEmpty }.map { s($0) }
            if vias.isEmpty, let branch = Placeholder.clean(r.via) { vias = [s(Phrase(.boardViaBranch, text: ["place": branch]).text())] }

            let pointKind = r.boardingPointKind
            let direction = rowDirection(r, destination: destination)
            let point = boardingPoint(r, kind: pointKind)

            // A stable id: the service or vehicle, else what the row says (a repeat of a service is "#1", "#2"...).
            let id = BoardRowIdentity.id(for: r, seen: &seen)
            let scrollKey = BoardRowIdentity.scrollKey(for: r, seen: &seenKeys)
            // The feed keeps a seen change through a blank poll as memory; it is drawn only while the row itself says
            // that platform (R27 review 1: a blank from Darwin may mean the platform was withdrawn). The feed keys a
            // repeated service the same way as the row id.
            let change = serviceId.flatMap { _ in d.platformChanges[id] }
                .flatMap { $0.to == PlatformFormatting.announced(r.platform) ? $0 : nil }
            let uncertainty: Phrase? = switch r.uncertainty {
            case "Delay": Phrase(.boardMayBeDelayed)
            case "Cancellation": Phrase(.boardMayBeCancelled)
            case "Other": Phrase(.boardMayBeDisrupted)
            default: nil
            }
            let origin = d.board.isArrivals ? r.origins?.first.map { Phrase(.boardFrom, text: ["origin": $0.name]) } : nil
            let terminus: Phrase? = r.terminatesHere == true ? Phrase(.boardTerminatesHere) : (r.startsHere == true ? Phrase(.boardStartsHere) : nil)
            let reason = (cancelled ? r.cancelReason : r.delayReason).flatMap { $0.isEmpty ? nil : s($0) }

            let calls = (r.callingPoints ?? []).enumerated().map { i, c in
                CallingPointModel(
                    id: i, name: s(c.name),
                    scheduled: c.scheduledAt.flatMap(date).map { s($0) },
                    expected: c.expectedAt.flatMap(date).map { s($0) },
                    cancelled: c.cancelled ?? false)
            }

            var row = BoardRowModel(
                id: id, mode: r.wireMode, line: s(BoardRowIdentity.displayLine(r)),
                lineShort: r.operatorCode.flatMap { $0.isEmpty ? nil : s($0) },
                scheduled: s(scheduled), expected: expected.map { s($0) }, lastExpected: lastExpected,
                destination: s(destination), vias: vias, origin: origin, direction: direction, pointKind: pointKind,
                platform: point.isEmpty ? nil : s(point),
                platformChange: change.map { Phrase(.boardPlatformChanged, text: ["p": $0.to]) },
                status: status, isCancelled: cancelled, isDelayed: delayed || late,
                reason: reason, uncertainty: uncertainty,
                coaches: r.coaches.flatMap { $0 > 0 ? Phrase(.boardCoaches, text: ["n": String($0)]) : nil },
                terminus: terminus,
                replacementBus: r.wireMode == .replacementBus ? Phrase(.boardReplacementBus) : nil,
                currentLocation: Placeholder.clean(r.currentLocation).map { s($0) },
                callingPoints: calls, alsoLines: (r.alsoLines ?? []).filter { !$0.isEmpty }, serviceId: serviceId, vehicleId: vehicleId, dataAsOf: d.dataAsOf,
                scrollKey: scrollKey)
            row.clockOffset = d.clockOffset
            row.clockUnknown = d.clockUnknown
            row.routeMark = routeMarks.indices.contains(index) ? routeMarks[index] : nil
            row.signageTowards = (pointKind == .platform || pointKind == .unknown) ? Placeholder.destination(r.towards) : nil
            return row
        }
    }

    /// The row's direction (CLAUDE.md "the direction label is the rider's sanity check"): `BoardRowWire.shownDirection`,
    /// the one rule the trip opened from this row reads too (R163). The sign word or a bus stop flag alone, else the
    /// heading the broker worked out.
    static func rowDirection(_ r: BoardRowWire, destination: String) -> TripDirectionModel? {
        r.shownDirection(destination: destination).map(TripDirectionModel.init).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Where the row's vehicle stops, as the board shows it; "" when nothing true is known.
    /// - A bus stop's letter: the broker sends it as the platform, and on its own as `stopLetter`.
    /// - Darwin's "BUS" on a rail replacement bus is no stop letter (review, 14 Oct).
    /// - A pier's berth named by the trip's direction (TfL "outbound"/"inbound") is no pier (`cleanPlatform`).
    static func boardingPoint(_ r: BoardRowWire, kind: BoardingPointKind) -> String {
        let announced = PlatformFormatting.announced(r.platform)
        switch kind {
        case .stopLetter:
            if r.wireMode == .replacementBus, announced.caseInsensitiveCompare("bus") == .orderedSame { return "" }
            return announced.isEmpty ? (Placeholder.platform(r.stopLetter) ?? "") : announced
        case .pier:
            return PlatformFormatting.cleanPlatform(r.platform)
        case .platform, .stand, .unknown:
            return announced
        }
    }

    static func date(_ iso: String) -> Date? {
        iso.isEmpty ? nil : DepartureFormatting.date(fromISO8601: iso)
    }

    // MARK: Filters and groups

    /// All, then each platform (when there are two to eight), then each
    /// operator (when there are two or more).
    ///
    /// R32: a joined platform ("13/14/15", a train that may use any of them) is a chip per platform, not one odd chip; a
    /// line TfL also lists a train under (`alsoLines`) is a line chip too.
    static func filterChips(for rows: [BoardRowModel]) -> [BoardFilter] {
        var chips: [BoardFilter] = [.all]
        let platforms = orderedUnique(rows.flatMap { platformParts($0) }).sorted(by: platformOrder)
        if (2...8).contains(platforms.count) { chips += platforms.map { .platform($0) } }
        let operators = orderedUnique(rows.flatMap { [$0.line.value] + $0.alsoLines })
        if operators.count >= 2 { chips += operators.map { .operatorName($0) } }
        return chips
    }

    static func matches(_ row: BoardRowModel, _ filter: BoardFilter) -> Bool {
        switch filter {
        case .all: true
        case .platform(let p): row.platform?.value == p || platformParts(row).contains(p)
        case .operatorName(let o): row.line.value == o || row.alsoLines.contains(o)
        }
    }

    /// "13/14/15" is platforms 13, 14 and 15; "4" is 4; nothing is none. Only a platform is split: a pier's or a bus
    /// stop's name is whole.
    static func platformParts(_ row: BoardRowModel) -> [String] {
        guard let value = row.platform?.value else { return [] }
        guard row.pointKind == .platform || row.pointKind == .unknown else { return [value] }
        let parts = value.split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return parts.isEmpty ? [value] : parts
    }

    /// Rows by platform in platform order; rows with no platform shown go last, headed "Platform not yet known" (R143;
    /// the group's id stays the dash, which no real platform is).
    static func groups(_ rows: [BoardRowModel]) -> [PlatformGroupModel] {
        let keys = orderedUnique(rows.compactMap { $0.platform?.value }).sorted(by: platformOrder)
        var out: [PlatformGroupModel] = keys.compactMap { p in
            let rs = rows.filter { $0.platform?.value == p }
            guard let first = rs.first, let platform = first.platform else { return nil }
            // "Platform 2 · next: Luton"; at a bus stop "Stop M · next: North Greenwich" (by the row's own mode).
            // For tube platforms shared by multiple lines (alsoLines), the heading shows the combined line names
            // ("District and Circle · Platform 2") in place of the destination — matching the station sign.
            let heading: Phrase
            if (first.pointKind == .platform || first.pointKind == .unknown) && !first.alsoLines.isEmpty {
                let allNames = ([first.line.value] + first.alsoLines).filter { !$0.isEmpty }
                heading = Phrase(.boardPlatformGroupLines, text: ["lines": Self.platformLinesLabel(allNames), "p": p])
            } else if first.pointKind == .platform || first.pointKind == .unknown {
                heading = Phrase(.boardPlatformGroup, text: ["p": p, "destination": first.destination.value])
            } else {
                heading = Phrase(.boardPointGroup, ["place": .phrase(first.platformPhrase), "destination": .text(first.destination.value)])
            }
            return PlatformGroupModel(platform: platform, heading: heading, direction: first.direction, rows: rs)
        }
        let unplaced = rows.filter { $0.platform == nil }
        if let first = unplaced.first {
            out.append(PlatformGroupModel(
                platform: Sourced("-", source: first.scheduled.source, asOf: first.scheduled.asOf),
                heading: first.pointKind.notYetKnown, direction: nil, rows: unplaced))
        }
        return out
    }

    /// ["District", "Circle"] → "District and Circle"; two+ names join last with "and" (no Oxford comma).
    static func platformLinesLabel(_ names: [String]) -> String {
        guard names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + names.last!
    }

    /// Platforms, stops or both, by the rows that show one (a rail replacement bus with no stop letter does not
    /// turn a station's Platforms tab into "Platforms & stops"); with none shown, by every row.
    static func points(_ rows: [BoardRowModel]) -> BoardPoints {
        let placed = rows.filter { $0.platform != nil }
        return BoardPoints((placed.isEmpty ? rows : placed).map(\.pointKind))
    }

    /// Each platform or stop value and what it names (the first row on it decides).
    static func pointKinds(_ rows: [BoardRowModel]) -> [String: BoardingPointKind] {
        var out: [String: BoardingPointKind] = [:]
        for r in rows { if let p = r.platform?.value, out[p] == nil { out[p] = r.pointKind } }
        return out
    }

    static func platformOrder(_ a: String, _ b: String) -> Bool {
        a.compare(b, options: .numeric) == .orderedAscending
    }

    static func orderedUnique(_ xs: [String]) -> [String] {
        var seen = Set<String>()
        return xs.filter { seen.insert($0).inserted }
    }
}

/// One rule for "which row is this": the id a row gets on the board, and the way back from an id (or a service, or a
/// vehicle) to the raw row, so the store opens exactly the row the rider saw (R89). The builder and the store both
/// use this; neither repeats the rule.
public enum BoardRowIdentity {
    /// A row is on the board only when one of its two times can be read (`BoardModel.rows`).
    public static func isReadable(_ r: BoardRowWire) -> Bool {
        BoardModel.date(r.scheduledAt) != nil || BoardModel.date(r.expectedAt) != nil
    }

    /// The line the board shows: the operator (National Rail) when there is one, else the line.
    public static func displayLine(_ r: BoardRowWire) -> String { Placeholder.clean(r.operatorName) ?? r.line }

    /// The service id the row carries, placeholders removed.
    public static func serviceID(_ r: BoardRowWire) -> String? { Placeholder.clean(r.serviceId) }
    /// The vehicle id the row carries, placeholders removed.
    public static func vehicleID(_ r: BoardRowWire) -> String? { Placeholder.vehicleID(r.vehicleId) }

    /// A stable id: the service or vehicle, else what the row says; a repeat gets "#2", "#3"... in board order.
    static func id(for r: BoardRowWire, seen: inout [String: Int]) -> String {
        var id = serviceID(r) ?? vehicleID(r).map { "\(r.line)/\($0)" } ?? "\(r.line)/\(r.destination)/\(r.scheduledAt)"
        if let n = seen[id] { seen[id] = n + 1; id += "#\(n + 1)" } else { seen[id] = 0 }
        return id
    }

    /// The key a row's PLACE on screen is held by (Change 263, K17: a refresh keeps the rider's place), not what the row is.
    /// The id above names the departure exactly, so for a row with no service and no real vehicle (a tube "000", every DLR
    /// train) it carries the time (R150: a tap on a train that has moved on never opens the next one). TfL's `scheduledAt` is
    /// its expected arrival and moves on every poll, so that id is new each refresh and says nothing about where the rider
    /// was. The place is "the nth row to that destination": line and destination, "#n" for repeats in board order. A row
    /// with a service or vehicle keeps its id.
    static func scrollKey(for r: BoardRowWire, seen: inout [String: Int]) -> String {
        var key = serviceID(r) ?? vehicleID(r).map { "\(r.line)/\($0)" } ?? "\(r.line)/\(r.destination)"
        if let n = seen[key] { seen[key] = n + 1; key += "#\(n + 1)" } else { seen[key] = 0 }
        return key
    }

    /// Every readable row's scroll key, in board order (exactly `BoardModel`'s rows).
    static func scrollKeys(_ rows: [BoardRowWire]) -> [String] {
        var seen: [String: Int] = [:]
        return rows.compactMap { r in isReadable(r) ? scrollKey(for: r, seen: &seen) : nil }
    }

    /// Every row the board shows, in order, with its id (exactly `BoardModel`'s rows).
    public static func keyed(_ rows: [BoardRowWire]) -> [(id: String, row: BoardRowWire)] {
        var seen: [String: Int] = [:]
        return rows.compactMap { r in isReadable(r) ? (id: id(for: r, seen: &seen), row: r) : nil }
    }
}

extension BoardRowModel {
    /// What a tap on the row sends, in every skin (R89): open this exact row's vehicle (the store resolves the row's own
    /// id, "#n" included, never a service or vehicle that merely matches). A row with no service or vehicle id (a DLR
    /// train, a tube "000") opens too: it is followed by the held tracker. Where a board cannot open a departure the
    /// store expands the row instead. The small "Stops" control is the way to expand a row that can also be followed.
    public var tapIntent: Intent { .openRow(id: id) }
}
