@testable import Presentation
@testable import Application
@testable import Domain
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing
@testable import ThemeWireframe

// F4 field presence (S3 follow-up A2, Change 74). Theme Lab's export counts
// slots drawn, not fields, so the go/no-go review found Wireframe dropping
// "Replacement bus" on a row that also says "Starts here". Here every field a
// fixture row carries must be drawn by Wireframe, the reference theme.

@Suite("Field presence (F4)")
@MainActor
struct FieldPresenceTests {
    /// Each `BoardRowModel` property and the Wireframe field that draws it.
    /// Fixed here, not taken from the code under test.
    static let drawnAs: [String: SlotField] = [
        "line": .line, "lineShort": .lineShort, "scheduled": .scheduled, "expected": .expected,
        "destination": .destination, "vias": .via, "origin": .origin,
        "platform": .platform, "platformChange": .platform, "status": .status, "reason": .reason,
        "uncertainty": .uncertainty, "coaches": .coaches, "terminus": .terminus,
        "replacementBus": .replacementBus, "currentLocation": .position,
    ]
    /// The direction is two fields: the sign word (regular) and the worked-out heading (italic, with its arrow).
    static let directionFields: [SlotField] = [.sign, .heading]

    /// Properties that are not a row field of their own, and why.
    static let notARowField: [String: String] = [
        "routeMark": "how the row is drawn (bold or grey), not words of its own",
        "id": "identity", "serviceId": "identity", "vehicleId": "identity",
        "mode": "the mode glyph (ADR-027)", "pointKind": "drawn through platform (\"Stop M\" / \"Platform 3\")", "isCancelled": "drawn through status", "isDelayed": "drawn through status",
        "callingPoints": "its own slot, callingPoints",
        "alsoLines": "matching only: the row is found by the other line's chip (R32), not drawn",
        "lastExpected": "drawn through status (\"Delayed · last expected 08:09\", R22)",
        "dataAsOf": "the data's age: drives the board header's age and \"Due, checking\" (R43), not a row field",
        "scrollKey": "identity: what a refresh holds the rider's place by (Change 263), not drawn",
        "clockOffset": "R241: the broker-phone clock offset the countdown reads on, not drawn",
        "clockUnknown": "R241: the clock could not be trusted, drawn through the countdown's dash, not a field",
        "signageTowards": "Change 353 (J10): used to build PlatformViewModel.towards, not drawn on the board row itself",
    ]

    /// Fields no Theme Lab fixture carries yet, and why. Must match exactly.
    static let notInFixtures: [SlotField: String] = [
        .position: "TfL only (\"Approaching Charlton\"); Theme Lab has no TfL board fixture yet",
        .sign: "tube and tram sign words and bus stop flags are TfL only; Theme Lab has no TfL board fixture yet (BoardDirectionDrawingTests draws them)",
    ]

    /// Every fixture row on both tabs that list trains.
    static func rows() -> [(String, BoardRowModel)] {
        LabFixture.allCases.flatMap { f in
            [BoardTab.departures, .arrivals].flatMap { tab in
                LabData.model(f, now: Date(), tab: tab).rows.map { ("\(f.rawValue)/\(tab)/\($0.id)", $0) }
            }
        }
    }

    /// The fields a row carries a value for: a set optional, a non-empty list,
    /// or any other value.
    static func carried(_ row: BoardRowModel) -> Set<SlotField> {
        var out = Set(Mirror(reflecting: row).children.compactMap { child -> SlotField? in
            guard let label = child.label, let field = drawnAs[label] else { return nil }
            let value = Mirror(reflecting: child.value)
            let empty = (value.displayStyle == .optional || value.displayStyle == .collection) && value.children.isEmpty
            return empty ? nil : field
        })
        if row.direction?.sign != nil { out.insert(.sign) }
        if row.direction?.heading != nil { out.insert(.heading) }
        return out
    }

