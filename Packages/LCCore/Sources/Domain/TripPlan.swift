import Foundation

// MARK: - Which departures serve the trip

/// What is known about National Rail trains, which carry no direction of their own: handed to the plan by whoever learns it
/// (`CommuteTabStore` the calls; nobody places a terminus yet). The default knows nothing.
public struct RailFacts: Sendable, Equatable {
    /// Where trains terminate, by the terminus's `placeKey`.
    public var termini: [String: Coordinate]
    /// R193 (Change 194): the stations a train calls at after the boarding station, by Darwin RID (from `callsAfter`), as the
    /// broker's service calls gave them; a train not here has unknown calls.
    public var callsByRID: [String: [String]]

    public init(termini: [String: Coordinate] = [:], callsByRID: [String: [String]] = [:]) {
        self.termini = termini
        self.callsByRID = callsByRID
    }
}

/// Built from the Journey Planner's answers for origin -> destination.
/// Each answer's first non-walking leg says which line to board and
/// (newer broker) which terminating destinations serve it.
public struct TripPlan: Sendable {
    public struct Service: Sendable {
        public let lineKey: String
        public let directions: [String]
        /// `directions` as `containmentKey`s, index for index: what a destination may be found inside (R20).
        public let containmentDirections: [String]
        public let route: JourneyRoute
        /// Compass directions the leg actually travels (from its drawn
        /// path), e.g. ["eastbound", "southbound"]. Empty when unknown.
        public let headings: [String]
    }

    public let routes: [JourneyRoute]
    public let services: [Service]
    /// J9: when set, `route(for:)` only matches departures whose line key equals this.
    /// CommuteModel sets it to the first (chosen) route's line so that planner alternatives
    /// on other lines do not appear on the Commute board as if they were the rider's train.
    /// nil (default) preserves the existing behaviour: all services are candidates.
    public let scopedToLineKey: String?
    public let rail: RailFacts

    public static let empty = TripPlan(routes: [])

    public init(routes: [JourneyRoute], scopedToLine: String? = nil, rail: RailFacts = RailFacts()) {
        self.routes = routes
        self.rail = rail
        self.scopedToLineKey = scopedToLine.flatMap { line in
            let k = Self.lineKey(line); return k.isEmpty ? nil : k
        }
        services = routes.compactMap { route in
            guard let leg = route.legs.first(where: { !$0.isWalking }) else { return nil }
            let line = leg.lineName?.isEmpty == false ? leg.lineName! : leg.label
            let named = (leg.directions ?? []).filter { !Self.placeKey($0).isEmpty }
            return Service(lineKey: Self.lineKey(line), directions: named.map(Self.placeKey),
                           containmentDirections: named.map(Self.containmentKey),
                           route: route, headings: Self.headings(of: leg))
        }
    }

    public var hasDirectionData: Bool { services.contains { !$0.directions.isEmpty } }

    /// True when a train ending at `terminus` is heading away from where
    /// this leg goes.
    private static func headsAway(_ leg: JourneyLeg, terminus: Coordinate) -> Bool {
        let path = leg.coordinates
        guard let a = path.first, let b = path.last, path.count > 1 else { return false }
        let k = cos(a.latitude * .pi / 180)
        let legNorth = b.latitude - a.latitude, legEast = (b.longitude - a.longitude) * k
        let endNorth = terminus.latitude - a.latitude, endEast = (terminus.longitude - a.longitude) * k
        return legNorth * endNorth + legEast * endEast < 0
    }

