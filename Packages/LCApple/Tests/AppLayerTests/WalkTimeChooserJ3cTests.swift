@testable import Domain
@testable import Application
@testable import Device
import Foundation
import Testing

// Walk-time switch in Choose journey (readiness pilot, SR-84): OFF drops the walk to the stop from every option and
// offers what leaves now (up to 2 min ago); ON keeps the planner's options untouched.

private func iso(_ hhmmss: String) -> String { "2026-11-06T\(hhmmss)Z" }
private func at(_ hhmmss: String) -> Date { ISO8601DateFormatter().date(from: iso(hhmmss))! }

private func walk(_ minutes: Int, _ dep: String? = nil, _ arr: String? = nil) -> JourneyLeg {
    JourneyLeg(label: "Walk", color: "#888888", mode: "walking", durationMinutes: minutes,
               departureTime: dep.map(iso), arrivalTime: arr.map(iso))
}

private func ride(_ label: String, mode: String = "bus", _ dep: String? = nil, _ arr: String? = nil) -> JourneyLeg {
    JourneyLeg(label: label, color: "#E1251B", mode: mode, durationMinutes: nil,
               departureTime: dep.map(iso), arrivalTime: arr.map(iso))
}

private func route(_ dep: String, _ arr: String, minutes: Int, legs: [JourneyLeg], fare: JourneyFare? = nil) -> JourneyRoute {
    JourneyRoute(durationMinutes: minutes, departureTime: iso(dep), arrivalTime: iso(arr), legs: legs, transferNote: "", fare: fare)
}

/// A bus option with a leading walk, its bus leaving at `bus`.
private func busOption(bus: String, walk walkMinutes: Int, label: String = "422") -> JourneyRoute {
    let busAt = at(bus)
    let start = ISO8601DateFormatter().string(from: busAt.addingTimeInterval(-Double(walkMinutes) * 60))
    let startClock = String(start.dropFirst(11).dropLast())
    let arrive = ISO8601DateFormatter().string(from: busAt.addingTimeInterval(8 * 60))
    let arriveClock = String(arrive.dropFirst(11).dropLast())
    return route(startClock, arriveClock, minutes: walkMinutes + 8,
                 legs: [walk(walkMinutes, startClock, bus), ride(label, bus, arriveClock)])
}

@Suite struct WalkTimeChooserJ3cTests {
    // A10
    @Test func walkToStopMinutesSumsTheLeadingWalks() {
        #expect(WalkTimeSetting.walkToStopMinutes(route("22:14:00", "22:30:00", minutes: 16, legs: [walk(8), ride("422")])) == 8)
        #expect(WalkTimeSetting.walkToStopMinutes(route("22:14:00", "22:30:00", minutes: 16, legs: [ride("422")])) == 0)
        #expect(WalkTimeSetting.walkToStopMinutes(route("22:14:00", "22:30:00", minutes: 16, legs: [walk(3), walk(2), ride("DLR", mode: "dlr")])) == 5)
        #expect(WalkTimeSetting.walkToStopMinutes(route("22:14:00", "22:30:00", minutes: 16,
                                                         legs: [walk(5), ride("Northern", mode: "tube"), walk(3), ride("422")])) == 5)
    }

    // A11
    @Test func withoutWalkToStopTrimsTheLeadingWalkAndTimesFromTheRide() throws {
        let fare = JourneyFare(totalPence: 175, display: "£1.75")
        let original = route("22:14:00", "22:30:00", minutes: 16,
                             legs: [walk(8, "22:14:00", "22:22:00"), ride("422", "22:22:00", "22:30:00")], fare: fare)
        let trimmed = try #require(WalkTimeSetting.withoutWalkToStop(original, near: at("22:20:00")))
        #expect(trimmed.legs.map(\.label) == ["422"])
        #expect(trimmed.departureTime == "2026-11-06T22:22:00Z")
        #expect(trimmed.durationMinutes == 8)
        #expect(trimmed.arrivalTime == original.arrivalTime)
        #expect(trimmed.fare == fare)
    }

    // A12
    @Test func walkOnlyOptionIsDroppedAndARideFirstOptionIsUnchanged() throws {
        #expect(WalkTimeSetting.withoutWalkToStop(route("22:14:00", "22:30:00", minutes: 16, legs: [walk(16)]), near: at("22:20:00")) == nil)
        let rideFirst = route("22:22:00", "22:30:00", minutes: 8, legs: [ride("422", "22:22:00", "22:30:00")])
        let same = try #require(WalkTimeSetting.withoutWalkToStop(rideFirst, near: at("22:20:00")))
        #expect(same.legs.map(\.label) == ["422"])
        #expect(same.departureTime == rideFirst.departureTime)
        #expect(same.durationMinutes == 8)
    }

    // A13
    @Test func walksBetweenRidesStay() throws {
        let original = route("22:14:00", "22:40:00", minutes: 26, legs: [
            walk(5, "22:14:00", "22:19:00"), ride("Northern", mode: "tube", "22:19:00", "22:30:00"),
            walk(3, "22:30:00", "22:33:00"), ride("422", "22:33:00", "22:40:00")])
        let trimmed = try #require(WalkTimeSetting.withoutWalkToStop(original, near: at("22:20:00")))
        #expect(trimmed.legs.map(\.label) == ["Northern", "Walk", "422"])
        #expect(trimmed.departureTime == "2026-11-06T22:19:00Z")
        #expect(trimmed.durationMinutes == 21)
    }

    // A14: 22:20 on 6 Nov 2026 is GMT, so London wall clock = UTC.
    @Test func earlierRequestTimeGoesBackByTheLongestWalk() throws {
        let routes = [busOption(bus: "22:28:00", walk: 8), busOption(bus: "22:30:00", walk: 3)]
        let earlier = try #require(WalkTimeSetting.earlierRequestTime(for: routes, now: at("22:20:00")))
        #expect(earlier.time == "2212")
        #expect(earlier.date == "20261106")
        let noWalks = [route("22:22:00", "22:30:00", minutes: 8, legs: [ride("422", "22:22:00", "22:30:00")])]
        #expect(WalkTimeSetting.earlierRequestTime(for: noWalks, now: at("22:20:00")) == nil)
    }

    // A15
    @Test func offOptionsKeepWhatLeavesNowDeduplicatedAndSorted() {
        let walkOnly = route("22:20:00", "22:35:00", minutes: 15, legs: [walk(15, "22:20:00", "22:35:00")])
        let inputs = [busOption(bus: "22:21:00", walk: 8), busOption(bus: "22:15:00", walk: 8),
                      busOption(bus: "22:18:30", walk: 2), busOption(bus: "22:28:00", walk: 8),
                      busOption(bus: "22:21:00", walk: 8), walkOnly]
        let out = WalkTimeSetting.offOptions(inputs, now: at("22:20:00"))
        #expect(out.map(\.departureTime) == [iso("22:18:30"), iso("22:21:00"), iso("22:28:00")])
        #expect(out.allSatisfy { WalkTimeSetting.walkToStopMinutes($0) == 0 })
        #expect(out.allSatisfy { !($0.legs.first?.isWalking ?? true) })
    }
}
