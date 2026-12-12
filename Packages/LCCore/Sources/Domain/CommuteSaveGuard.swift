import Foundation

/// Change 159 (ledger R104, 15 Oct): whether a route may be saved as the morning or evening commute, and which
/// saved places it fills. On an evening trip the Route legs editor opened with Work->Home legs; saving them from the
/// "Morning commute" tab set Home to the work station and Work to the home station. Saving never changes a saved
/// Home or Work now: the rider changes those in Settings.
public enum CommuteSaveGuard {
    public enum Slot: Sendable { case morning, evening }

    public enum Reason: Equatable, Sendable { case incomplete, wrongWay, otherPlaces }

    public enum Outcome: Equatable, Sendable {
        /// Save the route; set Home/Work to these (nil leaves the saved place as it is).
        case save(home: Station?, work: Station?)
        /// Save nothing; show the message.
        case refuse(Reason, String)

        public var refusal: String? {
            if case .refuse(_, let message) = self { return message }
            return nil
        }
    }

    /// The same place: the same station, or (a planner journey boarding at a bus stop by the station) within a
    /// short walk.
    public static let nearMetres: Metres = 1200

    public static func same(_ x: Station, _ y: Station, within radius: Metres = nearMetres) -> Bool {
        if (!x.id.isEmpty && x.id == y.id) || TripPlan.placeKey(x.name) == TripPlan.placeKey(y.name) { return true }
        guard let p = x.coordinate, let q = y.coordinate else { return false }
        return metres(p, q) < radius
    }

    private static func metres(_ p: Coordinate, _ q: Coordinate) -> Metres {
        LocationFix(latitude: p.latitude, longitude: p.longitude).distance(from: LocationFix(latitude: q.latitude, longitude: q.longitude))
    }

    /// R138: the radius that tells Home from Work. `nearMetres` unless the two saved places are closer than that to
    /// each other: then a third of the gap, so a leg ending at Work is not also "at Home" and the wrong-way check can
    /// tell them apart.
    static func radius(home: Station?, work: Station?) -> Metres {
        guard let home, let work, let p = home.coordinate, let q = work.coordinate else { return nearMetres }
        let gap = metres(p, q)
        return gap < nearMetres ? gap / 3 : nearMetres
    }

    /// The decision for every save into the morning or evening slot (Route legs editor, Choose journey, Settings ›
    /// My saved routes). `builtByHand`: saved from the Route legs editor, whose ends must be the saved places.
    ///
    /// - Legs the wrong way round (either end on the other slot's place) are never saved: saving them would make
    ///   Home the work station and Work the home station (R104).
    /// - Built by hand and not between the saved places: refused, so Home/Work change only where the rider sets
    ///   them (Settings). A planner journey or a saved route (not by hand) keeps the older rule: saved, places kept.
    /// - Home or Work not saved yet: filled from the route's end (first setup). A saved place is never replaced.
    public static func check(slot: Slot, origin: Station?, destination: Station?,
                             home: Station?, work: Station?, builtByHand: Bool) -> Outcome {
        guard let origin, let destination else { return .refuse(.incomplete, "Every leg needs a start and a finish.") }
        let morning = slot == .morning
        let (from, to) = morning ? (home, work) : (work, home)
        let (fromWord, toWord) = morning ? ("Home", "Work") : ("Work", "Home")
        let radius = radius(home: home, work: work)
        func at(_ station: Station, _ place: Station?) -> Bool { place.map { same(station, $0, within: radius) } ?? false }
        let startsRight = at(origin, from), endsRight = at(destination, to)
        let startsWrong = at(origin, to) && !startsRight
        let endsWrong = at(destination, from) && !endsRight
        let rule = "A \(morning ? "morning" : "evening") commute runs from \(fromWord) to \(toWord)"
        if startsWrong || endsWrong {
            let what = startsWrong && endsWrong ? "run from \(toWord) to \(fromWord)"
                : (startsWrong ? "start at \(toWord)" : "end at \(fromWord)")
            return .refuse(.wrongWay, "These legs \(what). \(rule): switch to \(morning ? "Evening" : "Morning") commute, "
                + "or \(startsWrong && endsWrong ? "reverse the legs" : "change the legs").")
        }
        if builtByHand, (from != nil && !startsRight) || (to != nil && !endsRight) {
            func named(_ word: String, _ place: Station?) -> String { place.map { "\(word) (\($0.name))" } ?? word }
            return .refuse(.otherPlaces, "These legs run from \(origin.name) to \(destination.name). "
                + "A \(morning ? "morning" : "evening") commute runs from \(named(fromWord, from)) to \(named(toWord, to)): "
                + "start and end the legs there, or change Home and Work in Settings first.")
        }
        let start = from == nil ? origin : nil
        let end = to == nil ? destination : nil
        return morning ? .save(home: start, work: end) : .save(home: end, work: start)
    }
}
