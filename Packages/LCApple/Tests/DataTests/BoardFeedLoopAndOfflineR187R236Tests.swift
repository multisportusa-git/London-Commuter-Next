@testable import Domain
@testable import Application
@testable import Device
import Foundation
import Testing

// Change 255 (L0, new board). R236: a finished poll loop must not clear the handle of a newer loop (a quick
// inactive/active during a slow fetch left an orphan loop that nothing could stop). R187: the offline line says when the
// board's DATA was current (dataAsOf), not when it was fetched; the two differ by TfL's own lag.

@Suite("R236 and R187: the board feed's loop handle and its offline time")
struct BoardFeedLoopAndOfflineR187R236Tests {
    @Test("R236: an old loop ending leaves the newer loop's handle alone")
    func oldLoopEndingKeepsTheNewLoop() async throws {
        let p = ScriptedProvider([.success(try wire([("R1", "1")]))])
        let feed = BoardFeed(request: BoardRequest(stationID: "CTN"), provider: p, now: { Date() }, sleep: never)
        // Held to the end: a dropped stream unsubscribes, and a feed with no subscriber rightly runs no loop.
        let updates = await feed.updates()
        let first = await feed.loopGeneration
        await feed.setActive(false)
        await feed.setActive(true)
        let second = await feed.loopGeneration
        #expect(second != first, "a restarted loop is a new generation")
        #expect(await feed.isPolling)
        await feed.loopEnded(generation: first) // the cancelled loop's tail runs late
        #expect(await feed.isPolling, "the newer loop is still the feed's loop")
        await feed.loopEnded(generation: second)
        #expect(await !feed.isPolling, "its own end does clear it")
        withExtendedLifetime(updates) {}
    }

    @Test("R187: offline carries the data's own time, not the fetch time")
    func offlineSinceIsDataAsOf() throws {
        let fetch = Date(timeIntervalSince1970: 1_791_000_000)
        let board = try BoardFeedAgeR160Tests.board(age: 90, at: fetch)
        let data = BoardData(board: board, source: .liveTfL, fetchedAt: fetch, platformChanges: [:])
        #expect(data.dataAsOf != fetch)
        let state = BoardFeed.failureState(.offline, lastGood: data, at: fetch.addingTimeInterval(300))
        guard case .offline(_, let since) = state else { Issue.record("not offline: \(state)"); return }
        #expect(since == data.dataAsOf)
        // Nothing ever loaded: the moment of the failure.
        let none = BoardFeed.failureState(.offline, lastGood: nil, at: fetch)
        guard case .offline(_, let at) = none else { Issue.record("not offline"); return }
        #expect(at == fetch)
    }
}
