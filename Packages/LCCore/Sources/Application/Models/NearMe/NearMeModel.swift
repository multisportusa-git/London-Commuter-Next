import Domain
import Foundation

// Change 252b (lane N): everything the Near me (Stations) screen draws, as value types. The builder lives in
// CommuterFeatures (it reads NearMeStore, which Chassis cannot see); the screen reads only this, so a theme never
// changes a word, a number or a direction (spec 1.2). Words are Phrases, data is Sourced.

public struct NearMeModel: Sendable, Equatable {
    public enum Mode: String, Sendable, Equatable { case map, list }

    /// What tapping the status capsule does.
    public enum StatusAction: Sendable, Equatable { case none, openSettings }

    public struct Status: Sendable, Equatable {
        public let text: Phrase
        /// A spinner shows while a lookup is running.
        public let busy: Bool
        public let action: StatusAction
        public init(text: Phrase, busy: Bool, action: StatusAction = .none) { self.text = text; self.busy = busy; self.action = action }
    }

    /// Points the map fits. `riderCentred`: a box around the rider close enough in to tell the nearest stop apart (R125),
    /// else the nearest stations, the selected one and the pin.
    public struct Framing: Sendable, Equatable {
        public let points: [NearMeCoordinate]
        public let riderCentred: Bool
        public init(points: [NearMeCoordinate], riderCentred: Bool) { self.points = points; self.riderCentred = riderCentred }
    }

    public let title: Phrase
    public let mode: Mode
    public let status: Status?
    /// "Stations near the dropped pin" with its way back; shown while a pin is dropped.
    public let pinBanner: Bool
    /// Where the last lookup was made; the screen offers "Search this area" when the rider takes the map more than 400 m away.
    public let lookupOrigin: NearMeCoordinate?
    public let markers: [NearMeMarker]
    /// The rider's own dot (nil without a fix, or while a pin is dropped and the fix is far away).
    public let rider: NearMeRider?
    public let pin: NearMeCoordinate?
    /// What the map frames, with `framingRevision` bumped whenever a new framing is asked for.
    public let framing: Framing
    public let framingRevision: Int
    /// The selected station's card (map mode); nil shows `emptyCard`.
    public let card: NearMeCard?
    public let emptyCard: Phrase?
    /// M0-FIX3 (Change 300): with the empty panel saying no place of the selected modes is on the map, the nearest one, to
    /// show with a tap (`NearMeAction.select(id)`); nil when there is nothing to offer.
    public let emptyNearest: NearMeEmptyNearest?
    public let sections: [NearMeListSection]
    /// "No stations within 1500 m", "Turn on Location ...": the list's note when it has no rows.
    public let listNote: Phrase?
    /// KF (JB 21 Oct): the modes the rider selected under the search box; none = no filtering. The markers, rows and card above
    /// already leave out what the filter hides.
    public let modeFilter: Set<StationModeFilter>
    /// How many map pins / list rows the filter is hiding (0 with no filter): with the filter on and nothing left to show, a
    /// non-zero count is what makes the screen say "No Bus stops nearby" with a way to clear, never a blank map or list.
    public let filteredOutMarkers: Int
    public let filteredOutRows: Int
    /// M0-P1-settings-2: the pill modes Settings > Transit Modes has switched off. Their pills are not offered (a mode that is off
    /// cannot be a filter), as the lists and map already leave those places out.
    public let modesOff: Set<StationModeFilter>

    public init(title: Phrase, mode: Mode, status: Status?, pinBanner: Bool, lookupOrigin: NearMeCoordinate?, markers: [NearMeMarker],
                rider: NearMeRider?, pin: NearMeCoordinate?, framing: Framing, framingRevision: Int,
                card: NearMeCard?, emptyCard: Phrase?, sections: [NearMeListSection], listNote: Phrase?,
                modeFilter: Set<StationModeFilter> = [], filteredOutMarkers: Int = 0, filteredOutRows: Int = 0,
                emptyNearest: NearMeEmptyNearest? = nil, modesOff: Set<StationModeFilter> = []) {
        self.modesOff = modesOff
        self.emptyNearest = emptyNearest
        self.modeFilter = modeFilter; self.filteredOutMarkers = filteredOutMarkers; self.filteredOutRows = filteredOutRows
        self.title = title; self.mode = mode; self.status = status; self.pinBanner = pinBanner; self.lookupOrigin = lookupOrigin
        self.markers = markers; self.rider = rider; self.pin = pin; self.framing = framing
        self.framingRevision = framingRevision; self.card = card; self.emptyCard = emptyCard
        self.sections = sections; self.listNote = listNote
    }
}

