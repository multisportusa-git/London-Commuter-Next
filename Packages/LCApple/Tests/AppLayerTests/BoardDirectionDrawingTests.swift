@testable import Presentation
@testable import Application
@testable import Domain
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import Testing
@testable import ThemeWireframe

// The board's direction label and stop wording, failure mode by failure mode (CLAUDE.md robustness: every failure mode
// has its test). JB's rules (14 Oct): the sign word as TfL or the sign prints it, regular and first; what the app works
// out as an italic bound abbreviation ("NB") followed by one arrow (`location.north.fill`) turned to the heading; the
// arrow is not read by VoiceOver; nothing is drawn when nothing true can be said.

@Suite("Board direction: the wire, read safely")
struct BoardDirectionWireTests {
    private func label(_ json: String?, direction: String? = nil, estimate: String? = nil) throws -> DirectionLabel? {
        let wire = try json.map { try JSONDecoder().decode(BoardDirectionLabelWire.self, from: Data($0.utf8)) }
        return DirectionLabel.board(direction: direction, estimate: estimate, label: wire)
    }

    @Test func noDataGivesNoDirection() throws {
        #expect(try label(nil) == nil)
        #expect(try label(#"{"sign":null,"heading":null,"headingBasis":null,"bearingDeg":null}"#) == nil)
        #expect(try label("{}") == nil)
    }

    @Test func tripDirectionsAndPlaceholdersAreNeverASignWord() throws {
        for word in ["inbound", "outbound", "Outbound", "null", "", "  ", "undefined", "Platform 2", "towards Stratford"] {
            #expect(try label(nil, direction: word) == nil, "\(word) shown as a sign")
            #expect(try label(#"{"sign":"\#(word)"}"#) == nil, "\(word) shown as a sign")
            #expect(SignWord.clean(word) == nil)
        }
    }

    @Test func officialSignWordsAreKeptAsPrinted() {
        for word in ["Northbound", "Eastbound", "Inner Rail", "Outer Rail", "Clockwise", "Anti-Clockwise", "north-eastbound"] {
            #expect(SignWord.clean(" \(word) ") == word)
        }
        #expect(SignWord.compassPoint("Inner Rail") == nil && SignWord.compassPoint("Westbound") == .w)
    }

    @Test func aHeadingThatIsNotAPointIsNoHeading() throws {
        for h in ["unknown", "Q", "", "null", "north", "NNE"] {
            #expect(try label(#"{"heading":"\#(h)"}"#) == nil, "\(h) became a heading")
        }
        #expect(try label(#"{"heading":"nw"}"#)?.heading == .nw, "the broker's case does not matter")
    }

    /// A bearing that is not a bearing gives no heading (JSON cannot carry NaN; the Swift entry point can).
    @Test func aBearingOutOfRangeOrNotANumberGivesNoHeading() throws {
        for b in ["-5", "361", "1e308", "\"90\"", "null"] {
            #expect(try label(#"{"bearingDeg":\#(b)}"#) == nil, "bearing \(b) became a heading")
        }
        for b in [Double.nan, .infinity, -.infinity] {
            #expect(DirectionLabel.board(direction: nil, estimate: nil, label: BoardDirectionLabelWire(bearingDeg: b)) == nil)
        }
        #expect(try label(#"{"bearingDeg":95}"#)?.heading == .e, "a real bearing alone is enough")
    }