    /// The planner route a board departure belongs to, or nil if that
    /// train does not serve the trip.
    public func route(for departure: Departure, lineOnly: Bool = false) -> JourneyRoute? {
        // R193 (Change 194): a National Rail row is matched by its time and where it calls, never by a name.
        if Self.isNationalRail(departure) { return railRoute(for: departure) }
        let line = Self.lineKey(departure.line)
        // J9: when the plan is scoped to the chosen leg's line, reject other lines
        if let scope = scopedToLineKey, line != scope { return nil }
        let destination = Self.placeKey(departure.destination)
        for service in services where service.lineKey == line {
            // A westbound train is never the way to somewhere east of
            // you, whatever line it is on. Not for a tube row (K44, JB 21 Oct "Tube trains follow the platform sign"): a tube
            // platform is signed by the line's convention, not by the leg's geography, and the Circle's loop is signed
            // "Eastbound" on its west chord (Aldgate -> St James's Park), so the opposite rule refused the right train.
            // A named leg still decides by destination below, except on the line-only fallback, which has no destination
            // check: there the opposite rule stays, or every train on the line would match either way (K44 review H1).
            let fallbackOfNamedLeg = lineOnly && !service.directions.isEmpty
            let tubeFollowsSign = departure.mode.lowercased() == "tube" && !fallbackOfNamedLeg
            if !tubeFollowsSign,
               service.headings.contains(where: { Self.opposite[$0] == departure.direction.lowercased() }) { continue }
            // M0-X-D5-1 (Change 299): on that fallback the opposite rule alone let a row signed ACROSS the leg through: a
            // Jubilee leg North Greenwich -> West Ham (runs north) named Stratford, with only Westbound Stanmore rows on the
            // board, took the Stanmore train as the plan's train (hero with Track). There a compass sign must be one of the
            // leg's own headings (8-point: up to two words); with no worked-out heading nothing says the row is the leg's,
            // so it is refused rather than guessed. Where that refusal may hide a RIGHT train (a tube sign follows the line's
            // convention, so the D5 Jubilee's own Eastbound train is across its northbound leg too) the hero says the sign
            // could not be judged (`signUnjudged` below, review F1), never a silent "not on the board". The strict path (a
            // named leg by destination, an unnamed tube leg by its line) is unchanged.
            let sign = departure.direction.lowercased().trimmingCharacters(in: .whitespaces)
            if fallbackOfNamedLeg, Self.compassWords.contains(sign), !service.headings.contains(sign) { continue }
            // The line-only fallback has no destination check, so a train with no direction of its own (National Rail)
            // must still not head away from the leg: a Dartford train is not the way to Charlton (R91, Change 152).
            // If we cannot yet place its terminus (the lookup is async, capped and not retried) nothing says which way
            // it runs, so the fallback refuses it rather than guess; the hero then says NEXT ON YOUR PLAN.
            if lineOnly, departure.direction.isEmpty, !service.directions.isEmpty,
               rail.termini[Self.placeKey(departure.destination)] == nil { continue }
            if departure.direction.isEmpty, service.directions.isEmpty || lineOnly,
               let terminus = rail.termini[Self.placeKey(departure.destination)],
               let leg = service.route.legs.first(where: { !$0.isWalking }), Self.headsAway(leg, terminus: terminus) { continue }
            // A bus's destination is TfL's own end of the route, so a
            // different one is the other direction, not a spelling: the
            // 486 to Bexleyheath is not the leg to North Greenwich (field
            // test 2026-10-13, Change 96).
            if lineOnly, !service.directions.isEmpty, departure.mode.lowercased() == "bus" { continue }
            // R253: the Northern line's two branches share every destination; a train via the branch the leg does not
            // ride is not the plan's, by name or by line. Where the leg alights decides, as in the trip engine: the
            // planner's stops are one branch's, but a station past the junction is reached by both (review).
            if let leg = service.route.legs.first(where: { !$0.isWalking }),
               Self.ridesOtherBranch(line: departure.line, via: departure.via, path: [leg.to ?? ""]) { continue }
            // R252: the Elizabeth line's two eastern branches share the core; a train to the branch the leg does not
            // reach is not the plan's, on the line-only fallback too (an Abbey Wood plan never takes a Shenfield train).
            if let leg = service.route.legs.first(where: { !$0.isWalking }),
               Self.elizabethRunsOtherBranch(line: departure.line, destination: departure.destination, alights: leg.to ?? "") { continue }
            // R257: a leg that names no destination matches on its line alone, so the row's compass word is all there is
            // to check: a row not heading the leg's way (across, as well as opposite) is not the leg's. Not for a tube
            // row (D5, N-379-1): a tube platform is signed by the line's convention, not by the leg's geography
            // (Piccadilly King's Cross -> Arnos Grove is "Eastbound" but runs north), so across would refuse the right
            // train. Since K44 a tube sign is not judged on the strict path; on the line-only fallback of a NAMED leg it is
            // (K44 review H1, Change 299 above): a sign that is not one of the leg's headings is refused there, and the hero
            // says the sign could not be judged (`signUnjudged`, `LeaveBy.Fallback.unjudged`).
            if service.directions.isEmpty, !service.headings.isEmpty, departure.mode.lowercased() != "tube" {
                let own = departure.direction.lowercased()
                if Self.compassWords.contains(own), !service.headings.contains(own) { continue }
            }
            if lineOnly || service.directions.isEmpty { return service.route }
            // Equal keys, or one name inside the other by whole words: "tonbridge" is not "bridge", and London Bridge
            // is never found inside "kew bridge" (R20).
            let inside = Self.containmentKey(departure.destination)
            if zip(service.directions, service.containmentDirections).contains(where: { key, near in
                key == destination || Self.destinationAgrees(row: inside, planned: near)
            }) {
                return service.route
            }
        }
        return nil
    }

