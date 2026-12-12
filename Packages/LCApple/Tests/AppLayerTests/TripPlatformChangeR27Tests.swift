@testable import Domain
@testable import Application
@testable import Device
@testable import Presentation
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// R27 (Change 215): pin the trip engine's half. `notePlatform` keeps the last named platform across a blank poll, so
// "1, blank, 2" is still a change from 1 (the board's half was the bug, `BoardFeed.changes`).
@Suite("R27: the trip engine keeps a platform change across a blank poll")
@MainActor
struct TripPlatformChangeR27Tests {
    @Test func oneThenBlankThenTwoIsAChangeFromOne() async throws {
        let r = BrokerRig()
        try r.arrivals("WWA", [Rail.row(Rail.rid, scheduled: T.at(10), platform: "1")])
        try r.rail(Rail.rid, Rail.calls(dep: T.at(10)).map { var c = $0; c.platform = nil; return c })
        r.session.start(TripStartRequest(plan: T.plan([Rail.leg()])))
        await r.at(T.t0)
        try r.arrivals("WWA", [Rail.row(Rail.rid, scheduled: T.at(10), platform: "")])
        await r.at(T.at(1))
        #expect(r.issue(.platformChange) == nil, "a blank platform is not a change")
        try r.arrivals("WWA", [Rail.row(Rail.rid, scheduled: T.at(10), platform: "2")])
        await r.at(T.at(2))
        #expect(r.issue(.platformChange) != nil)
        #expect(r.now?.vehicle?.boardingPoint.point == "2" && r.now?.vehicle?.wasPoint == "1")
        #expect(r.text == "Now platform 2 (was 1)")
    }
}
