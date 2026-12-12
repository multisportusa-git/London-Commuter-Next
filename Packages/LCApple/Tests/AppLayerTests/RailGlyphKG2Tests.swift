@testable import TestSupport
@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
import Foundation
import Testing

// KG2 (JB 21 Oct, KG decisions page): the rail glyphs of the Stations list and map.
//  - D, only in the muted looks (Theme colours, High Contrast: line colours dropped, every plate the same black frame): a place
//    served by two or more of Elizabeth / Overground / National Rail shows ONE rail plate carrying their letters (E O R); a place
//    with one keeps its plain plate with no letter.
//  - Standard: NO letters, ever (JB: "NO LETTERS UNDER STANDARD").
//  - Line colours (FINDING-KG-LINE-COLOUR): each Underground line draws its own colour in Standard (District green, not Tube red),
//    so the model carries the line names to the glyphs; one tube plate per line, at most three.

@Suite("KG2: rail glyph plan and line names", .endsAHang)
@MainActor
struct RailGlyphKG2Tests {
    private typealias Plan = NearMeGlyphPlan
    private func plate(_ g: StationGlyph, _ line: String? = nil, _ letters: String? = nil) -> NearMeGlyphPlate {
        NearMeGlyphPlate(glyph: g, lineName: line, letters: letters)
    }
    private let thin = "\u{2009}"

    // MARK: D in the muted looks

    @Test func threeRailServicesMutedBecomeOnePlateWithEOR() {
        let plates = Plan.plates(glyphs: [.elizabethLine, .overground, .nationalRail], tubeLines: [], muted: true)
        #expect(plates == [plate(.elizabethLine, nil, "E\(thin)O\(thin)R")])
    }