    /// Change 299 (M0-X-D5-1, review F1): a row the line-only fallback of a named leg refuses only because its sign cannot
    /// be judged against the leg, so it may be the plan's train or not: a TUBE row whose compass sign is not one of the
    /// leg's headings (a tube platform is signed by the line's convention: at North Greenwich the Jubilee's Stratford
    /// train is "Eastbound" and the Stanmore train "Westbound", and the leg to West Ham runs north, so neither sign says
    /// which is the leg's), or any signed row on a named leg with no worked-out heading. A geography-signed row (DLR,
    /// Overground, Elizabeth) across or opposite a known heading is judged (not the leg's), and a Northern train via the
    /// other branch is judged too (R253). The hero says so (`LeaveBy.Fallback.unjudged`) rather than refuse a right
    /// train silently or take a wrong one. Follow-up: the train's own calls (`/v1/vehicles/{id}/calls`) or a per-line
    /// sign table would judge it.
    public func signUnjudged(_ departure: Departure) -> Bool {
        if Self.isNationalRail(departure) { return false }
        let sign = departure.direction.lowercased().trimmingCharacters(in: .whitespaces)
        guard Self.compassWords.contains(sign) else { return false }
        let line = Self.lineKey(departure.line)
        if let scope = scopedToLineKey, line != scope { return false }
        return services.contains { service in
            guard service.lineKey == line, !service.directions.isEmpty, !service.headings.contains(sign) else { return false }
            if let leg = service.route.legs.first(where: { !$0.isWalking }),
               Self.ridesOtherBranch(line: departure.line, via: departure.via, path: [leg.to ?? ""]) { return false }
            return service.headings.isEmpty || departure.mode.lowercased() == "tube"
        }
    }

    /// Words that only say what kind of stop a name is: "London Bridge Bus Station" is London Bridge.
    private static let placeTypeWords: Set<Substring> = ["station", "bus", "rail", "underground", "dlr", "tram", "stop", "stand"]

    /// R255: whether a row's destination is the planned one, both as `containmentKey`s. The row may be the planned name
    /// or a longer one that holds it by whole words ("Blackheath Village or North Greenwich" for North Greenwich, a
    /// qualifier). A row SHORTER than the planned name is that place only when the rest is a place-type word ("London
    /// Bridge" for "London Bridge Bus Station") or the planned name lists alternatives and the row is one of them
    /// ("Blackheath Village or North Greenwich", "London Bridge, Tooley Street"). Otherwise it is a near-namesake:
    /// a short-working to "Stratford" is not the train to "Stratford International".
    public static func destinationAgrees(row: String, planned: String) -> Bool {
        guard !placeTokens(row).isEmpty, !placeTokens(planned).isEmpty else { return false }
        if placeWords(row, contain: planned) { return true }
        guard placeWords(planned, contain: row) else { return false }
        let alternatives = planned.replacingOccurrences(of: ",", with: "|").replacingOccurrences(of: "/", with: "|")
            .replacingOccurrences(of: ";", with: "|").replacingOccurrences(of: " or ", with: "|")
            .split(separator: "|").map { String($0) }
        if alternatives.count > 1, alternatives.contains(where: { placeWords(row, contain: $0) }) { return true }
        // "London Cannon Street" is "Cannon St": a leading "london" is not part of the name (as `placeKey` drops it).
        func bare(_ key: String) -> [Substring] {
            let words = placeTokens(key).filter { !placeTypeWords.contains($0) }
            return words.first == "london" && words.count > 1 ? Array(words.dropFirst()) : words
        }
        return bare(planned) == bare(row)
    }

