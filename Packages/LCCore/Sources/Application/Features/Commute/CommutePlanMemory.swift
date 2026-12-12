import Domain
import Foundation

// D8 (J1 K11, 20 Oct): the last good Commute answer, kept across a launch. A cold relaunch with no network used to say
// "Offline · nothing loaded yet / Can't plan this trip right now": the plan and the board lived only in memory. The store
// writes the plan it last had answered (with its trip key and when it was planned) and the last board it listed (with its
// stop and when) to one small file, and a new store reads them back, so a rider who killed the app and is now underground
// sees the last good answer with its time ("Offline · last updated 08:00", "Route planned 10 min ago"), never nothing and
// never as live. Only the same trip and route (the plan key) and the same stop are ever restored, and only answers young
// enough that their clock time cannot be mistaken for another day's.

/// The last good plan and board as kept on disk.
public struct CommutePlanMemory: Sendable {
    /// What is kept: the plan for one trip and route, and the board of the stop the Commute last listed.
    public struct Kept: Sendable {
        public struct Plan: Sendable {
            /// `CommuteScreen.PlanRequest.key`: the trip, places and route it was planned for.
            public var key: String
            public var answer: CommutePlanAnswer
            /// When the planner answered.
            public var at: Date
            public init(key: String, answer: CommutePlanAnswer, at: Date) { self.key = key; self.answer = answer; self.at = at }
        }
        public struct Board: Sendable {
            public var stopID: String
            public var rows: [Departure]
            /// When the board was listed.
            public var at: Date
            /// The Transit-mode filter it was listed with (nil: every mode): a board for other modes is not this one.
            public var modes: String?
            public init(stopID: String, rows: [Departure], at: Date, modes: String? = nil) {
                self.stopID = stopID; self.rows = rows; self.at = at; self.modes = modes
            }
        }
        public var plan: Plan?
        public var board: Board?
        public init(plan: Plan? = nil, board: Board? = nil) { self.plan = plan; self.board = board }
    }

    /// Older than this, a kept plan is not restored: its "planned at 08:00" could be read as another day's.
    public static let maxAge: TimeInterval = 6 * 3600
    /// Older than this, a kept board is not restored: every train and bus on it has long gone.
    public static let boardMaxAge: TimeInterval = 3600
    /// An answer stamped further ahead than this was kept under another clock: not restored.
    public static let maxSkew: TimeInterval = 5 * 60

    let store: any TripSnapshotStoring

    /// `store` is any one-file atomic store (the trip snapshot's kind; `standard` gives the Commute's own file).
    public init(store: any TripSnapshotStoring) { self.store = store }


    /// What was kept and can still be shown: readable, not too old, not from the future. nil when nothing is. Never throws.
    public func load(now: Date) -> Kept? {
        guard let data = store.load() else { return nil }
        let wire: Wire
        do {
            wire = try JSONDecoder().decode(Wire.self, from: data)
        } catch {
            return nil // unreadable (cut short, another build's shape): nothing kept
        }
        guard wire.v == Self.version else { return nil }
        func shown(_ at: Date, upTo limit: TimeInterval) -> Bool {
            let age = now.timeIntervalSince(at)
            return age.isFinite && age >= -Self.maxSkew && age <= limit
        }
        var kept = Kept()
        if let p = wire.plan, !p.key.isEmpty, shown(p.at, upTo: Self.maxAge) {
            kept.plan = Kept.Plan(key: p.key, answer: CommutePlanAnswer(routes: p.routes, followsChosen: p.followsChosen, lineNotes: p.lineNotes), at: p.at)
        }
        if let b = wire.board, !b.stopID.isEmpty, shown(b.at, upTo: Self.boardMaxAge) {
            kept.board = Kept.Board(stopID: b.stopID, rows: b.rows, at: b.at, modes: b.modes)
        }
        return kept.plan == nil && kept.board == nil ? nil : kept
    }

    /// Replaces what is kept. A failed write is ignored (the next answer writes again).
    public func save(_ kept: Kept) {
        let wire = Wire(v: Self.version,
                        plan: kept.plan.map { PlanWire(key: $0.key, at: $0.at, routes: $0.answer.routes, followsChosen: $0.answer.followsChosen, lineNotes: $0.answer.lineNotes) },
                        board: kept.board.map { BoardWire(stopID: $0.stopID, at: $0.at, rows: $0.rows, modes: $0.modes) })
        do {
            store.save(try JSONEncoder().encode(wire))
        } catch {
            return // never seen (every field encodes); nothing is written and the last file stays
        }
    }

    // The file. `v` changes when its shape does: an older or newer file is nothing kept, never misread.
    static let version = 1
    private struct Wire: Codable {
        var v: Int
        var plan: PlanWire?
        var board: BoardWire?
    }
    private struct PlanWire: Codable {
        var key: String
        var at: Date
        var routes: [JourneyRoute]
        var followsChosen: Bool
        var lineNotes: [String]
    }
    private struct BoardWire: Codable {
        var stopID: String
        var at: Date
        var rows: [Departure]
        var modes: String?
    }
}