    @Test func twoRailServicesMutedBecomeOnePlateWithTheirLettersAndTheRestKeepTheirPlates() {
        let plates = Plan.plates(glyphs: [.tube, .elizabethLine, .overground, .dlr], tubeLines: ["Central"], muted: true)
        #expect(plates == [plate(.tube), plate(.elizabethLine, nil, "E\(thin)O"), plate(.dlr)],
                "the merged plate stands where the first rail plate stood; tube and DLR are untouched")
    }

    @Test func aPlaceWithOneRailServiceKeepsItsPlainPlateWithNoLetterMuted() {
        #expect(Plan.plates(glyphs: [.nationalRail, .bus], tubeLines: [], muted: true) == [plate(.nationalRail), plate(.bus)])
        #expect(Plan.plates(glyphs: [.overground], tubeLines: [], muted: true) == [plate(.overground)])
    }

    @Test func mutedTubeLinesCollapseToOnePlateBecauseTheColoursAreGone() {
        #expect(Plan.plates(glyphs: [.tube], tubeLines: ["Central", "Jubilee"], muted: true) == [plate(.tube)])
    }

    // MARK: Standard: no letters, ever

    @Test func standardNeverDrawsLetters() {
        let sets: [[StationGlyph]] = [[.elizabethLine, .overground, .nationalRail], [.elizabethLine, .nationalRail], [.tube, .elizabethLine, .overground],
                                      [.nationalRail], [.bus], [.neutral]]
        for glyphs in sets {
            let plates = Plan.plates(glyphs: glyphs, tubeLines: ["District"], muted: false)
            #expect(plates.allSatisfy { $0.letters == nil }, "\(glyphs): Standard drew letters")
            #expect(plates.map(\.glyph).filter { $0 != .tube } == glyphs.filter { $0 != .tube }, "\(glyphs): Standard merged plates")
        }
    }

    // MARK: Underground line colours

    @Test func eachUndergroundLineGetsItsOwnPlateInStandard() {
        #expect(Plan.plates(glyphs: [.tube], tubeLines: ["District"], muted: false) == [plate(.tube, "District")])
        #expect(Plan.plates(glyphs: [.tube, .elizabethLine], tubeLines: ["Central", "Jubilee"], muted: false)
                == [plate(.tube, "Central"), plate(.tube, "Jubilee"), plate(.elizabethLine)])
    }

    @Test func aHubWithManyLinesDrawsAtMostThreeTubePlates() {
        let plates = Plan.plates(glyphs: [.tube], tubeLines: ["Central", "Northern", "Waterloo & City", "Circle"], muted: false)
        #expect(plates.count == 3)
        #expect(plates.map(\.lineName) == ["Central", "Northern", "Waterloo & City"])
    }

    @Test func aTubeStationWithNoKnownLineKeepsOnePlateInTheModeColour() {
        #expect(Plan.plates(glyphs: [.tube], tubeLines: [], muted: false) == [plate(.tube)])
    }

    // MARK: the model carries the lines

    @Test func undergroundLinesAreTheOfficialTubeNamesInTheStationsOrder() {
        #expect(StationGlyph.undergroundLines(in: ["District", "Elizabeth line", "Overground"]) == ["District"])
        #expect(StationGlyph.undergroundLines(in: ["Jubilee", "Central", "DLR", "National Rail"]) == ["Jubilee", "Central"])
        #expect(StationGlyph.undergroundLines(in: ["Hammersmith & City", "Waterloo & City", "Metropolitan"])
                == ["Hammersmith & City", "Waterloo & City", "Metropolitan"])
        #expect(StationGlyph.undergroundLines(in: ["486", "180", "Southeastern"]) == [])
        #expect(StationGlyph.undergroundLines(in: nil) == [])
        #expect(StationGlyph.undergroundLines(in: []) == [])
    }

    private func loaded(_ stations: [Station]) async -> NearMeStore {
        let provider = NearMeProvider()
        provider.handler = { _ in .success(stations) }
        let find = FindBoardStore(provider: provider, favourites: [], search: nil, deadlines: ImmediateDeadlines(), now: { Date() })
        let cache = NearbyCacheStore(defaults: UserDefaults(suiteName: "kg2.\(UUID().uuidString)")!)
        let s = NearMeStore(provider: provider, find: find, cache: cache, settings: .init(radiusM: 1500, includeBus: false, stationTypes: "rail"),
                            timing: NearMeStoreTests.timing, deadlines: NearMeStoreTests.deadlines(), now: { Date(timeIntervalSince1970: 1_791_000_000) })
        s.updateLocation(.fix(NearMeStoreTests.here))
        await waitForLookup(s)
        return s
    }

    @Test func theListRowAndTheMarkerOfWhitechapelCarryDistrictAlone() async {
        var whitechapel = NearMeStoreTests.st("ZLW", "Whitechapel", d: 50, modes: ["tube", "elizabeth-line", "overground"])
        whitechapel.lines = ["District", "Elizabeth line", "Overground"]
        let store = await loaded([whitechapel])
        var inputs = NearMeModelBuilder.Inputs(now: Date(), gazetteer: StationGazetteer.bundled)
        inputs.now = Date(timeIntervalSince1970: 1_791_000_000)
        let model = NearMeModelBuilder.build(store, inputs)
        let row = model.sections.flatMap(\.rows).first { $0.id == "ZLW" }
        #expect(row?.tubeLines == ["District"])
        #expect(model.markers.first { $0.id == "ZLW" }?.tubeLines == ["District"])
    }

    @Test func aStationWithoutLineNamesCarriesNoTubeLines() async {
        let charlton = NearMeStoreTests.st("CTN", "Charlton", d: 50, modes: ["national-rail"])
        let store = await loaded([charlton])
        var inputs = NearMeModelBuilder.Inputs(now: Date(), gazetteer: StationGazetteer.bundled)
        inputs.now = Date(timeIntervalSince1970: 1_791_000_000)
        let model = NearMeModelBuilder.build(store, inputs)
        #expect(model.sections.flatMap(\.rows).first { $0.id == "CTN" }?.tubeLines == [])
    }

    // MARK: review of #441 (REVIEW-441)

    /// P1-2: the letters are worked out on every rail service, then the plates are capped (Liverpool Street lost its R).
    @Test func liverpoolStreetMutedIsTubeAndOneRailPlateWithAllThreeLetters() {
        let plates = Plan.plates(glyphs: [.tube, .elizabethLine, .overground, .nationalRail], tubeLines: ["Central", "Circle"], muted: true)
        #expect(plates == [plate(.tube), plate(.elizabethLine, nil, "E\(thin)O\(thin)R")])
    }

    @Test func stratfordMutedKeepsDLRAndTheFullLettersWithinThreePlates() {
        let plates = Plan.plates(glyphs: [.tube, .dlr, .elizabethLine, .overground, .nationalRail], tubeLines: ["Central"], muted: true)
        #expect(plates == [plate(.tube), plate(.dlr), plate(.elizabethLine, nil, "E\(thin)O\(thin)R")])
    }

    @Test func theFullClusterKeepsEveryModeAndTheCappedOneKeepsThree() {
        let big = NearMeStoreTests.st("B", "Big", d: 10, modes: ["tube", "dlr", "overground", "elizabeth-line", "national-rail"])
        #expect(StationGlyph.fullCluster(for: big).count == 5)
        #expect(StationGlyph.cluster(for: big).count == 3)
    }

    @Test func standardKeepsTodaysThreeGlyphsWhenGivenTheFullSet() {
        let plates = Plan.plates(glyphs: [.tube, .dlr, .elizabethLine, .overground, .nationalRail], tubeLines: [], muted: false)
        #expect(plates.map(\.glyph) == [.tube, .dlr, .elizabethLine])
    }

    /// P2-2: Standard never draws more than four plates (tube lines make room for the other modes).
    @Test func standardNeverDrawsMoreThanFourPlates() {
        let plates = Plan.plates(glyphs: [.tube, .elizabethLine, .overground], tubeLines: ["Central", "Northern", "Victoria"], muted: false)
        #expect(plates.count == 4)
        #expect(plates.filter { $0.glyph == .tube }.map(\.lineName) == ["Central", "Northern"])
        let sets: [[StationGlyph]] = [[.tube], [.tube, .dlr], [.tube, .dlr, .nationalRail], [.tube, .elizabethLine, .overground]]
        for glyphs in sets {
            #expect(Plan.plates(glyphs: glyphs, tubeLines: ["A", "B", "C"], muted: false).count <= 4, "\(glyphs)")
        }
    }

    /// P3-1: names are matched trimmed, lower-cased and hyphen-tolerant, answered in the official spelling, duplicates dropped.
    @Test func undergroundLinesAreNormalisedAndDeduplicated() {
        #expect(StationGlyph.undergroundLines(in: [" district ", "Hammersmith-City", "District", "waterloo & city", "WATERLOO-CITY"])
                == ["District", "Hammersmith & City", "Waterloo & City"])
    }

    /// P3-3: a sighted rider sees the District plate, VoiceOver names it too.
    @Test func aMarkerReadsItsUndergroundLineNames() {
        let marker = NearMeMarker(id: "ZLW", name: Sourced("Whitechapel", source: .liveTfL, asOf: Date()),
                                  coordinate: NearMeCoordinate(latitude: 51.5, longitude: -0.06), glyphs: [.tube, .elizabethLine],
                                  walkMinutes: 4, isSelected: false, isBusStop: false, labelPriority: 1,
                                  tubeLines: ["District", "Hammersmith & City"])
        #expect(marker.accessibilityLabel.contains("District, Hammersmith & City"))
    }

    /// P1-1: the broker sends no line names for a station (only bus routes), so the app fills them from its bundled gazetteer.
    @Test func aBrokerShapedWhitechapelGetsItsLinesOnTheRowTheMarkerAndTheCard() async {
        let whitechapel = NearMeStoreTests.st("940GZZLUWPL", "Whitechapel", d: 50, modes: ["tube", "overground", "elizabeth-line"])
        #expect(whitechapel.lines == nil)
        let store = await loaded([whitechapel])
        var inputs = NearMeModelBuilder.Inputs(now: Date(), gazetteer: StationGazetteer.bundled)
        inputs.now = Date(timeIntervalSince1970: 1_791_000_000)
        let model = NearMeModelBuilder.build(store, inputs)
        let want = ["District", "Hammersmith & City"]
        #expect(model.sections.flatMap(\.rows).first { $0.id == "940GZZLUWPL" }?.tubeLines == want)
        #expect(model.markers.first { $0.id == "940GZZLUWPL" }?.tubeLines == want)
        #expect(model.card?.tubeLines == want)
    }

    @Test func aHubIdAndAStationOutsideTheGazetteerBothResolveSafely() async {
        let hub = NearMeStoreTests.st("HUBZWL", "Whitechapel", d: 50, modes: ["tube"])
        let nowhere = NearMeStoreTests.st("940GZZLUNOWHERE", "Nowhere", d: 80, modes: ["tube"])
        let store = await loaded([hub, nowhere])
        var inputs = NearMeModelBuilder.Inputs(now: Date(), gazetteer: StationGazetteer.bundled)
        inputs.now = Date(timeIntervalSince1970: 1_791_000_000)
        let rows = NearMeModelBuilder.build(store, inputs).sections.flatMap(\.rows)
        #expect(rows.first { $0.id == "HUBZWL" }?.tubeLines == ["District", "Hammersmith & City"])
        #expect(rows.first { $0.id == "940GZZLUNOWHERE" }?.tubeLines == [])
    }
}