    private static let compassWords: Set<String> = ["northbound", "southbound", "eastbound", "westbound"]

    /// The stations only one branch of a line calls at, by the name TfL gives the branch in a row's towards ("Edgware
    /// via CX", the broker's `via`). Northern line only: Bank and Charing Cross branches between Kennington and Euston
    /// / Camden Town (R253).
    static let branchLine = lineKey("Northern")
    static let branchStations: [String: Set<String>] = {
        let raw: [String: [String]] = [
            "Bank": ["Elephant & Castle", "Borough", "London Bridge", "Bank", "Moorgate", "Old Street", "Angel",
                     "King's Cross St. Pancras"],
            "Charing Cross": ["Waterloo", "Embankment", "Charing Cross", "Leicester Square", "Tottenham Court Road",
                              "Goodge Street", "Warren Street", "Mornington Crescent"],
        ]
        return Dictionary(uniqueKeysWithValues: raw.map { (placeKey($0.key), Set($0.value.map(placeKey))) })
    }()

    /// True when a row's branch (`via`) is not the one the leg rides: the leg's stations (`path`: where it alights)
    /// touch another branch's own stations and none of this one's. Unknown branch, or a leg on neither
    /// (Camden Town -> Euston): false, nothing is refused.
    public static func ridesOtherBranch(line: String, via: String?, path: [String]) -> Bool {
        guard lineKey(line) == branchLine, let via, let mine = branchStations[placeKey(via)] else { return false }
        let places = Set(path.map(placeKey).filter { !$0.isEmpty })
        guard places.isDisjoint(with: mine) else { return false }
        return branchStations.contains { key, stations in key != placeKey(via) && !places.isDisjoint(with: stations) }
    }

    /// R252: Elizabeth line stations only one eastern branch serves (south-east: Abbey Wood branch; north-east: Shenfield
    /// branch), and the destinations that end each. A leg alighting on one branch is not served by a train to the other.
    private static let elizabethLine = lineKey("Elizabeth line")
    private static let elizabethSouthEast: Set<String> = Set(["Custom House", "Woolwich", "Abbey Wood"].map(placeKey))
    private static let elizabethNorthEast: Set<String> = Set(
        ["Stratford", "Maryland", "Forest Gate", "Manor Park", "Ilford", "Seven Kings", "Goodmayes", "Chadwell Heath",
         "Romford", "Gidea Park", "Harold Wood", "Brentwood", "Shenfield"].map(placeKey))

    /// True when an Elizabeth row ends on the branch opposite the one the leg alights on. Unknown stations or
    /// destinations (core, western, other lines): false, nothing is refused.
    static func elizabethRunsOtherBranch(line: String, destination: String, alights: String) -> Bool {
        guard lineKey(line) == elizabethLine else { return false }
        let to = placeKey(alights), end = placeKey(destination)
        if elizabethSouthEast.contains(to) { return elizabethNorthEast.contains(end) }
        if elizabethNorthEast.contains(to) { return elizabethSouthEast.contains(end) }
        return false
    }

    /// How far a National Rail row's time may be from the planner's (timetabled) boarding time and still be that train.
    public static let railMatchWindow: TimeInterval = 120

    /// A National Rail row: no direction of its own, and (on this board) no calling points.
    public static func isNationalRail(_ d: Departure) -> Bool {
        d.mode.lowercased() == "national-rail" && d.direction.isEmpty
    }

    /// The row's timetabled time (the planner's is timetabled too, so a late train still matches), else its expected one.
    /// A three-letter station code (CRS) from an id, else nil (TfL's NaPTAN "910G…" ids are not CRS).
    public static func crs(_ id: String?) -> String? {
        guard let id, id.count == 3, id.allSatisfy({ $0.isLetter && $0.isASCII }) else { return nil }
        return id.uppercased()
    }

    public static func boardTime(_ d: Departure) -> Date? {
        DepartureFormatting.date(fromISO8601: d.scheduledAt) ?? DepartureFormatting.date(fromISO8601: d.expectedAt)
    }

