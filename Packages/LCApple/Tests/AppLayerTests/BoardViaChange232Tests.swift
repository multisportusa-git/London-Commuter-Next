@testable import Presentation
@testable import Application
@testable import Domain
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing

// Change 232 (R400): a tube row's branch ("via Bank", "via Charing Cross") is drawn. The broker sends `via` on every tube row it can
// (TfL's "towards", R253: the Northern line's two branches share every destination name); the board model read only a rail row's
// destinations[].via, so Kennington's Northern rows never said which branch. The row-level `via` is the tube fallback, worded by Copy.

private let kenningtonHighBarnet = #"""
{"line":"Northern","mode":"tube","platform":"Northbound - Platform 1","direction":"Northbound","destination":"High Barnet Underground Station",
 "expectedAt":"2026-10-12T07:03:00Z","scheduledAt":"2026-10-12T07:03:00Z","secondsToArrive":180,"vehicleId":"211","via":"Bank",
 "directionLabel":{"sign":"Northbound","heading":null,"headingBasis":null,"bearingDeg":null}}
"""#
private let kenningtonEdgware = #"""
{"line":"Northern","mode":"tube","platform":"Northbound - Platform 1","direction":"Northbound","destination":"Edgware Underground Station",
 "expectedAt":"2026-10-12T07:05:00Z","scheduledAt":"2026-10-12T07:05:00Z","secondsToArrive":300,"vehicleId":"212","via":"Charing Cross",
 "directionLabel":{"sign":"Northbound","heading":null,"headingBasis":null,"bearingDeg":null}}
"""#
private let kenningtonNoBranch = #"""
{"line":"Northern","mode":"tube","platform":"Northbound - Platform 1","direction":"Northbound","destination":"Morden Underground Station",
 "expectedAt":"2026-10-12T07:07:00Z","scheduledAt":"2026-10-12T07:07:00Z","secondsToArrive":420,"vehicleId":"213",
 "directionLabel":{"sign":"Northbound","heading":null,"headingBasis":null,"bearingDeg":null}}
"""#
private let kenningtonBlankVia = #"""
{"line":"Northern","mode":"tube","platform":"Northbound - Platform 1","direction":"Northbound","destination":"Edgware Underground Station",
 "expectedAt":"2026-10-12T07:09:00Z","scheduledAt":"2026-10-12T07:09:00Z","secondsToArrive":540,"vehicleId":"214","via":"  ",
 "directionLabel":{"sign":"Northbound","heading":null,"headingBasis":null,"bearingDeg":null}}
"""#
private let kenningtonWrongType = #"""
{"line":"Northern","mode":"tube","platform":"Northbound - Platform 1","direction":"Northbound","destination":"Edgware Underground Station",
 "expectedAt":"2026-10-12T07:11:00Z","scheduledAt":"2026-10-12T07:11:00Z","secondsToArrive":660,"vehicleId":"215","via":42,
 "directionLabel":{"sign":"Northbound","heading":null,"headingBasis":null,"bearingDeg":null}}
"""#

private let railAndRowVia = #"""
{"line":"Northern","mode":"tube","platform":"1","direction":"Northbound","destination":"Edgware","destinations":[{"name":"Edgware","via":"via Gravesend"}],
 "expectedAt":"2026-10-12T07:13:00Z","scheduledAt":"2026-10-12T07:13:00Z","secondsToArrive":780,"vehicleId":"216","via":"Bank",
 "directionLabel":{"sign":"Northbound","heading":null,"headingBasis":null,"bearingDeg":null}}
"""#
private let dashVia = #"""
{"line":"Northern","mode":"tube","platform":"1","direction":"Northbound","destination":"Edgware",
 "expectedAt":"2026-10-12T07:15:00Z","scheduledAt":"2026-10-12T07:15:00Z","secondsToArrive":900,"vehicleId":"217","via":"-",
 "directionLabel":{"sign":"Northbound","heading":null,"headingBasis":null,"bearingDeg":null}}
"""#

@Suite("Change 232 (R400): a tube row's branch is on the board")
struct BoardViaChange232Tests {
    @Test func aTubeRowSaysWhichBranch() throws {
        let m = try busBoard([kenningtonHighBarnet, kenningtonEdgware, kenningtonNoBranch].joined(separator: ","))
        func vias(_ vehicle: String) -> [String]? { m.rows.first { $0.vehicleId == vehicle }?.vias.map(\.value) }
        #expect(vias("211") == ["via Bank"])
        #expect(vias("212") == ["via Charing Cross"])
        // TfL names no branch: nothing is drawn (never a guess).
        #expect(vias("213") == [])
    }

    /// A blank branch, or one of the wrong type, draws nothing and the row is still a row.
    @Test func aBlankOrMalformedBranchIsNothing() throws {
        let m = try busBoard([kenningtonBlankVia, kenningtonWrongType].joined(separator: ","))
        #expect(m.rows.count == 2 && m.rows.allSatisfy { $0.vias.isEmpty })
    }

    /// A destination's own via (the Darwin wording) wins over a row-level one (never two "via"s), and a placeholder "-" is nothing.
    @Test func theDestinationsViaWinsAndAPlaceholderIsNothing() throws {
        let m = try busBoard([railAndRowVia, dashVia].joined(separator: ","))
        func vias(_ vehicle: String) -> [String]? { m.rows.first { $0.vehicleId == vehicle }?.vias.map(\.value) }
        #expect(vias("216") == ["via Gravesend"])
        #expect(vias("217") == [])
    }

    /// A rail row keeps its own `via` from destinations (the Darwin wording), unchanged by the fallback.
    @Test func aRailRowKeepsItsOwnVia() throws {
        let m = model(.loaded(data(try goldenBoard("board-rail"))))
        let divided = try #require(m.rows.first { $0.serviceId == "202610127100002" })
        #expect(divided.vias.map(\.value) == ["via Gravesend"])
    }

    /// The branch is words from Copy (full, short and spoken), so the screens print it as it is.
    @Test func theBranchWordsAreCopy() {
        let p = Phrase(.boardViaBranch, text: ["place": "Bank"])
        #expect(p.text() == "via Bank" && p.text(.short) == "via Bank" && p.text(.spoken) == "via Bank")
    }
}