/// The nearest place the empty map panel offers ("Nearest: North Greenwich, 36 min"); tapping it selects that place.
public struct NearMeEmptyNearest: Sendable, Equatable {
    public let id: String
    public let label: Phrase
    public init(id: String, label: Phrase) { self.id = id; self.label = label }
}

public struct NearMeMarker: Sendable, Equatable, Identifiable {
    public let id: String
    public let name: Sourced<String>
    public let coordinate: NearMeCoordinate
    /// Up to three mode glyphs; a lone bus stop draws as a small dot unless selected.
    public let glyphs: [StationGlyph]
    public let walkMinutes: Int?
    public let isSelected: Bool
    public let isBusStop: Bool
    /// 0 = always labelled (the selected one); higher = dropped first when names overlap.
    public let labelPriority: Int
    /// The Underground lines that call there (official names, KG2): each draws its own line colour in the Standard look.
    public let tubeLines: [String]
    public init(id: String, name: Sourced<String>, coordinate: NearMeCoordinate, glyphs: [StationGlyph], walkMinutes: Int?,
                isSelected: Bool, isBusStop: Bool, labelPriority: Int, tubeLines: [String] = []) {
        self.id = id; self.name = name; self.coordinate = coordinate; self.glyphs = glyphs; self.walkMinutes = walkMinutes
        self.isSelected = isSelected; self.isBusStop = isBusStop; self.labelPriority = labelPriority; self.tubeLines = tubeLines
    }

    /// What VoiceOver reads: the name, the modes, the walk.
    public var accessibilityLabel: String {
        let modes = glyphs.compactMap { $0.phrase?.text(.spoken) }.joined(separator: ", ")
        let walk = walkMinutes.map { Phrase(.nearMeWalk, text: ["n": String($0)]).text(.spoken) }
        let lines = tubeLines.isEmpty ? nil : tubeLines.joined(separator: ", ")
        return [name.value, modes.isEmpty ? nil : modes, lines, walk].compactMap { $0 }.joined(separator: ", ")
    }
}

public struct NearMeRider: Sendable, Equatable {
    public let coordinate: NearMeCoordinate
    /// The accuracy circle's radius in metres (the screen turns it into points and draws it only when it is wider than the dot).
    public let accuracyMetres: Double?
    /// The rider is at a station: the halo goes on that station and no separate dot is drawn.
    public let atStationID: String?
    public init(coordinate: NearMeCoordinate, accuracyMetres: Double?, atStationID: String?) {
        self.coordinate = coordinate; self.accuracyMetres = accuracyMetres; self.atStationID = atStationID
    }
}

public struct NearMeListSection: Sendable, Equatable, Identifiable {
    public enum Kind: String, Sendable, Equatable { case saved, near, pin, lastFound }
    public let kind: Kind
    public let title: Phrase
    /// "Last found near Charlton · 08:14": where an old list was found, never "near you" (R284).
    public let titleDetail: String?
    public let rows: [NearMeListRow]
    public var id: String { kind.rawValue }
    public init(kind: Kind, title: Phrase, titleDetail: String? = nil, rows: [NearMeListRow]) {
        self.kind = kind; self.title = title; self.titleDetail = titleDetail; self.rows = rows
    }
}