    /// R193 (Change 194): a National Rail row belongs to a planner route only at the leg's planned boarding time (within
    /// `railMatchWindow`), never by a name. TfL called a loop service via Woolwich "towards Cannon Street", and the first
    /// Cannon Street row on Charlton's board (09:02, London-bound, not calling at Woolwich Dockyard) was taken for the
    /// planned 09:20: the wrong train, platform and direction shown as right. A terminus can't tell a loop train from a
    /// direct one (both end at Cannon Street), so where the train CALLS decides: when its calls are known it is the
    /// planned train only if it calls at the leg's alighting station. Calls unknown: a train whose end is placed is
    /// refused when it heads away; one whose end is not placed is refused (the hero says NEXT ON YOUR PLAN until the
    /// calls or the terminus land, one refresh).
    private func railRoute(for departure: Departure) -> JourneyRoute? {
        let line = Self.lineKey(departure.line)
        guard let time = Self.boardTime(departure) else { return nil }
        for service in services where service.lineKey == line {
            guard let planned = service.route.plannedBoarding,
                  let leg = service.route.legs.first(where: { !$0.isWalking }) else { continue }
            // Known calls decide at any time (review 2, M): a train that calls at the leg's alighting station serves the
            // leg even after the planned one has gone. A saved route's preset is resolved once and not re-planned while
            // the app is open, so otherwise no later train would ever match and the hero said NEXT ON YOUR PLAN all morning.
            if let rid = departure.serviceId, !rid.isEmpty, let calls = rail.callsByRID[rid] {
                guard let to = leg.to, Self.calls(calls, at: to, crs: Self.crs(leg.toId)) else { continue }
                return service.route
            }
            guard abs(time.timeIntervalSince(planned)) <= Self.railMatchWindow else { continue }
            guard let terminus = rail.termini[Self.placeKey(departure.destination)],
                  !Self.headsAway(leg, terminus: terminus) else { continue }
            return service.route
        }
        return nil
    }

    /// Whether a train's calls (from `callsAfter`) include `station`: the same place key (which drops "London", so
    /// "London Cannon Street" is "Cannon Street"), or the same station code when both sides have one. Never a name inside
    /// another: New Eltham is not Eltham, Catford Bridge is not Catford (review 1, B1).
    public static func calls(_ calls: [String], at station: String, crs: String? = nil) -> Bool {
        let key = placeKey(station)
        if !key.isEmpty, calls.contains(key) { return true }
        if let crs, calls.contains("crs:" + crs.uppercased()) { return true }
        return false
    }

    /// The stops a train calls at after `boarding`, as place keys plus "crs:" codes, for `calls(_:at:crs:)`; cancelled
    /// calls left out. nil when the boarding station is not in the list (by place key or code): the calls are then
    /// unknown, never the whole list, which holds stops the train has already called at (review 1, S3).
    public static func callsAfter(_ calls: [RailCall], boarding: String, crs: String? = nil) -> [String]? {
        let here = placeKey(boarding), code = crs?.uppercased()
        guard let i = calls.firstIndex(where: { c in
            (!here.isEmpty && placeKey(c.name) == here) || (code != nil && c.crs?.uppercased() == code)
        }) else { return nil }
        return calls[(i + 1)...].filter { $0.cancelled != true }.flatMap { c -> [String] in
            [placeKey(c.name)] + (c.crs.map { ["crs:" + $0.uppercased()] } ?? [])
        }
    }

    /// Degrees of latitude or longitude (about a metre) under which a leg's two ends are the same place.
    private static let closedPathEpsilon = 1e-5

    public static let opposite = ["eastbound": "westbound", "westbound": "eastbound",
                           "northbound": "southbound", "southbound": "northbound"]

    /// Compass directions from where the leg starts to where it ends.
    /// A closed path (it ends where it began, within about a metre) goes nowhere, so it has no worked-out heading: the
    /// official sign decides, and with none the app says nothing rather than a wrong direction (R260).
    public static func headings(of leg: JourneyLeg) -> [String] {
        let path = leg.coordinates
        guard let a = path.first, let b = path.last, path.count > 1 else { return [] }
        let north = b.latitude - a.latitude
        let east = (b.longitude - a.longitude) * cos(a.latitude * .pi / 180)
        guard north.isFinite, east.isFinite, max(abs(north), abs(east)) > closedPathEpsilon else { return [] }
        var result: [String] = []
        // A component counts when it is at least half the size of the
        // other: Euston to London Bridge is south AND east.
        if abs(east) >= abs(north) * 0.5 { result.append(east > 0 ? "eastbound" : "westbound") }
        if abs(north) >= abs(east) * 0.5 { result.append(north > 0 ? "northbound" : "southbound") }
        return result
    }

