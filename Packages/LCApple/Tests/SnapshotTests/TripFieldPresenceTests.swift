@testable import Presentation
@testable import Application
@testable import Domain
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing
@testable import ThemeWireframe

// F4 field presence for the trip screen (cycle 1 PR-B), in the style of FieldPresenceTests: every field a trip
// fixture's screen model carries must be drawn by Wireframe, the reference theme, under its own name and with the
// model's own words. The maps below are fixed here, not taken from the code under test.

@Suite("Trip field presence (F4)")
@MainActor
struct TripFieldPresenceTests {
    typealias Map = [String: [SlotField]]

    static let header: Map = [
        "from": [.from], "to": [.to], "towards": [.towards], "mode": [.mode], "line": [.line],
        "direction": [.sign, .heading],
    ]
    static let headerNot: [String: String] = [
        "legIndex": "drawn with legCount as one field, .legs (\"Leg {n} of {m}\"), for a trip of more than one leg; tested apart",
        "legCount": "drawn with legIndex as one field, .legs (\"Leg {n} of {m}\"), for a trip of more than one leg; tested apart","lineID": "official colour and glyph in themes that draw them; Wireframe prints the line's name"]

    static let now: Map = ["instruction": [.instruction], "then": [.nextStep], "proposal": [.proposal], "question": [.prompt], "emptyState": [.instruction]]
    static let nowNot: [String: String] = [
        "emphasis": "the box outline (TripEmphasisMark), tested apart",
        "actions": "buttons under the fields (TripActionList), tested through TripAction",
    ]

    static let vehicle: Map = [
        "mode": [.mode], "line": [.line], "frontDisplay": [.frontDisplay], "point": [.place], "place": [.place], "side": [.sideOfRoad],
        "platformChange": [.platform], "direction": [.sign, .heading], "whichOne": [.whichOne], "eitherWorks": [.eitherWorks],
        "departs": [.departs], "departsHonesty": [.honesty],
    ]
    static let vehicleNot: [String: String] = ["lineID": "official colour and glyph in themes that draw them; Wireframe prints the line's name"]

    static let row: Map = [
        "name": [.station], "time": [.time], "isBoarding": [.boarding], "isAlighting": [.alighting], "honesty": [.honesty],
    ]
    static let rowNot: [String: String] = [
        "id": "identity",
        "detail": "what opens under the row on a tap (Change 231): drawn by the shared StopDetailPanel (chassis words), not a Wireframe field; tested in StopDetailC231Tests",
        "status": "drawn in words inside the station field (\"Charlton, passed\", trip.stop.*) beside its symbol; never as its identifier; tested apart",
    ]

    static let nextStop: Map = ["name": [.nextStop], "label": [.nextStop], "at": [.time]]
    static let eta: Map = ["label": [.eta], "at": [.eta], "uncertainty": [.uncertainty], "stopsLeft": [.stopsLeft]]

    static let screenNot: [String: String] = [
        "isActive": "chooses the slots (slots), not a field", "phase": "chooses the slots and the instruction; the instruction says it",
        "header": "the tripHeader slot", "now": "the tripNow slot", "vehicle": "the tripVehicle slot", "progress": "the tripProgress slot",
        "nextStop": "the tripNextStop slot", "eta": "the tripETA slot",
        "freshness": "the footer: state line and reason code (footer fields)", "generatedAt": "the footer: Updated (footer fields)",
        "notices": "the Chassis service-notice slot above every template (Change 227), not a theme slot",
    ]

    /// Fields no fixture carries yet ("model.field"), and why. Must match exactly, so a fixture cannot quietly stop
    /// exercising one.
    static let notInFixtures: [String: String] = [
        "row.honesty": "every fixture's progress rows carry live times (a departure's and an ETA's honesty are exercised)",
    ]

    let all = TripFixtures.all()

    static func children(_ x: Any) -> [(String, Any)] {
        Mirror(reflecting: x).children.compactMap { c in c.label.map { ($0, c.value) } }
    }

    /// nil when an optional is nil; otherwise the unwrapped value.
    static func unwrapped(_ v: Any) -> Any? {
        let m = Mirror(reflecting: v)
        if m.displayStyle == .optional { return m.children.first?.value }
        return v
    }

