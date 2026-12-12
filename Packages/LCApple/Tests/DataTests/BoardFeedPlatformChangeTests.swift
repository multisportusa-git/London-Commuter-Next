@testable import Domain
@testable import Application
@testable import Device
import Foundation
import Testing

// R27 (Change 215): a National Rail platform change must not be lost when one poll in between shows the platform
// blank (Darwin hides it for a poll or two). The "before" is the last platform the train was announced at, not
// the last board, and a change already seen survives a blank poll.
@Suite("Board feed: platform change across a blank poll (R27)")
struct BoardFeedPlatformChangeTests {
    private func feed(_ boards: [[(id: String, platform: String)]], clock: TestClock) throws -> BoardFeed {
        let p = ScriptedProvider(try boards.map { .success(try wire($0)) }, clock: clock)
        return BoardFeed(request: BoardRequest(stationID: "LBG"), provider: p, now: { clock.now }, sleep: never)
    }

    @Test func fourThenBlankThenFiveIsAChangeFromFour() async throws {
        let clock = TestClock()
        let f = try feed([[("R1", "4")], [("R1", "")], [("R1", "5")]], clock: clock)
        await f.refresh()
        clock.advance(10)
        await f.refresh()
        clock.advance(10)
        await f.refresh()
        #expect(await f.current.value?.platformChanges["R1"] == PlatformChange(from: "4", to: "5", seenAt: clock.now))
    }

    @Test func fourThenBlankThenFourIsNoChange() async throws {
        let clock = TestClock()
        let f = try feed([[("R1", "4")], [("R1", "")], [("R1", "4")]], clock: clock)
        await f.refresh()
        await f.refresh()
        await f.refresh()
        #expect(await f.current.value?.platformChanges.isEmpty == true)
    }

    @Test func aSeenChangeSurvivesABlankPoll() async throws {
        let clock = TestClock()
        let f = try feed([[("R1", "4")], [("R1", "5")], [("R1", "")], [("R1", "5")]], clock: clock)
        await f.refresh()
        clock.advance(10)
        await f.refresh()
        let seen = clock.now
        let change = PlatformChange(from: "4", to: "5", seenAt: seen)
        clock.advance(10)
        await f.refresh()
        #expect(await f.current.value?.platformChanges["R1"] == change, "kept while the platform is blank")
        clock.advance(10)
        await f.refresh()
        #expect(await f.current.value?.platformChanges["R1"] == change, "same change, first-seen time kept")
    }

    @Test func twoBlankPollsStillRememberTheAnnouncedPlatform() async throws {
        let clock = TestClock()
        let f = try feed([[("R1", "4")], [("R1", "")], [("R1", "")], [("R1", "6")]], clock: clock)
        for _ in 0..<4 { await f.refresh() }
        #expect(await f.current.value?.platformChanges["R1"]?.from == "4")
        #expect(await f.current.value?.platformChanges["R1"]?.to == "6")
    }

    @Test func aTrainThatLeavesTheBoardIsForgotten() async throws {
        let clock = TestClock()
        // R1 at 4, then off the board for a poll (row cap, re-ordering), then back at 5: the memory is bounded by the
        // board, so this is read as an announcement (a known gap, accepted to keep the memory bounded).
        let f = try feed([[("R1", "4")], [("R2", "2")], [("R1", "5")]], clock: clock)
        for _ in 0..<3 { await f.refresh() }
        #expect(await f.current.value?.platformChanges.isEmpty == true)
        #expect(await f.current.value?.lastPlatform == ["R1": "5"])
    }

    @Test func aBlankFirstSightingIsStillAnAnnouncement() async throws {
        let clock = TestClock()
        let f = try feed([[("R1", "")], [("R1", "")], [("R1", "3")]], clock: clock)
        for _ in 0..<3 { await f.refresh() }
        #expect(await f.current.value?.platformChanges.isEmpty == true)
    }

    // Review 1, finding 2: a loop train calls twice at one station, so its RID is on the board twice, usually at two
    // platforms. Each call is its own row ("R1", then "R1#1", as `BoardRowIdentity.id` numbers them), never a change between them.
    @Test func aTrainCallingTwiceIsTwoRowsNotAChange() async throws {
        let clock = TestClock()
        let f = try feed([[("R1", "3"), ("R1", "11")], [("R1", "3"), ("R1", "11")], [("R1", "3"), ("R1", "12")]], clock: clock)
        await f.refresh()
        await f.refresh()
        #expect(await f.current.value?.platformChanges.isEmpty == true, "two calls of one train read as a change")
        #expect(await f.current.value?.lastPlatform == ["R1": "3", "R1#1": "11"])
        clock.advance(10)
        await f.refresh()
        #expect(await f.current.value?.platformChanges == ["R1#1": PlatformChange(from: "11", to: "12", seenAt: clock.now)])
    }

    // Review 1, suggestion: the R11 placeholders in the middle poll say nothing, like a blank.
    @Test(arguments: ["Platform Unknown", "null"])
    func aPlaceholderInTheMiddleIsLikeABlank(_ placeholder: String) async throws {
        let clock = TestClock()
        let f = try feed([[("R1", "4")], [("R1", placeholder)], [("R1", "5")]], clock: clock)
        for _ in 0..<3 { await f.refresh() }
        #expect(await f.current.value?.platformChanges["R1"]?.from == "4")
        #expect(await f.current.value?.platformChanges["R1"]?.to == "5")
    }

    @Test func aPlaceholderFirstSightingIsStillAnAnnouncement() async throws {
        let clock = TestClock()
        let f = try feed([[("R1", "Platform Unknown")], [("R1", "3")]], clock: clock)
        await f.refresh()
        await f.refresh()
        #expect(await f.current.value?.platformChanges.isEmpty == true)
    }
}
