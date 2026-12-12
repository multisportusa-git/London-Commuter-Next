import Foundation
import Testing
@testable import Domain

// Change 231 (JB, 17 Oct): tapping a stop opens it in place, one at a time; the map zooms a little closer on it and
// returns to the fitted route when it closes. The pure part: which stop is open, when a tap counts, where the map looks.

@Suite("Stop expansion state (Change 231)")
struct StopExpansionTests {
    private let keys = (0..<5).map { StopExpansion.key(position: $0, stopID: "S\($0)") }

    @Test("a tap opens a stop; the same tap closes it")
    func openAndClose() {
        var e = StopExpansion()
        #expect(e.openKey == nil && !e.isOpen(keys[1]))
        #expect(e.toggle(keys[1], among: keys, locked: false) == .opened)
        #expect(e.isOpen(keys[1]) && e.openKey == keys[1])
        #expect(e.toggle(keys[1], among: keys, locked: false) == .closed)
        #expect(e.openKey == nil)
    }

    @Test("one row open at a time: opening another closes the first")
    func oneAtATime() {
        var e = StopExpansion()
        e.toggle(keys[1], among: keys, locked: false)
        #expect(e.toggle(keys[3], among: keys, locked: false) == .opened)
        #expect(e.isOpen(keys[3]) && !e.isOpen(keys[1]))
    }

    @Test("while locked a tap does nothing, open or closed")
    func locked() {
        var e = StopExpansion()
        #expect(e.toggle(keys[2], among: keys, locked: true) == .ignoredLocked)
        #expect(e.openKey == nil)
        e.toggle(keys[2], among: keys, locked: false)
        #expect(e.toggle(keys[2], among: keys, locked: true) == .ignoredLocked)
        #expect(e.openKey == keys[2])
    }

    @Test("a stop the list no longer has is ignored, and closes on reconcile")
    func unknownAndReconcile() {
        var e = StopExpansion()
        #expect(e.toggle("9:gone", among: keys, locked: false) == .ignoredUnknown)
        #expect(e.openKey == nil)
        e.toggle(keys[4], among: keys, locked: false)
        e.reconcile(keys: Array(keys.prefix(4)))
        #expect(e.openKey == nil)
        e.toggle(keys[1], among: keys, locked: false)
        e.reconcile(keys: keys)
        #expect(e.openKey == keys[1], "a list that still has it keeps it open")
        e.close()
        #expect(e.openKey == nil)
    }

    @Test("a loop route that calls at one stop twice opens one row, not both")
    func loopRoute() {
        let loop = [StopExpansion.key(position: 0, stopID: "A"), StopExpansion.key(position: 1, stopID: "B"), StopExpansion.key(position: 2, stopID: "A")]
        var e = StopExpansion()
        e.toggle(loop[0], among: loop, locked: false)
        #expect(e.isOpen(loop[0]) && !e.isOpen(loop[2]))
    }
}

@Suite("Stop focus on the map (Change 231)")
struct StopFocusTests {
    private let stop = GeoPoint(latitude: 51.4846, longitude: 0.0390)!
    private let fitted = GeoRegion(latitude: 51.49, longitude: 0.04, latitudeDelta: 0.04, longitudeDelta: 0.06)

    @Test("centred on the stop, half the fitted span")
    func centredAndCloser() {
        let f = StopFocus.make(key: "1:S1", point: stop, fitted: fitted)
        #expect(f.region.latitude == stop.latitude && f.region.longitude == stop.longitude)
        #expect(abs(f.region.latitudeDelta - 0.02) < 1e-9 && abs(f.region.longitudeDelta - 0.03) < 1e-9)
        #expect(f.key == "1:S1" && f.point == stop)
    }

    @Test("a short leg is not zoomed out: never wider than the fitted view, never under the floor")
    func clamped() {
        let tiny = GeoRegion(latitude: 51.4846, longitude: 0.039, latitudeDelta: 0.001, longitudeDelta: 0.001)
        let f = StopFocus.make(key: "k", point: stop, fitted: tiny)
        #expect(f.region.latitudeDelta >= StopFocus.minimumMetres / 111_132 - 1e-12)
        #expect(f.region.latitudeDelta <= max(tiny.latitudeDelta, StopFocus.minimumMetres / 111_132) + 1e-12)
        let none = StopFocus.make(key: "k", point: stop, fitted: nil)
        #expect(abs(none.region.latitudeDelta - StopFocus.minimumMetres / 111_132) < 1e-9)
    }

