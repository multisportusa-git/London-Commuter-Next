@testable import Domain
@testable import Application
@testable import Device
import Foundation
import Testing

// Change 190 (R160), review: a hub whose data hovers near 120 s old must not flip "Live" and stale every poll. Stale above
// 120 s at the fetch; live again only at 100 s or less.

@Suite("R160: the board feed goes stale by its data's age, with hysteresis")
struct BoardFeedAgeR160Tests {
    nonisolated(unsafe) static let iso = ISO8601DateFormatter()

    /// A board whose data is `age` seconds old at `fetch`.
    static func board(age: Double, at fetch: Date) throws -> BoardWire {
        let generated = iso.string(from: fetch.addingTimeInterval(-age))
        let json = #"{"board":"departures","generatedAt":"\#(generated)","rows":[],"messages":[]}"#
        return try JSONDecoder().decode(BoardWire.self, from: Data(json.utf8))
    }

    static func isStale(_ s: LoadState<BoardData>) -> Bool {
        if case .stale = s { return true }
        return false
    }

    @Test func staleAbove120LiveAgainOnlyAt100OrLess() async throws {
        let clock = TestClock()
        let start = clock.now
        // One poll every 10 s; the data's age at each fetch, and whether the board is stale after it.
        let steps: [(age: Double, stale: Bool)] = [
            (121, true),   // past 120 s: stale
            (110, true),   // still over 100 s: stays stale (no flip back)
            (95, false),   // 100 s or less: live again
            (110, false),  // live, and under 120 s: stays live (no flip)
            (120, false),  // exactly 120 s: live
            (121, true),   // past 120 s again
            (50, false),   // a healthy feed again
        ]
        let answers = try steps.enumerated().map { i, s in
            Result<BoardWire, ProviderError>.success(try Self.board(age: s.age, at: start.addingTimeInterval(Double(i) * 10)))
        }
        let p = ScriptedProvider(answers, clock: clock)
        let feed = BoardFeed(request: BoardRequest(stationID: "CTN"), provider: p, now: { clock.now }, sleep: never)
        for (i, s) in steps.enumerated() {
            if i > 0 { clock.advance(10) }
            await feed.refresh()
            let state = await feed.current
            #expect(Self.isStale(state) == s.stale, "poll \(i), data \(s.age) s old: \(state)")
            #expect(state.value != nil, "the board stays on screen either way")
        }
    }

    @Test func theRuleOnItsOwn() throws {
        let fetch = Date(timeIntervalSince1970: 1_791_000_000)
        func data(_ age: Double) throws -> BoardData {
            BoardData(board: try Self.board(age: age, at: fetch), source: .liveTfL, fetchedAt: fetch, platformChanges: [:])
        }
        #expect(try data(121).isStaleAtFetch(afterStale: false))
        #expect(try !data(120).isStaleAtFetch(afterStale: false))
        #expect(try data(110).isStaleAtFetch(afterStale: true))
        #expect(try !data(100).isStaleAtFetch(afterStale: true))
        #expect(try !data(95).isStaleAtFetch(afterStale: true))
    }
}
