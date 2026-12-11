import Presentation
import Application
import Foundation
import Domain

// The Line template's data: what each screen draws, worked out from the screen models as plain values, so the rules
// (the rider's dot, row identity, clock times) are tested without drawing anything. Words come from Copy; nothing here
// reads a clock, a location or a store.

/// Where the rider's dot sits on the strip (presentation brief 4.1).
///
/// - On the node when its status is `current` (`current` wins over `next`).
/// - Otherwise between two nodes when exactly one passed-then-next boundary exists, skipped rows being ignored when
///   looking for it. A row of unknown state breaks the boundary: a position is never guessed.
/// - Otherwise no dot (the footer says why the data is what it is).
///
/// Two `next` rows, or two `current` rows, contradict themselves: no dot.
enum LineDot: Equatable {
    case none
    /// On the node at `position` (its status is `current`).
    case onNode(position: Int)
    /// On the rail between the node before `position` and the node at `position` (the `next` one).
    case before(position: Int)

    static func resolve(_ rows: [TripProgressRowModel]) -> LineDot {
        let kinds = rows.map(LineTripPlan.Kind.of)
        let current = kinds.indices.filter { kinds[$0] == .current }
        if current.count == 1 { return .onNode(position: current[0]) }
        if current.count > 1 { return .none }
        let next = kinds.indices.filter { kinds[$0] == .next }
        guard next.count == 1 else { return .none }
        // Skipped rows are not on the rider's way: look at the neighbours that are.
        let calling = kinds.indices.filter { kinds[$0] != .skipped }
        var boundaries: [Int] = []
        for (a, b) in zip(calling, calling.dropFirst()) where kinds[a] == .passed && kinds[b] == .next { boundaries.append(b) }
        guard boundaries.count == 1 else { return .none }
        return .before(position: boundaries[0])
    }
}

/// The trip strip as data.
struct LineTripPlan {
    enum Kind: Equatable {
        case passed, current, next, upcoming, skipped, unknown

        static func of(_ row: TripProgressRowModel) -> Kind {
            switch row.status {
            case .passed: .passed
            case .current: .current
            case .next: .next
            case .upcoming: .upcoming
            case .skipped: .skipped
            case .unknown: .unknown
            }
        }
    }

    struct Stop: Identifiable, Equatable {
        /// Position + id, so a loop route's repeated stop is two rows.
        let id: String
        let position: Int
        let row: TripProgressRowModel
        let kind: Kind
        /// The clock time, or the dash (Copy) when the row has none.
        let timeText: String
        let hasTime: Bool
        /// The stop's name; nil when blank (a placeholder never stands for a stop).
        let title: String?
        /// A blank name or a skipped stop says its state in the short word ("Passed", "Not calling").
        let statusWord: String?
        /// The state's short word, whatever the name (High Contrast shows it on passed rows).
        let shortWord: String?
        let isArrival: Bool
        /// This node carries "Next: {stop} · {n} stops".
        let showsNextLine: Bool
    }

    enum Item: Identifiable, Equatable {
        case stop(Stop)
        /// The rider's dot on the rail just before the stop at that position.
        case dot(before: Int)

        var id: String {
            switch self {
            case .stop(let s): s.id
            case .dot(let p): "dot-\(p)"
            }
        }
    }

    let items: [Item]
    let dot: LineDot
    /// "Next: Greenwich · 4 stops": `nextStop.label`, then the stops left, joined by Copy's separator.
    let nextLine: String?
    /// The next stop is not a row of the strip (no row is `next`): drawn on its own above it.
    let nextIsStandalone: Bool
    /// The model has an arrival but no row is the alighting stop: an arrival node is added at the end.
    let arrivalIsStandalone: Bool

    var stops: [Stop] { items.compactMap { if case .stop(let s) = $0 { s } else { nil } } }

    static func clean(_ s: String?) -> String? {
        guard let s, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return s
    }

    /// Whether the arrival has anything to say (a time, its words, why it is uncertain, the stops left): an arrival with
    /// none is not a node.
    static func hasWords(_ eta: TripETAModel) -> Bool {
        eta.at != nil || clean(eta.label?.text()) != nil || clean(eta.uncertainty?.text()) != nil || clean(eta.stopsLeft?.text()) != nil
    }

    static func make(_ m: TripScreenModel) -> LineTripPlan {
        let rows = m.progress
        let dot = LineDot.resolve(rows)
        let nextPosition: Int? = m.nextStop == nil ? nil : rows.firstIndex { Kind.of($0) == .next }
        let separator = Phrase(.lineSeparator).text()
        let nextLine: String? = m.nextStop.flatMap { n in
            clean([clean(n.label.text()), clean(m.eta?.stopsLeft?.text())].compactMap { $0 }.joined(separator: separator))
        }
        let noTime = Phrase(.lineNoTime).text()

        var items: [Item] = []
        for (i, row) in rows.enumerated() {
            if dot == .before(position: i) { items.append(.dot(before: i)) }
            let kind = Kind.of(row)
            // The arrival stop shows the arrival's own time (the live ETA); the next row may be timed by the next-stop
            // slot when it has no time of its own.
            let time = (row.isAlighting ? m.eta?.at?.value : nil) ?? row.time?.value
                ?? (i == nextPosition ? m.nextStop?.at?.value : nil)
            let title = clean(row.name.value)
            let word = row.status.copyKey.map { Phrase($0, text: ["stop": ""]).text(.short) }
            items.append(.stop(Stop(
                id: "\(i)-\(row.id)", position: i, row: row, kind: kind,
                timeText: time.map(BoardFormat.clock) ?? noTime, hasTime: time != nil, title: title,
                statusWord: (title == nil || kind == .skipped) ? word : nil, shortWord: word,
                isArrival: row.isAlighting, showsNextLine: i == nextPosition && nextLine != nil)))
        }
        return LineTripPlan(
            items: items, dot: dot, nextLine: nextLine, nextIsStandalone: nextLine != nil && nextPosition == nil,
            arrivalIsStandalone: (m.eta.map(hasWords) ?? false) && !rows.contains { $0.isAlighting })
    }
}

/// The station board's rows as data.
struct LineBoardPlan {
    struct Row: Identifiable, Equatable {
        /// Position + id: two rows of one service (or the same second) are two rows.
        let id: String
        let index: Int
        let row: BoardRowModel
        let timeText: String
        /// The first departure that is not cancelled: its time is the emphasised one on the rail.
        let isFirstLive: Bool
    }

    let rows: [Row]
    /// Loading, empty, failed, offline or stale, in the board's own words; nil when live.
    let stateWords: String?

    static func make(_ m: BoardModel, now: Date) -> LineBoardPlan {
        let first = m.rows.firstIndex { !$0.isCancelled }
        return LineBoardPlan(
            rows: m.rows.enumerated().map { i, r in
                Row(id: "\(i)-\(r.id)", index: i, row: r, timeText: BoardFormat.clock(r.scheduled.value), isFirstLive: i == first)
            },
            stateWords: m.stateLine(now: now)?.text())
    }
}

/// The trip footer's words: why the data isn't live (or "Live"), and how old it is.
enum LineFooter {
    static func trip(_ m: TripScreenModel, now: Date) -> (state: String?, updated: String?) {
        (LineTripPlan.clean(m.footerLine(now: now)?.text()), LineTripPlan.clean(m.updated(now: now)?.text()))
    }
}