public struct NearMeListRow: Sendable, Equatable, Identifiable {
    public let id: String
    public let name: Sourced<String>
    public let glyphs: [StationGlyph]
    /// "4 min" with its spoken "4 minutes walk"; "from pin" rows carry the pin phrase instead.
    public let walk: Phrase?
    public let isSaved: Bool
    /// What the legacy Stations row said under the name (N8, K13 b): the modes or lines ("Bus", "DLR · National Rail"),
    /// the stop letter ("Stop M") and which way the stop faces, so two stops of one name read differently.
    public let lines: Sourced<String>?
    public let stop: Phrase?
    /// The flag's "towards ..." alone (official signage), else TfL's heading as the worked-out bound with its arrow; never both.
    public let direction: TripDirectionModel?
    /// The Underground lines that call there (official names, KG2): each draws its own line colour in the Standard look.
    public let tubeLines: [String]
    public init(id: String, name: Sourced<String>, glyphs: [StationGlyph], walk: Phrase?, isSaved: Bool,
                lines: Sourced<String>? = nil, stop: Phrase? = nil, direction: TripDirectionModel? = nil, tubeLines: [String] = []) {
        self.id = id; self.name = name; self.glyphs = glyphs; self.walk = walk; self.isSaved = isSaved
        self.lines = lines; self.stop = stop; self.direction = direction; self.tubeLines = tubeLines
    }
    /// The glyph is hidden from VoiceOver, so the mode is said here; the lines text is left out when it only repeats that mode
    /// ("Bus stop", not "Bus stop, Bus"); the stop letter and the flag follow, so two stops of one name sound different.
    public var accessibilityLabel: String {
        let modes = glyphs.compactMap { $0.phrase?.text(.spoken) }.joined(separator: ", ")
        var spokenLines = lines?.value
        if !modes.isEmpty, let l = lines?.value {
            let own = Set(glyphs.flatMap(\.ownLineNames))
            if l.components(separatedBy: " · ").allSatisfy(own.contains) { spokenLines = nil }
        }
        return [name.value, modes.isEmpty ? nil : modes, stop?.text(.spoken), direction?.text(.spoken), spokenLines, walk?.text(.spoken)]
            .compactMap { $0 }.joined(separator: ", ")
    }
}

public struct NearMeCard: Sendable, Equatable {
    public enum Detour: String, Sendable, Equatable { case home, work }

    public struct LineChip: Sendable, Equatable, Identifiable {
        public let line: String
        public let mode: String
        public var id: String { mode + ":" + line }
        public init(line: String, mode: String) { self.line = line; self.mode = mode }
    }

    public struct Row: Sendable, Equatable, Identifiable {
        public let id: Int
        public let line: String
        public let mode: String
        public let destination: Sourced<String>
        /// The platform's sign ("Eastbound") alone, else nothing: a departure's heading is not worked out here.
        public let direction: TripDirectionModel?
        /// "Stop M" / "Platform 2" / the pier, as said by BoardingPointKind (`NearMePoint`); nil when the broker gives none.
        public let point: Phrase?
        public let countdown: Sourced<String>
        public init(id: Int, line: String, mode: String, destination: Sourced<String>, direction: TripDirectionModel?,
                    point: Phrase?, countdown: Sourced<String>) {
            self.id = id; self.line = line; self.mode = mode; self.destination = destination
            self.direction = direction; self.point = point; self.countdown = countdown
        }
    }

    public let stationID: String
    public let name: Sourced<String>
    /// "Stop M", before the direction.
    public let stop: Phrase?
    public let direction: TripDirectionModel?
    public let walk: Phrase?
    /// "walk · 320 m" or "from pin · 320 m".
    public let distance: Phrase?
    public let glyphs: [StationGlyph]
    /// The Underground lines that call there (official names, KG2): each draws its own line colour in the Standard look.
    public let tubeLines: [String]
    /// "Bus stop", "Bus station", "Pier".
    public let kind: Phrase?
    /// National Rail operators at a linked station (up to three).
    public let operators: [String]
    public let lineChips: [LineChip]
    public let rows: [Row]
    /// "Loading departures", "No live departures from this stop right now", "Couldn't refresh departures · as of 08:14".
    public let notes: [Phrase]
    public let openBoard: Phrase
    public let detours: [Detour]