    /// The words each carried property must show, from the model (a
    /// field drawn under the right name but with another value fails).
    static func words(_ row: BoardRowModel) -> [(SlotField, String)] {
        Mirror(reflecting: row).children.flatMap { child -> [(SlotField, String)] in
            guard let label = child.label, let field = drawnAs[label] else { return [] }
            let unwrapped: Any? = Mirror(reflecting: child.value).displayStyle == .optional
                ? Mirror(reflecting: child.value).children.first?.value : child.value
            let texts: [String] = switch unwrapped {
            case let p as Phrase: [p.text()]
            case let v as Sourced<String>: [v.value]
            case let t as Sourced<Date>: [BoardFormat.clock(t.value)]
            case let list as [Sourced<String>]: list.map(\.value)
            case nil: []
            default: ["unhandled \(label)"]
            }
            return texts.map { (field, $0) }
        } + [row.direction?.sign.map { (SlotField.sign, $0.text()) }, row.direction?.heading.map { (SlotField.heading, $0.text()) }].compactMap { $0 }
    }

    /// The fields Wireframe draws with words (the countdown always ticks).
    static func drawn(_ row: BoardRowModel) -> Set<SlotField> {
        Set(RowField.all(row).compactMap { f in
            if case .text(let s) = f.value, s.isEmpty { return nil }
            return f.name
        })
    }

    /// A property added to the row model must be given a field here (and
    /// drawn by Wireframe), or a reason it is not one.
    @Test func everyRowPropertyIsClassified() throws {
        let row = try #require(Self.rows().first?.1)
        let labels = Set(Mirror(reflecting: row).children.compactMap(\.label))
        let classified = Set(Self.drawnAs.keys).union(Self.notARowField.keys).union(["direction"])
        #expect(labels.subtracting(classified).isEmpty, "not classified: \(labels.subtracting(classified).sorted())")
        #expect(classified.subtracting(labels).isEmpty, "no such property: \(classified.subtracting(labels).sorted())")
    }

    @Test func wireframeDrawsEveryFieldARowCarries() {
        let rows = Self.rows()
        #expect(rows.count > 10)
        for (name, row) in rows {
            let missing = Self.carried(row).subtracting(Self.drawn(row))
            #expect(missing.isEmpty, "\(name): Wireframe drops \(missing.map(\.rawValue).sorted())")
        }
    }

    /// Each carried value appears, in words, under its own field.
    @Test func wireframeDrawsEveryValueUnderItsField() {
        for (name, row) in Self.rows() {
            let drawn = RowField.all(row)
            for (field, text) in Self.words(row) {
                let found = drawn.contains { f in
                    if f.name == field, case .text(let s) = f.value { return s.contains(text) }
                    return false
                }
                #expect(found, "\(name): \(field.rawValue) should show \"\(text)\"")
            }
        }
    }

    /// Fields no fixture row carries are not checked at all, so the fixtures
    /// must keep carrying every field (a fixture change cannot quietly drop one).
    @Test func fixturesExerciseEveryField() {
        let exercised = Self.rows().reduce(into: Set<SlotField>()) { $0.formUnion(Self.carried($1.1)) }
        let unexercised = Set(Self.drawnAs.values).union(Self.directionFields).subtracting(exercised)
        #expect(unexercised == Set(Self.notInFixtures.keys), "no fixture row carries: \(unexercised.map(\.rawValue).sorted())")
    }

    /// A worked-out heading is drawn italic with the arrow of its own compass point; a sign word never gets one.
    @Test func wireframeDrawsTheHeadingItalicWithItsArrow() {
        for (name, row) in Self.rows() {
            let fields = RowField.all(row)
            let heading = fields.first { $0.name == .heading }
            #expect(heading?.italic ?? true, "\(name): the heading is not italic")
            #expect(heading?.arrow?.point == row.direction?.headingPoint, "\(name): the arrow is not the heading's")
            #expect(fields.filter { $0.name != .heading }.allSatisfy { $0.arrow == nil && !$0.italic }, "\(name): an arrow off the heading")
        }
    }

    /// The defect the review found: Hayes (Kent), F05, starts here and is a
    /// replacement bus; both must show.
    @Test func replacementBusThatStartsHereShowsBoth() throws {
        let row = try #require(Self.rows().first { $0.1.replacementBus != nil && $0.1.terminus != nil }?.1)
        #expect(Self.drawn(row).isSuperset(of: [.terminus, .replacementBus]))
    }

    /// The check itself must see a dropped field: a row with every optional
    /// set carries all of them.
    @Test func carriedSeesOptionalFields() throws {
        let row = try #require(Self.rows().first { $0.1.replacementBus != nil }?.1)
        #expect(Self.carried(row).contains(.replacementBus))
        #expect(Self.carried(row).contains(.line))
    }
}