    @Test("an unreadable fitted region falls back to the floor, never NaN")
    func unreadable() {
        let bad = GeoRegion(latitude: 0, longitude: 0, latitudeDelta: .nan, longitudeDelta: .infinity)
        let f = StopFocus.make(key: "k", point: stop, fitted: bad)
        #expect(f.region.latitudeDelta.isFinite && f.region.longitudeDelta.isFinite && f.region.latitudeDelta > 0)
    }

    @Test("the focus is read from the map's own stops; a stop the map has no place for gives none")
    func fromMapModel() {
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        func s(_ i: Int) -> TripMapModel.Stop {
            TripMapModel.Stop(position: i, stopID: "S\(i)", name: "Stop \(i)",
                              point: Sourced(GeoPoint(latitude: 51.48 + Double(i) * 0.001, longitude: 0.03)!, source: .estimated, asOf: now),
                              chainage: Double(i) * 100, isBoarding: i == 0, isAlighting: i == 2, status: .upcoming)
        }
        let model = TripMapModel(tripID: "t", legIndex: 0, legID: "l", phase: .onBoard, line: nil, mode: .bus, route: nil, geometry: nil,
                                 stops: [s(0), s(1), s(2)], vehicle: nil, rider: nil, riderAbsence: nil, framing: fitted, followPoints: [],
                                 asOf: now, freshness: TripFreshness(kind: .live, asOf: now))
        let f = model.focus(openKey: StopExpansion.key(position: 1, stopID: "S1"))
        #expect(abs((f?.point.latitude ?? 0) - 51.481) < 1e-9)
        #expect(model.focus(openKey: nil) == nil)
        #expect(model.focus(openKey: "7:nowhere") == nil)
    }
}

@Suite("Stop focus camera (Change 231, review 1)")
struct StopFocusCameraTests {
    private let p = GeoPoint(latitude: 51.48, longitude: 0.03)!
    private func focus(_ k: String) -> StopFocus { StopFocus.make(key: k, point: p, fitted: nil) }

    @Test("the same open stop three ticks running moves the camera once")
    func onceNotEveryTick() {
        var c = StopFocusCamera()
        var moves = 0
        for _ in 0..<3 { if c.next(focus: focus("1:a"), ready: true) != nil { moves += 1 } }
        #expect(moves == 1)
    }

    @Test("another stop moves it again; closing goes back to the fitted route once; following pauses only while open")
    func switchAndClose() {
        var c = StopFocusCamera()
        _ = c.next(focus: focus("1:a"), ready: true)
        if case .toStop? = c.next(focus: focus("2:b"), ready: true) {} else { Issue.record("no move to the second stop") }
        #expect(c.next(focus: nil, ready: true) == .toFittedRoute)
        #expect(c.next(focus: nil, ready: true) == nil)
        #expect(StopFocusCamera.pausesFollowing(focus("2:b")) && !StopFocusCamera.pausesFollowing(nil))
    }

    @Test("before the map has a size nothing is consumed: the move happens once it has one")
    func notReady() {
        var c = StopFocusCamera()
        #expect(c.next(focus: focus("1:a"), ready: false) == nil)
        #expect(c.next(focus: focus("1:a"), ready: true) != nil)
        var untouched = StopFocusCamera()
        #expect(untouched.next(focus: nil, ready: true) == nil, "nothing was ever opened: the camera is left alone")
    }

    @Test("a list position that differs from the map's still finds the stop by its id")
    func positionMismatch() {
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let stop = TripMapModel.Stop(position: 0, stopID: "S9", name: "N", point: Sourced(p, source: .estimated, asOf: now), chainage: 0,
                                     isBoarding: true, isAlighting: false, status: nil)
        let model = TripMapModel(tripID: "t", legIndex: 0, legID: "l", phase: .onBoard, line: nil, mode: .bus, route: nil, geometry: nil,
                                 stops: [stop], vehicle: nil, rider: nil, riderAbsence: nil, framing: nil, followPoints: [], asOf: now,
                                 freshness: TripFreshness(kind: .live, asOf: now))
        #expect(model.focus(openKey: "4:S9")?.point == p, "the list's row 4 is the map's stop 0")
        #expect(model.focus(openKey: "4:other") == nil)
    }
}