    /// Identical or near stops: the broker sends no heading (Heading8 refuses points within 150 m, raildata
    /// TestHeading8), so the row says nothing rather than a direction from noise.
    @Test func noHeadingFromTheBrokerMeansNoneIsMadeUp() throws {
        let row = try #require(try busBoard(nadine486
            .replacingOccurrences(of: #""heading":"NW""#, with: #""heading":null"#)
            .replacingOccurrences(of: #""bearingDeg":312"#, with: #""bearingDeg":null"#)
            .replacingOccurrences(of: #""towards":"Charlton""#, with: #""towards":null"#)).rows.first)
        #expect(row.direction == nil)
    }

    @Test func aHeadingThatRepeatsTheSignIsNotDrawnTwice() throws {
        let l = try #require(try label(#"{"sign":"Eastbound","heading":"E","headingBasis":"destination","bearingDeg":88}"#))
        #expect(l.sign == "Eastbound" && !l.showsComputedHeading)
        let d = TripDirectionModel(l)
        #expect(d.heading == nil && d.headingPoint == nil, "no arrow for a sign word alone")
    }

    @Test func theLabelWinsOverTheOlderFieldsAndTheEstimateIsOnlyAFallback() throws {
        // A Change 105 broker sends both: its 8-point heading is used, not the older 4-point estimate.
        #expect(try label(#"{"heading":"SE"}"#, estimate: "Eastbound")?.heading == .se)
        // An older broker: the estimate is a worked-out heading.
        #expect(try label(nil, estimate: "Northbound")?.heading == .n)
        #expect(try label(nil, estimate: "inbound") == nil)
    }

    @Test func aDirectionLabelOfTheWrongTypeLeavesTheRowReadable() throws {
        let m = try busBoard(nadine486.replacingOccurrences(
            of: #""directionLabel":{"sign":null,"heading":"NW","headingBasis":"destination","bearingDeg":312}"#,
            with: #""directionLabel":"NW""#))
        let row = try #require(m.rows.first)
        #expect(row.destination.value == "North Greenwich" && row.direction?.heading == nil)
    }
}

@Suite("Board direction: what the model carries")
struct BoardDirectionModelTests {
    @Test func everyPointHasItsBoundAbbreviationAndSpokenForm() {
        let expected: [CompassPoint8: (String, String)] = [
            .n: ("NB", "north"), .ne: ("NEB", "north-east"), .e: ("EB", "east"), .se: ("SEB", "south-east"),
            .s: ("SB", "south"), .sw: ("SWB", "south-west"), .w: ("WB", "west"), .nw: ("NWB", "north-west"),
        ]
        for p in CompassPoint8.allCases {
            let d = TripDirectionModel(DirectionLabel(heading: p, basis: .endpoints))
            guard let (text, spoken) = expected[p] else {
                #expect(d.heading == nil && d.headingPoint == nil, "unknown drew a heading")
                continue
            }
            #expect(d.heading?.text() == text && d.heading?.text(.short) == text)
            #expect(d.heading?.text(.spoken) == "heading \(spoken), worked out by the app")
            #expect(d.headingPoint == p)
        }
    }

    @Test func everyPointTurnsTheArrowByExactlyOneAngle() {
        var angles: [Double] = []
        for p in CompassPoint8.allCases {
            if p == .unknown { #expect(p.arrowDegrees == nil); continue }
            angles.append(p.arrowDegrees ?? -1)
        }
        #expect(angles == [0, 45, 90, 135, 180, 225, 270, 315])
        #expect(CompassPoint8.from(bearing: 0) == .n && CompassPoint8.n.arrowDegrees == 0)
        #expect(HeadingArrow.symbolName == "location.north.fill")
    }

    @Test func noArrowWithoutAComputedHeading() {
        #expect(TripDirectionModel(DirectionLabel(sign: "Westbound")).headingPoint == nil)
        #expect(TripDirectionModel(DirectionLabel(sign: "Westbound", heading: .w, basis: .signWord)).headingPoint == nil)
        #expect(TripDirectionModel(DirectionLabel()).isEmpty)
        #expect(HeadingArrow(nil).point == nil && HeadingArrow(.unknown).point?.arrowDegrees == nil)
    }

    @Test func signThenHeadingAsOneLine() {
        let d = TripDirectionModel(DirectionLabel(sign: "Eastbound", heading: .n, basis: .endpoints))
        #expect(d.text() == "Eastbound", "the sign takes precedence (JB, 14 Oct)")
        #expect(d.text(.spoken) == "Eastbound, as signed")
    }

    /// The flag's "towards" is the bus stop's sign; it is not repeated when it only says the destination.
    @Test func aStopFlagThatRepeatsTheDestinationIsNotDrawnTwice() throws {
        let same = nadine486.replacingOccurrences(of: #""towards":"Charlton""#, with: #""towards":"north greenwich""#)
        let row = try #require(try busBoard(same).rows.first)
        #expect(row.direction?.sign == nil && row.direction?.text() == "NWB")
        let r = try #require(try busBoard(nadine486).rows.first)
        // The flag is official signage: shown alone (JB, 14 Oct, "Flag only").
        #expect(r.direction?.text() == "towards Charlton" && r.direction?.headingPoint == nil)
        #expect(r.direction?.sign?.text(.spoken) == "towards Charlton, as signed")
    }

    /// Two routes at one stop head apart: the stop's view claims no one direction for both; each row keeps its own.
    @Test func aStopsViewClaimsADirectionOnlyWhenEveryRowSharesIt() throws {
        // No flag on the stop: each route's worked-out heading, and they differ.
        let mixed = try busBoard(nadine486.replacingOccurrences(of: #""towards":"Charlton""#, with: #""towards":null"#) + "," + nadine380.replacingOccurrences(of: #""towards":"Charlton""#, with: #""towards":null"#))
        let p = try #require(mixed.platformView("M"))
        #expect(p.title.text() == "Stop M" && p.direction == nil)
        #expect(p.rows.map { $0.direction?.headingPoint } == [.nw, .sw])
        let same = try busBoard(nadine486.replacingOccurrences(of: #""towards":"Charlton""#, with: #""towards":null"#) + "," + nadine486.replacingOccurrences(of: #""towards":"Charlton""#, with: #""towards":null"#).replacingOccurrences(of: "YX61DPF", with: "YX61DPG"))
        #expect(same.platformView("M")?.direction?.headingPoint == .nw)
        // The stop's flag is the same for every bus at it: the view shows it once.
        let flagged = try #require(try busBoard(nadine486 + "," + nadine380).platformView("M"))
        #expect(flagged.direction?.text() == "towards Charlton" && flagged.direction?.headingPoint == nil)
    }

    @Test func aTrainRowNeverGetsAStopFlag() throws {
        let row = try #require(try busBoard(jubileeEastbound.replacingOccurrences(of: #""vehicleId":"361""#,
                                                                               with: #""vehicleId":"361","towards":"Stratford""#)).rows.first)
        #expect(row.direction?.text() == "Eastbound")
    }
}

@Suite("Board: tabs, column and chips say stops at a bus stop")
struct BoardStopWordingTests {
    @Test func aBusStopBoard() throws {
        let m = try busBoard(nadine486 + "," + nadine380.replacingOccurrences(of: #""platform":"M""#, with: #""platform":"L""#))
        #expect(m.points == .stops)
        #expect(m.tabPhrase(.platforms).text() == "Stops" && m.tabPhrase(.departures).text() == "Departures")
        #expect(m.pointColumnPhrase.text(.short) == "Stop")
        #expect(m.filters.contains(.platform("L")) && m.filterText(.platform("L")) == "Stop L")
    }

    @Test func aStationBoard() throws {
        let m = model(.loaded(data(try goldenBoard("board-rail"))))
        #expect(m.points == .platforms)
        #expect(m.tabPhrase(.platforms).text() == "Platforms" && m.pointColumnPhrase.text(.short) == "Pl")
        #expect(m.filterText(.platform("2")) == "Platform 2" && m.filterText(.platform("2"), .short) == "Plat 2")
    }

    @Test func aHubBoard() throws {
        let m = try busBoard(jubileeEastbound + "," + nadine486)
        #expect(m.points == .platformsAndStops)
        #expect(m.tabPhrase(.platforms).text() == "Platforms & stops" && m.pointColumnPhrase.text(.short) == "Pl/St")
        #expect(m.filterText(.platform("2")) == "Platform 2" && m.filterText(.platform("M")) == "Stop M")
        let groups = m.platformGroups.map { $0.heading.text() }
        #expect(groups.count == 2 && groups[0].hasPrefix("Platform 2 · next: Stratford") && groups[1] == "Stop M · next: North Greenwich")
        #expect(m.platformGroups[1].spoken() == "Stop M, next: North Greenwich, towards Charlton, as signed")
    }
}

@Suite("Board direction: Wireframe draws sign, italic heading and arrow")
@MainActor
struct BoardDirectionDrawingTests {
    /// A flag: drawn alone, regular, no arrow. No flag and no sign: the italic heading with its arrow.
    @Test func aBusRowDrawsItsFlagAloneOrElseTheItalicHeadingWithItsArrow() throws {
        let row = try #require(try busBoard(nadine486).rows.first)
        let fields = RowField.all(row)
        let sign = try #require(fields.first { $0.name == .sign })
        guard case .text(let s) = sign.value else { Issue.record("not text"); return }
        #expect(s == "towards Charlton" && !sign.italic && sign.arrow == nil)
        #expect(!fields.contains { $0.name == .heading } && fields.allSatisfy { $0.arrow == nil })
        #expect(fields.contains { f in if case .text(let t) = f.value { f.name == .platform && t == "Stop M" } else { false } })

        let bare = try #require(try busBoard(nadine486.replacingOccurrences(of: #""towards":"Charlton""#, with: #""towards":null"#)).rows.first)
        let heading = try #require(RowField.all(bare).first { $0.name == .heading })
        guard case .text(let h) = heading.value else { Issue.record("not text"); return }
        #expect(h == "NWB" && heading.italic && heading.arrow?.point == .nw)
        #expect(!RowField.all(bare).contains { $0.name == .sign })
    }

    @Test func aSignWordAloneHasNoArrow() throws {
        let row = try #require(try busBoard(jubileeEastbound.replacingOccurrences(of: #""heading":"N""#, with: #""heading":null"#)
            .replacingOccurrences(of: #""bearingDeg":353"#, with: #""bearingDeg":null"#)).rows.first)
        let fields = RowField.all(row)
        #expect(fields.contains { $0.name == .sign } && !fields.contains { $0.name == .heading })
        #expect(fields.allSatisfy { $0.arrow == nil })
    }

    @Test func theTripScreensHeadingCarriesTheArrowToo() {
        let d = TripDirectionModel(DirectionLabel(heading: .n, basis: .endpoints))
        let fields = TripFields.direction(d).compactMap { $0 }
        #expect(fields.map(\.name) == [.heading])
        #expect(fields[0].arrow?.point == .n && fields[0].text == "NB")
        let signOnly = TripFields.direction(TripDirectionModel(DirectionLabel(sign: "Eastbound"))).compactMap { $0 }
        #expect(signOnly.map(\.name) == [.sign] && signOnly[0].arrow == nil)
    }
}
