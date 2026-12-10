import Application
import Domain
import Foundation
import Testing

// The legacy screens' safety patch (JB, 14 Oct): a bus row on the old Stations-tab leave-by board said
// "486 · Platform M". The app target cannot be unit-tested, so the words come from this one pure helper, which those
// views call (LeaveByBoardView, PlatformBoardView, WidgetBoardView, NearbyView, JourneyView).

@Suite("Point labels for the legacy screens")
struct PointLabelTests {
    private func departure(mode: String, platform: String) throws -> Departure {
        let json = #"[{"line":"L","mode":"\#(mode)","platform":"\#(platform)","destination":"D","expectedAt":"2026-10-12T07:05:00Z","scheduledAt":"2026-10-12T07:05:00Z","secondsToArrive":300}]"#
        return try #require(try JSONDecoder().decode([Departure].self, from: Data(json.utf8)).first)
    }

    @Test func eachModeNamesItsOwnPoint() throws {
        #expect(try departure(mode: "bus", platform: "M").pointLabel("M") == "Stop M")
        #expect(try departure(mode: "replacement-bus", platform: "B").pointLabel("B") == "Stop B")
        #expect(try departure(mode: "tram", platform: "2").pointLabel("2") == "Stop 2")
        #expect(try departure(mode: "tube", platform: "3").pointLabel("3") == "Platform 3")
        #expect(try departure(mode: "national-rail", platform: "3").pointLabel("3", .short) == "Plat 3")
        #expect(try departure(mode: "bus", platform: "M").pointLabel("M", .short) == "Stop M")
        #expect(try departure(mode: "river-bus", platform: "Greenwich").pointLabel("Greenwich") == "Greenwich")
        // A mode this build does not know reads as a platform, as those screens always did.
        #expect(try departure(mode: "hovercraft", platform: "1").pointLabel("1") == "Platform 1")
    }

    /// Darwin's "BUS" on a rail replacement bus is not a stop letter: never "Stop BUS" (review, Change 124).
    @Test func aReplacementBusOnBUSHasNoStopLetter() throws {
        let label = try departure(mode: "replacement-bus", platform: "BUS").pointLabel("BUS")
        #expect(label != "Stop BUS" && !label.contains("BUS"), "\(label)")
        #expect(try departure(mode: "replacement-bus", platform: "bus").pointLabel("bus", .short).contains("bus") == false)
        #expect(try departure(mode: "replacement-bus", platform: "B").pointLabel("B") == "Stop B")
    }

    /// With an official sign the worked-out heading is not drawn, but it is kept for tracking (review, Change 124).
    @Test func aSignHidesTheWorkedOutHeadingButKeepsIt() throws {
        let d = try #require(DirectionLabel.board(direction: nil, estimate: nil,
                                                  label: BoardDirectionLabelWire(sign: "Eastbound", heading: "NW", headingBasis: "destination")))
        #expect(d.sign == "Eastbound" && d.heading == .nw && d.basis != .unknown)
        #expect(d.showsComputedHeading == false)
    }

    @Test func trainsKeepPlatformsBusesAndTramsHaveStops() {
        for mode in [WireMode.bus, .replacementBus, .tram] { #expect(mode.boardingPointKind == .stopLetter) }
        for mode in [WireMode.tube, .dlr, .overground, .elizabethLine, .nationalRail] { #expect(mode.boardingPointKind == .platform) }
        #expect(WireMode.riverBus.boardingPointKind == .pier)
        for mode in [WireMode.walking, .cableCar, .unknown] { #expect(mode.boardingPointKind == .unknown) }
    }

    /// Change 131: the legacy boards' column heading said "PLAT" over a bus stop's letters (seen at Nadine Street,
    /// Change 124 check). It now follows the rows' own modes, and a hub with both says so.
    @Test func theColumnHeadingFollowsTheRowsModes() throws {
        let bus = try departure(mode: "bus", platform: "M"), tram = try departure(mode: "tram", platform: "2")
        let tube = try departure(mode: "tube", platform: "3"), rail = try departure(mode: "national-rail", platform: "1")
        let odd = try departure(mode: "hovercraft", platform: "1"), boat = try departure(mode: "river-bus", platform: "Greenwich")
        #expect([bus, tram].pointColumnHeading == PointColumnHeading(text: "STOP", spoken: "Stop"))
        #expect([boat].pointColumnHeading.text == "STOP")
        #expect([tube, rail].pointColumnHeading == PointColumnHeading(text: "PLAT", spoken: "Platform"))
        #expect([bus, tube].pointColumnHeading == PointColumnHeading(text: "PL/ST", spoken: "Platform or stop"))
        // Unknown kinds don't count; nothing at all reads as before.
        #expect([bus, odd].pointColumnHeading.text == "STOP")
        #expect([odd].pointColumnHeading.text == "PLAT")
        #expect([Departure]().pointColumnHeading.text == "PLAT")
    }
}
