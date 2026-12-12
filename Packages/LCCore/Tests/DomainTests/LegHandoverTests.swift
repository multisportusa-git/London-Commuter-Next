import Domain
import Foundation
import Testing

// Change 168: the pure handover rules (`LegHandover`) and the additive `LegMemory` fields. Every rule is total: an
// unreadable time or a clock moved back gives the old behaviour or "unknown", never a crash or a longer walk.

@Suite struct LegHandoverTests {
    static let t0 = Date(timeIntervalSince1970: 1_792_000_000)
    static func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }

    // MARK: Walk from getting off

    @Test func readyAtCountsTheWalkFromGettingOffElseFromTheEnd() {
        let off = LegMemory(legID: "a", phase: .arrived, alightedAt: Self.at(0))
        #expect(LegHandover.readyAt(previous: off, walk: 300) == Self.at(5))
        let unconfirmed = LegMemory(legID: "a", phase: .arrived, ended: .unconfirmed, endedAt: Self.at(1))
        #expect(LegHandover.readyAt(previous: unconfirmed, walk: 300) == Self.at(6))
        #expect(LegHandover.readyAt(previous: off, walk: nil) == Self.at(0), "no walk: ready on getting off")
        #expect(LegHandover.readyAt(previous: off, walk: .nan) == Self.at(0))
        #expect(LegHandover.readyAt(previous: LegMemory(legID: "a", phase: .arrived), walk: 300) == nil)
        #expect(LegHandover.readyAt(previous: nil, walk: 300) == nil)
    }

    @Test func remainingWalkIsBetweenZeroAndTheWalkWhateverTheClock() {
        let ready = Self.at(5)
        #expect(LegHandover.remainingWalk(readyAt: ready, walk: 300, now: Self.at(3)) == 120)
        #expect(LegHandover.remainingWalk(readyAt: ready, walk: 300, now: Self.at(9)) == 0)
        #expect(LegHandover.remainingWalk(readyAt: ready, walk: 300, now: Self.at(-60)) == 300, "a clock moved back")
        #expect(LegHandover.remainingWalk(readyAt: nil, walk: 300, now: Self.at(3)) == 300, "unknown start: the old rule")
        #expect(LegHandover.remainingWalk(readyAt: ready, walk: nil, now: Self.at(3)) == 0)
        #expect(LegHandover.remainingWalk(readyAt: ready, walk: -5, now: Self.at(3)) == 0)
        #expect(LegHandover.remainingWalk(readyAt: Date(timeIntervalSinceReferenceDate: .nan), walk: 300, now: Self.at(3)) == 300)
    }

    @Test func reachableAllowsTheBoardsRoundingOnly() {
        #expect(LegHandover.isReachable(Self.at(5), readyBy: Self.at(5)))
        #expect(LegHandover.isReachable(Self.at(5).addingTimeInterval(-LegHandover.reachSlack), readyBy: Self.at(5)))
        #expect(!LegHandover.isReachable(Self.at(4), readyBy: Self.at(5)))
        #expect(LegHandover.isReachable(Self.at(4), readyBy: Date(timeIntervalSinceReferenceDate: .infinity)), "unreadable: never drops a run")
    }

    // MARK: One station, two codes

    static let alight = StopRef(id: "940GZZDLWLA", name: "Woolwich Arsenal DLR Station", latitude: 51.4904, longitude: 0.0692)
    static let hub = StopRef(id: "HUBWWA", name: "Woolwich Arsenal")

    @Test func sameStationByNameUnlessFarApart() {
        #expect(LegHandover.sameStation(Self.alight, Self.hub))
        #expect(LegHandover.sameStation(StopRef(id: "490X", name: "North Greenwich Station"), StopRef(id: "940GZZLUNGW", name: "North Greenwich Underground Station")))
        let farAway = StopRef(id: "X", name: "Woolwich Arsenal", latitude: 51.52, longitude: 0.07)
        #expect(!LegHandover.sameStation(Self.alight, farAway), "the same name 3 km away is another place")
        #expect(!LegHandover.sameStation(StopRef(id: "A", name: ""), StopRef(id: "B", name: "")))
        #expect(!LegHandover.sameStation(Self.alight, StopRef(id: "C", name: "Charlton")))
    }

    @Test func theNextBoardBorrowsThePositionAndTheOtherCodeOnlyForTheSameStation() {
        let next = TripPlanLeg(id: "n", mode: .nationalRail, line: LineRef(id: "SE", name: "Southeastern"), board: Self.hub, alight: nil)
        let board = LegHandover.boardStop(next: next, previousAlight: Self.alight)
        #expect(board.id == "HUBWWA" && board.latitude == 51.4904 && board.longitude == 0.0692)
        #expect(LegHandover.alternateBoardID(next: next, previousAlight: Self.alight) == "940GZZDLWLA")
        let charlton = StopRef(id: "C", name: "Charlton", latitude: 51.48, longitude: 0.03)
        #expect(LegHandover.boardStop(next: next, previousAlight: charlton).latitude == nil)
        #expect(LegHandover.alternateBoardID(next: next, previousAlight: charlton) == nil)
        #expect(LegHandover.alternateBoardID(next: next, previousAlight: nil) == nil)
        var placed = next
        placed.board.latitude = 51.0
        placed.board.longitude = 0.1
        #expect(LegHandover.boardStop(next: placed, previousAlight: Self.alight).latitude == 51.0, "its own position wins")
    }

    // MARK: No arrival seen

    @Test func unconfirmedEndOnlyPastTheGraceAndNeverOnAClockMovedBack() {
        let grace = LegHandover.unconfirmedArrivalGrace / 60
        #expect(LegHandover.unconfirmedEnd(expectedArrival: Self.at(0), plannedArrival: Self.at(3), now: Self.at(grace - 1)) == nil)
        #expect(LegHandover.unconfirmedEnd(expectedArrival: Self.at(0), plannedArrival: Self.at(3), now: Self.at(grace + 1)) == Self.at(0))
        #expect(LegHandover.unconfirmedEnd(expectedArrival: nil, plannedArrival: Self.at(3), now: Self.at(grace + 4)) == Self.at(3))
        #expect(LegHandover.unconfirmedEnd(expectedArrival: Date(timeIntervalSinceReferenceDate: .nan), plannedArrival: Self.at(3),
                                           now: Self.at(grace + 4)) == Self.at(3), "an unreadable estimate is no estimate")
        #expect(LegHandover.unconfirmedEnd(expectedArrival: nil, plannedArrival: nil, now: Self.at(500)) == nil)
        #expect(LegHandover.unconfirmedEnd(expectedArrival: Self.at(0), plannedArrival: nil, now: Self.at(-60)) == nil)
    }

    // MARK: The snapshot fields

    @Test func legMemoryKeepsWhyAndWhenTheLegEndedAndOldFilesStillRead() throws {
        let m = LegMemory(legID: "a", phase: .arrived, ended: .atNextStop, endedAt: Self.at(2))
        let data = try TripSnapshot.encoder().encode(m)
        let back = try TripSnapshot.decoder().decode(LegMemory.self, from: data)
        #expect(back.ended == .atNextStop && back.endedAt == Self.at(2))

        let old = Data(#"{"legID":"a","phase":"arrived","userConfirmedBoarded":false,"issues":[]}"#.utf8)
        let o = try TripSnapshot.decoder().decode(LegMemory.self, from: old)
        #expect(o.ended == nil && o.endedAt == nil && o.phase == .arrived)

        let newer = Data(#"{"legID":"a","phase":"arrived","ended":"teleported","endedAt":"soon"}"#.utf8)
        let n = try TripSnapshot.decoder().decode(LegMemory.self, from: newer)
        #expect(n.ended == .unknown && n.endedAt == nil, "a newer reason reads as unknown; an unreadable time is dropped")

        var bad = m
        bad.endedAt = Date(timeIntervalSinceReferenceDate: .nan)
        #expect(bad.endedAt == nil)
    }
}
