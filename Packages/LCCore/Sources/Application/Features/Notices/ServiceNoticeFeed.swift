import Domain
import Foundation
import Observation

// Change 227: the line statuses behind a screen's service notices, kept per line (review 1 F3: a board whose lines
// change from one refresh to the next keeps its notices, and only the lines not held are asked for). A line is asked
// again after two minutes (the broker's own cache), or 30 seconds after a failed ask. A failure keeps the last answer;
// past ten minutes old it is shown with "couldn't check" beside it (review 1 F7). Until a line's first answer arrives
// nothing is claimed for it either way.

@MainActor
@Observable
public final class ServiceNoticeFeed {
    /// The last answer for each line: its status (nil: TfL answered without it, nothing to say) and when it came.
    private var held: [String: (status: LineStatusWire?, at: Date)] = [:]
    /// Lines whose last ask failed, and when.
    private var failed: [String: Date] = [:]
    /// The broker has no line status (an older one): nothing is claimed, asked again after ten minutes.
    private var unavailableSince: Date?
    @ObservationIgnored private var loading: Set<String> = []
    @ObservationIgnored private let provider: any TransitProvider
    @ObservationIgnored private let now: () -> Date
    /// The timer of a screen that follows its lines (the app's deadline port; nil: a feed that never follows, as the board's own).
    @ObservationIgnored private let deadlines: (any DeadlineScheduler)?
    @ObservationIgnored private var follow: DeadlineHandle?
    /// The last ask of a followed screen (for tests to await: the question is out before its answer is taken).
    @ObservationIgnored private(set) var asking: Task<Bool, Never>?
    /// Bumped whenever following starts or stops, so a deadline of an earlier one does nothing.
    @ObservationIgnored private var following = 0

    /// A line is asked for again after this long; after a failure, sooner.
    static let refreshAfter: TimeInterval = 120
    static let retryAfter: TimeInterval = 30
    /// An answer older than this is shown with "couldn't check".
    static let staleAfter: TimeInterval = 600
    /// A screen that follows its lines asks this often (the feed asks the broker only when a line is due; review 1 F4).
    static let askEvery: Duration = .seconds(60)
    /// Lines kept; the oldest go first.
    static let maxKept = 200

    public init(provider: any TransitProvider, deadlines: (any DeadlineScheduler)? = nil, now: @escaping () -> Date) {
        self.provider = provider
        self.deadlines = deadlines
        self.now = now
    }

    /// A screen came up with these lines (or its lines changed): asks now, then every `askEvery` until `unfollow()`.
    public func follow(_ ids: [String]) {
        following += 1
        follow?.cancel()
        follow = nil
        ask(ids, following)
    }

    /// The screen went away: nothing more is asked for it.
    public func unfollow() {
        following += 1
        follow?.cancel()
        follow = nil
    }

    private func ask(_ ids: [String], _ token: Int) {
        guard token == following else { return }
        asking = Task { await load(ids) }
        follow = deadlines?.schedule(after: Self.askEvery) { [weak self] in
            Task { @MainActor in self?.ask(ids, token) }
        }
    }

    /// A key for a set of lines: their ids cleaned, once each, sorted, at most 20 ("" when none).
    public static func key(_ ids: [String]) -> String { lines(ids).joined(separator: ",") }

    static func lines(_ ids: [String]) -> [String] {
        Array(Set(ids.compactMap { LegCaution.cleanLineID($0) }).sorted().prefix(20))
    }

    /// Seconds since `date`; a clock set back counts as long ago, never as fresh for ever.
    private func age(_ date: Date) -> TimeInterval {
        let a = now().timeIntervalSince(date)
        return a >= 0 ? a : .infinity
    }

    /// Asks for the lines not held, or held too long, unless a request for them is already out. True when an answer
    /// (or a failure) arrived.
    @discardableResult
    public func load(_ ids: [String]) async -> Bool {
        if let since = unavailableSince, age(since) < Self.staleAfter { return false }
        let due = Self.lines(ids).filter { id in
            guard !loading.contains(id) else { return false }
            if let f = failed[id], age(f) < Self.retryAfter { return false }
            if let h = held[id], failed[id] == nil, age(h.at) < Self.refreshAfter { return false }
            return true
        }
        guard !due.isEmpty else { return false }
        loading.formUnion(due)
        defer { loading.subtract(due) }
        let answer = await provider.lineStatus(due)
        let t = now()
        switch answer {
        case .statuses(let list):
            unavailableSince = nil
            var byID: [String: LineStatusWire] = [:]
            for s in list { if let id = LegCaution.cleanLineID(s.lineId), byID[id] == nil { byID[id] = s } }
            for id in due {
                held[id] = (byID[id], t)
                failed[id] = nil
            }
        case .couldNotCheck:
            for id in due { failed[id] = t }
        case .notAvailable:
            unavailableSince = t
            for id in due { held[id] = nil; failed[id] = nil }
        }
        if held.count > Self.maxKept {
            for id in held.sorted(by: { $0.value.at < $1.value.at }).prefix(held.count - Self.maxKept).map(\.key) { held[id] = nil }
        }
        if failed.count > Self.maxKept {
            for id in failed.sorted(by: { $0.value < $1.value }).prefix(failed.count - Self.maxKept).map(\.key) { failed[id] = nil }
        }
        return true
    }

    /// The notices for these rides from the answers held for their lines, with "couldn't check" when a line has no
    /// answer after a failed ask, or only one over ten minutes old.
    public func notices(_ rides: [ServiceNotices.Ride]) -> [ShownNotice] {
        guard unavailableSince == nil else { return [] }
        let ids = Self.lines(rides.map(\.lineID))
        let statuses = ids.compactMap { held[$0]?.status }
        let unchecked = ids.contains { id in
            if let h = held[id] { return age(h.at) >= Self.staleAfter }
            return failed[id] != nil
        }
        return ServiceNotices.shown(.statuses(statuses), rides: rides)
            + (unchecked ? ServiceNotices.shown(.couldNotCheck, rides: rides) : [])
    }
}