    public init(stationID: String, name: Sourced<String>, stop: Phrase?, direction: TripDirectionModel?, walk: Phrase?,
                distance: Phrase?, glyphs: [StationGlyph], kind: Phrase?, operators: [String], lineChips: [LineChip],
                rows: [Row], notes: [Phrase], openBoard: Phrase, detours: [Detour], tubeLines: [String] = []) {
        self.tubeLines = tubeLines
        self.stationID = stationID; self.name = name; self.stop = stop; self.direction = direction; self.walk = walk
        self.distance = distance; self.glyphs = glyphs; self.kind = kind; self.operators = operators
        self.lineChips = lineChips; self.rows = rows; self.notes = notes; self.openBoard = openBoard; self.detours = detours
    }
}

extension StationGlyph {
    /// Up to three mode glyphs for a station marker or row, in the lead order of the app's mode badges: every mode the
    /// broker lists (plus `extra`, a linked National Rail twin's modes), and a bus is dropped when anything else serves it.
    public static func cluster(for station: Station, extra: [String] = []) -> [StationGlyph] {
        Array(fullCluster(for: station, extra: extra).prefix(3))
    }

    /// Every mode glyph the place serves, in badge order, with no cap: the plates decide what fits (the E O R letters are
    /// worked out on all the rail services, then the plates are capped).
    public static func fullCluster(for station: Station, extra: [String] = []) -> [StationGlyph] {
        let modes = (station.modes ?? []) + extra
        var found = Set(modes.compactMap { lead(modes: [$0]) })
        if found.isEmpty { found = [lead(for: station)] }
        if found.count > 1 { found.remove(.bus) }
        return allCases.filter(found.contains)
    }

    private static let undergroundNames = ["Bakerloo", "Central", "Circle", "District", "Hammersmith & City", "Jubilee",
                                           "Metropolitan", "Northern", "Piccadilly", "Victoria", "Waterloo & City"]
    private static let undergroundByKey: [String: String] = Dictionary(uniqueKeysWithValues: undergroundNames.map { (lineKey($0), $0) })

    /// "Hammersmith & City", "hammersmith-city" and " Hammersmith City " are one line.
    private static func lineKey(_ name: String) -> String {
        name.lowercased().replacingOccurrences(of: "&", with: " ").replacingOccurrences(of: "-", with: " ")
            .split(separator: " ").joined(separator: " ")
    }

    /// The Underground lines among a station's line names, in the station's order, in the official spelling, each once (KG2).
    public static func undergroundLines(in lines: [String]?) -> [String] {
        var seen = Set<String>()
        return (lines ?? []).compactMap { undergroundByKey[lineKey($0)] }.filter { seen.insert($0).inserted }
    }
}

/// The words for a boarding point and a stop's direction, from the Chassis rules (Features builds the model, Chassis owns the words).
public enum NearMePoint {
    /// "Stop M", "Platform 2", the pier: by the mode's own kind (audit B7: a bus stop is never a "Platform").
    public static func phrase(mode: String, point: String?) -> Phrase? {
        guard let point = Placeholder.platform(point) else { return nil }
        return WireMode(wire: mode).boardingPointKind.phrase(point)
    }

    /// The row's lines text for a station: its modes (or official line names), with a linked National Rail twin's modes added.
    public static func lines(for station: Station, extra: [String] = []) -> String? {
        var copy = station
        let own = station.modes ?? []
        let more = extra.filter { !own.contains($0) }
        if !more.isEmpty { copy.modes = own + more }
        return FindBoardModel.linesText(copy)
    }

    /// A bus stop's letter as "Stop M".
    public static func stop(letter: String?) -> Phrase? {
        Placeholder.platform(letter).map { BoardingPointKind.stopLetter.phrase($0) }
    }

    /// The stop's flag ("towards Charlton") alone, else its heading with the app's arrow; never both.
    public static func direction(towards: String?, heading: String?) -> TripDirectionModel? {
        FindBoardModel.stopDirection(towards: towards, heading: heading)
    }
}