    /// The fields one model carries, and the words each must show.
    static func carried(_ model: Any, _ map: Map, not: [String: String]) -> (fields: Set<SlotField>, words: [(SlotField, String)], unclassified: [String]) {
        var fields = Set<SlotField>(), words: [(SlotField, String)] = [], unclassified: [String] = []
        for (label, raw) in children(model) {
            // With no trip, the empty-state sentence replaces the generic instruction.
            if label == "instruction", (model as? TripNowSlotModel)?.emptyState != nil { continue }
            guard let targets = map[label] else {
                if not[label] == nil { unclassified.append(label) }
                continue
            }
            guard let value = unwrapped(raw) else { continue }
            if let d = value as? TripDirectionModel {
                if let s = d.sign { fields.insert(.sign); words.append((.sign, s.text())) }
                if let h = d.heading { fields.insert(.heading); words.append((.heading, h.text())) }
                continue
            }
            if let list = value as? [Any], list.isEmpty { continue }
            if let flag = value as? Bool, !flag { continue }
            fields.formUnion(targets)
            let target = targets[0]
            switch value {
            case let p as Phrase: words.append((target, p.text()))
            case let l as TripLine: words.append((target, l.text()))
            case let s as Sourced<String>: words.append((target, s.value))
            case let d as Sourced<Date>: words.append((target, BoardFormat.clock(d.value)))
            case let w as WireMode: words.append((target, Phrase(w.nounKey).text()))
            case let s as StopStatus: words.append((target, s.rawValue))
            case is Bool, is Int: break
            default: words.append((target, "unhandled \(label)"))
            }
        }
        return (fields, words, unclassified)
    }

    static func check(_ model: Any, _ map: Map, not: [String: String], drawn: [TripField], _ name: String) {
        let c = carried(model, map, not: not)
        #expect(c.unclassified.isEmpty, "\(name): not classified: \(c.unclassified.sorted())")
        let missing = c.fields.subtracting(drawn.map(\.name))
        #expect(missing.isEmpty, "\(name): Wireframe drops \(missing.map(\.rawValue).sorted())")
        for (field, text) in c.words {
            // A value that is itself a line's text may be drawn inside a fuller field (the place holds the point).
            let found = drawn.contains { $0.name == field && ($0.text.contains(text) || (field == .eta && $0.text.contains(text))) }
            #expect(found, "\(name): \(field.rawValue) should show \"\(text)\"")
        }
    }

    static func exercised(_ kind: String, _ model: Any, _ map: Map, not: [String: String]) -> Set<String> {
        Set(carried(model, map, not: not).fields.map { "\(kind).\($0.rawValue)" })
    }

    @Test func wireframeDrawsEveryFieldTheScreenModelCarries() throws {
        var screens: [(String, TripScreenModel)] = all.map { ($0.0.rawValue, TripScreenModel.make($0.1)) }
        screens.append(("none", TripScreenModel.make(nil)))
        #expect(screens.count > 30)
        for (name, s) in screens {
            if let h = s.header { Self.check(h, Self.header, not: Self.headerNot, drawn: TripFields.header(h), "\(name)/header") }
            Self.check(s.now, Self.now, not: Self.nowNot, drawn: TripFields.now(s.now), "\(name)/now")
            if let v = s.vehicle { Self.check(v, Self.vehicle, not: Self.vehicleNot, drawn: TripFields.vehicle(v), "\(name)/vehicle") }
            for (i, r) in s.progress.enumerated() { Self.check(r, Self.row, not: Self.rowNot, drawn: TripFields.row(r, index: i), "\(name)/progress/\(r.id)") }
            if let n = s.nextStop { Self.check(n, Self.nextStop, not: [:], drawn: TripFields.nextStop(n), "\(name)/nextStop") }
            if let e = s.eta { Self.check(e, Self.eta, not: [:], drawn: TripFields.eta(e), "\(name)/eta") }
        }
    }