    public static func lineKey(_ raw: String) -> String {
        var s = raw.lowercased()
        for drop in [" line", " bus"] where s.hasSuffix(drop) { s = String(s.dropLast(drop.count)) }
        return s.replacingOccurrences(of: "&", with: "and")
            .replacingOccurrences(of: "-", with: " ")
            .trimmingCharacters(in: .whitespaces)
    }

    /// Whole-word containment of one place key in another (expects `placeKey` or `containmentKey` output): "blackheath
    /// village or north greenwich" contains "north greenwich", "gravesend / dartford" contains "dartford", but
    /// "tonbridge" never contains "bridge" (ledger R20, Change 186). Anything that is not a letter or a digit separates
    /// words, so "harrow-on-the-hill" is "harrow on the hill". An empty name matches nothing.
    public static func placeWords(_ a: String, contain b: String) -> Bool {
        let whole = placeTokens(a), part = placeTokens(b)
        guard !part.isEmpty, part.count <= whole.count else { return false }
        return (0...(whole.count - part.count)).contains { Array(whole[$0..<($0 + part.count)]) == part }
    }

    private static func placeTokens(_ s: String) -> [Substring] {
        s.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
    }

    /// "Stratford International DLR Station" and "Stratford Intl" must
    /// compare equal; so must "London Cannon Street" and "Cannon St".
    public static func placeKey(_ raw: String) -> String { placeKey(raw, dropLondon: true) }

    /// `placeKey` for finding one name inside another: "london" is kept, on both sides, so London Bridge ("london
    /// bridge") is never found inside "kew bridge" and is still found inside "london bridge bus" (R20). Equality keeps
    /// using `placeKey`, so "London Victoria" still equals "Victoria". A bare "London" names no one place: empty, so it
    /// is found inside nothing.
    public static func containmentKey(_ raw: String) -> String {
        placeKey(raw).isEmpty ? "" : placeKey(raw, dropLondon: false)
    }

    private static func placeKey(_ raw: String, dropLondon: Bool) -> String {
        var s = raw.lowercased()
        if let paren = s.firstIndex(of: "(") { s = String(s[..<paren]) }
        for suffix in [" underground station", " dlr station", " rail station", " tram stop", " station"] where s.hasSuffix(suffix) {
            s = String(s.dropLast(suffix.count))
            break
        }
        // R177: feeds differ by apostrophes and "&": "King's Cross"/"Kings Cross", "Elephant & Castle"/"Elephant and Castle".
        for mark in ["'", "\u{2019}", "\u{02BC}", "\u{2018}"] { s = s.replacingOccurrences(of: mark, with: "") }
        s = " " + s.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: "&", with: " and ") + " "
        for (from, to) in [(" intl ", " international "), (" st ", " street "), (" rd ", " road "), (" london ", " ")]
            where dropLondon || from != " london " {
            s = s.replacingOccurrences(of: from, with: to)
        }
        return s.split(separator: " ").joined(separator: " ")
    }

    /// Minutes-accurate arrival at the trip's destination for a given
    /// departure: the planner's own arrival, shifted by how far this
    /// train is from the one the planner assumed.
    public func arrival(for departure: Departure, route: JourneyRoute) -> (date: Date, approximate: Bool)? {
        guard let planned = DepartureFormatting.date(fromISO8601: route.arrivalTime),
              let expected = DepartureFormatting.date(fromISO8601: departure.expectedAt) else { return nil }
        let boardLeg = route.legs.first(where: { !$0.isWalking })
        guard let plannedBoard = route.plannedBoarding else { return nil }
        let shift = expected.timeIntervalSince(plannedBoard)
        let changes = route.legs.filter { !$0.isWalking }.count - 1
        // A direct train shifts exactly; with a change, the connection
        // may not shift with it.
        let approximate = boardLeg?.departureTime == nil || (changes > 0 && abs(shift) > 120)
        return (planned.addingTimeInterval(shift), approximate)
    }
}