    /// A property added to a slot model must be given a field here (and drawn by Wireframe), or a reason.
    @Test func everyModelPropertyIsClassified() throws {
        let s = TripScreenModel.make(TripFixtures.make(.onBoard))
        func check(_ model: Any, _ map: Map, _ not: [String: String], _ name: String) {
            let labels = Set(Self.children(model).map(\.0))
            let classified = Set(map.keys).union(not.keys)
            #expect(labels.subtracting(classified).isEmpty, "\(name) not classified: \(labels.subtracting(classified).sorted())")
            #expect(classified.subtracting(labels).isEmpty, "\(name): no such property: \(classified.subtracting(labels).sorted())")
        }
        check(s, [:], Self.screenNot, "screen")
        check(try #require(s.header), Self.header, Self.headerNot, "header")
        check(s.now, Self.now, Self.nowNot, "now")
        check(try #require(s.vehicle), Self.vehicle, Self.vehicleNot, "vehicle")
        check(try #require(s.progress.first), Self.row, Self.rowNot, "row")
        check(try #require(s.nextStop), Self.nextStop, [:], "nextStop")
        check(try #require(s.eta), Self.eta, [:], "eta")
    }

    /// Fields no fixture carries are not checked at all, so the fixtures must keep carrying every field.
    @Test func fixturesExerciseEveryField() {
        var seen = Set<String>()
        for (_, m) in all {
            let s = TripScreenModel.make(m)
            if let h = s.header { seen.formUnion(Self.exercised("header", h, Self.header, not: Self.headerNot)) }
            seen.formUnion(Self.exercised("now", s.now, Self.now, not: Self.nowNot))
            if let v = s.vehicle { seen.formUnion(Self.exercised("vehicle", v, Self.vehicle, not: Self.vehicleNot)) }
            for r in s.progress { seen.formUnion(Self.exercised("row", r, Self.row, not: Self.rowNot)) }
            if let n = s.nextStop { seen.formUnion(Self.exercised("nextStop", n, Self.nextStop, not: [:])) }
            if let e = s.eta { seen.formUnion(Self.exercised("eta", e, Self.eta, not: [:])) }
        }
        seen.formUnion(Self.exercised("now", TripScreenModel.make(nil).now, Self.now, not: Self.nowNot))
        let maps: [(String, Map)] = [("header", Self.header), ("now", Self.now), ("vehicle", Self.vehicle), ("row", Self.row),
                                     ("nextStop", Self.nextStop), ("eta", Self.eta)]
        let every = Set(maps.flatMap { kind, map in map.values.flatMap { $0 }.map { "\(kind).\($0.rawValue)" } })
        let unexercised = every.subtracting(seen)
        #expect(unexercised == Set(Self.notInFixtures.keys), "no fixture carries: \(unexercised.sorted())")
    }

    /// The check must see a dropped field: against a field list missing one, it fails.
    @Test func theCheckSeesADroppedField() throws {
        let s = TripScreenModel.make(TripFixtures.make(.secondTrain))
        let v = try #require(s.vehicle)
        let c = Self.carried(v, Self.vehicle, not: Self.vehicleNot)
        #expect(c.fields.contains(.whichOne) && c.fields.contains(.place) && c.fields.contains(.departs))
        let without = TripFields.vehicle(v).filter { $0.name != .whichOne }
        #expect(!c.fields.subtracting(without.map(\.name)).isEmpty)
    }

    /// Field ids are stable and unique, so a field appearing between polls does not shift the others.
    @Test func fieldIdsAreUniqueWithinASlot() {
        for (f, m) in all {
            let s = TripScreenModel.make(m)
            var lists: [[TripField]] = [TripFields.now(s.now), TripFields.footer(s, now: TripFixtures.referenceNow)]
            if let h = s.header { lists.append(TripFields.header(h)) }
            if let v = s.vehicle { lists.append(TripFields.vehicle(v)) }
            for (i, r) in s.progress.enumerated() { lists.append(TripFields.row(r, index: i)) }
            for l in lists { #expect(Set(l.map(\.id)).count == l.count, "\(f.rawValue)") }
        }
    }

    // Review fixes: an identifier is never drawn as a value.

    /// Wireframe is reachable by riders (-themeSafeMode): no row prints "skipped", "upcoming" or "unknown".
    @Test func noRowFieldPrintsAStatusIdentifier() {
        let identifiers = Set(StopStatus.allCases.map(\.rawValue))
        for (f, m) in all {
            for (i, r) in TripScreenModel.make(m).progress.enumerated() {
                let fields = TripFields.row(r, index: i)
                #expect(!fields.contains { $0.name == .status }, "\(f.rawValue)")
                #expect(!fields.contains { identifiers.contains($0.text) }, "\(f.rawValue): \(fields.map(\.text))")
            }
        }
    }

    /// With no status words, each state still reads from its own symbol.
    @Test func everyStopStatusHasItsOwnSymbol() {
        let names = StopStatus.allCases.map(\.symbolName)
        #expect(Set(names).count == names.count && !names.contains(""))
    }

    @Test func theFooterDrawsNoReasonCodeOrIdentifier() {
        for (f, m) in all {
            let s = TripScreenModel.make(m)
            let fields = TripFields.footer(s, now: TripFixtures.referenceNow)
            #expect(!fields.contains { $0.name == .reason }, "\(f.rawValue)")
            if let code = m.freshness.reasonCode { #expect(!fields.contains { $0.text.contains(code) }, "\(f.rawValue) draws \(code)") }
        }
        #expect(TripFixtures.make(.refused).freshness.reasonCode == "no_journey")
    }

    // Wiring PR (Change 120): the words PR-B waited for.

    /// "Leg 2 of 4" is drawn and spoken for a trip of more than one leg; a one-leg trip and a bad index draw nothing.
    @Test func theLegPositionIsDrawnAndSpoken() throws {
        var drawn = 0
        for (f, mm) in all {
            guard let h = TripScreenModel.make(mm).header else { continue }
            let field = TripFields.header(h).first { $0.name == .legs }
            if h.legCount > 1 {
                let words = "Leg \(h.legIndex + 1) of \(h.legCount)"
                #expect(field?.text == words, "\(f.rawValue)")
                #expect(TripScreenModel.make(mm).spoken(.tripHeader, now: TripFixtures.referenceNow).contains(words), "\(f.rawValue)")
                drawn += 1
            } else {
                #expect(field == nil, "\(f.rawValue): a one-leg trip has no position to give")
            }
        }
        #expect(drawn > 0)
        let one = try #require(TripScreenModel.make(TripFixtures.make(.alightUnknown)).header)
        #expect(one.legCount == 1 && one.legPosition == nil)
        let commute = try #require(TripScreenModel.make(TripFixtures.make(.onBoard)).header)
        func header(index: Int, count: Int) -> TripHeaderModel {
            TripHeaderModel(from: commute.from, to: commute.to, towards: commute.towards, mode: commute.mode, lineID: commute.lineID,
                            line: commute.line, direction: commute.direction, legIndex: index, legCount: count)
        }
        #expect(header(index: -1, count: 4).legPosition == nil && header(index: 4, count: 4).legPosition == nil)
        #expect(header(index: 0, count: 0).legPosition == nil && header(index: 3, count: 4).legPosition?.text() == "Leg 4 of 4")
    }

    /// Every stop with a known state says it in words (its copy key), drawn (Wireframe, Chassis) and spoken.
    @Test func everyStopStatusIsDrawnAndSpokenInWords() {
        var seen = Set<StopStatus>()
        for (f, m) in all {
            for (i, r) in TripScreenModel.make(m).progress.enumerated() {
                let station = TripFields.row(r, index: i).first { $0.name == .station }
                guard let key = r.status.copyKey else {
                    #expect(station?.text == r.name.value, "\(f.rawValue): an unknown state draws the name alone")
                    continue
                }
                seen.insert(r.status)
                let words = Phrase(key, text: ["stop": r.name.value])
                #expect(station?.text == words.text() && words.text().contains(r.name.value), "\(f.rawValue)")
                #expect(TripChassisParts.station(r) == words.text(), "\(f.rawValue): Chassis")
                #expect(r.spoken(now: Date()).hasPrefix(words.text(.spoken)), "\(f.rawValue): \(r.spoken(now: Date()))")
            }
        }
        #expect(seen.isSuperset(of: [.passed, .next, .upcoming]), "fixtures exercise the states: \(seen)")
        // The states no fixture reaches yet, on a built row.
        let r = TripScreenModel.make(TripFixtures.make(.onBoard)).progress[1]
        for status in StopStatus.allCases {
            let row = TripProgressRowModel(id: r.id, name: r.name, time: r.time, status: status, isBoarding: false, isAlighting: false, honesty: nil)
            if let key = status.copyKey {
                let words = Phrase(key, text: ["stop": r.name.value])
                #expect(TripFields.row(row, index: 1).first { $0.name == .station }?.text == words.text(), "\(status)")
                #expect(row.spoken(now: Date()).hasPrefix(words.text(.spoken)) && !words.text().contains("{"), "\(status)")
            } else {
                #expect(row.statusLine == nil && row.spoken(now: Date()).hasPrefix(r.name.value), "\(status)")
            }
        }
    }

    /// A blank stop name never becomes ", passed".
    @Test func aBlankStopNameHasNoStatusLine() throws {
        let r = try #require(TripScreenModel.make(TripFixtures.make(.onBoard)).progress.first)
        let blank = TripProgressRowModel(id: r.id, name: Sourced(" ", source: r.name.source, asOf: r.name.asOf), time: r.time,
                                         status: .passed, isBoarding: false, isAlighting: false, honesty: nil)
        #expect(blank.statusLine == nil && TripChassisParts.station(blank) == nil)
        #expect(!TripFields.row(blank, index: 0).contains { $0.name == .station })
    }

    /// "You board here" / "You get off here": drawn on their rows and spoken.
    /// Uses the .boarding fixture (pre-boarding phase): J6 suppresses the boarding marker once on board.
    @Test func theBoardingAndAlightingMarkersAreWords() throws {
        let s = TripScreenModel.make(TripFixtures.make(.boarding))
        let first = try #require(s.progress.first), last = try #require(s.progress.last)
        #expect(TripFields.row(first, index: 0).first { $0.name == .boarding }?.text == "You board here")
        #expect(TripFields.row(last, index: s.progress.count - 1).first { $0.name == .alighting }?.text == "You get off here")
        #expect(first.spoken(now: Date()).contains(Phrase(.tripMarkerBoard).text(.spoken)))
        #expect(last.spoken(now: Date()).contains(Phrase(.tripMarkerAlight).text(.spoken)))
        let middle = s.progress[1]
        #expect(middle.markers.isEmpty && !TripFields.row(middle, index: 1).contains { $0.name == .boarding || $0.name == .alighting })
    }

    @Test func progressRowsAreNumberedFromOne() throws {
        let s = TripScreenModel.make(TripFixtures.make(.boarding))
        #expect(s.progress.count == 7)
        for (i, r) in s.progress.enumerated() {
            #expect(TripFields.row(r, index: i).first { $0.name == .callingPoint }?.text == String(i + 1))
        }
        let boarding = try #require(s.progress.first)
        #expect(TripFields.row(boarding, index: 0).contains { $0.name == .boarding })
        let alighting = try #require(s.progress.last)
        #expect(TripFields.row(alighting, index: 6).contains { $0.name == .alighting })
    }

    @Test func aTripWithoutAnAlightingStopDrawsTowardsNotTo() throws {
        let s = TripScreenModel.make(TripFixtures.make(.alightUnknown))
        let fields = TripFields.header(try #require(s.header))
        #expect(!fields.contains { $0.name == .to } && fields.first { $0.name == .towards }?.text == "North Greenwich")
        #expect(!s.progress.contains { TripFields.row($0, index: 0).contains { $0.name == .alighting } })
        #expect(s.eta == nil)
    }

    @Test func everyActionTitleAndIntentIsDrawnOrSent() {
        for (f, m) in all {
            for a in TripScreenModel.make(m).now.actions {
                #expect(!a.title.text().isEmpty && !a.title.text(.spoken).isEmpty, "\(f.rawValue) \(a)")
                guard case .trip = a.intent else { Issue.record("\(f.rawValue): \(a) does not send a trip intent"); continue }
            }
        }
    }
}
