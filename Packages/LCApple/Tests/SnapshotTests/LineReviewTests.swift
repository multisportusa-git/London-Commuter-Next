@testable import Presentation
@testable import Application
@testable import Domain
@testable import Device
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import CommuterThemes
import Foundation
import SwiftUI
import Testing
@testable import TemplateLine
import ThemeWayfinder
import ThemeWireframe

// P1 independent review follow-ups. Each test below ran first against the code as reviewed and failed.

@Suite("Line review: no colour of its own for lines (spec 11.1 rules 7-8)")
@MainActor
struct LineColourTests {
    /// Wayfinder's `info` (#2F6FC8: what the Line rail used to be) and accent (#FF6A00).
    static let info = (47, 111, 200)
    static let accent = (255, 106, 0)

    /// No line-colour source exists in the package (ADR-027 is not built), so the rail is neutral ink: no screen may
    /// draw in the theme's blue.
    @Test func noScreenDrawsInTheInfoBlue() throws {
        var screens = LineProbe.allScreens()
        screens.append(("busstop", LineProbe.boardScreen(LineProbe.busStop(now: LineProbe.now))))
        screens.append(("find-results", LineProbe.findScreen(LabData.find(now: LineProbe.now, .results))))
        screens.append(("trip-approaching", LineProbe.tripScreen(LineProbe.trip(.approaching))))
        for (name, view) in screens {
            let png = try #require(LineProbe.draw(view).png)
            #expect(LineProbe.pixels(near: Self.info, in: png) == 0, "\(name) draws in the info blue")
        }
    }

    /// Find glyphs are quiet; accent is for state (next stop, the dot, "now") only.
    @Test func findGlyphsAreNotTheAccent() throws {
        let png = try #require(LineProbe.draw(LineProbe.findScreen(LabData.find(now: LineProbe.now))).png)
        #expect(LineProbe.pixels(near: Self.accent, in: png) == 0)
    }

    @Test func theTemplateNeverReadsTheInfoToken() {
        for (file, code) in LineProbe.sourceCode() { #expect(!code.contains("colors.info"), "\(file) reads the info colour") }
    }
}

@Suite("Line review: the trip header")
@MainActor
struct LineHeaderTests {
    /// "from" is the model's word on its own line, not an arrow of the template's (the direction label has its own).
    @Test func theHeaderInventsNoArrow() {
        let all = LineProbe.sourceCode().first { $0.file == "LineTripScreen.swift" }?.code ?? ""
        #expect(!all.isEmpty && !all.contains("arrow.left") && !all.contains("arrow.right"))
    }

    @Test func theGlyphIsTheStationGlyphsSymbol() throws {
        #expect(try #require(LineProbe.trip(.onBoard).header).lineSymbol == StationGlyph.bus.symbolName)
        #expect(try #require(LineProbe.trip(.interchange).header).lineSymbol == StationGlyph.tube.symbolName)
    }
}

@Suite("Line review: slot presence is what was drawn")
@MainActor
struct LineHonestPresenceTests {
    @Test func anEtaWithNothingToSayIsNotReportedAsDrawn() {
        let base = LineProbe.trip(.onBoard)
        let rows = base.progress.map { r in
            TripProgressRowModel(id: r.id, name: r.name, time: r.time, status: r.status, isBoarding: r.isBoarding, isAlighting: false, honesty: nil)
        }
        let empty = TripETAModel(label: nil, at: nil, uncertainty: nil, stopsLeft: nil)
        let m = TripScreenModel(isActive: base.isActive, phase: base.phase, header: base.header, now: base.now, vehicle: base.vehicle,
                                progress: rows, nextStop: base.nextStop, eta: empty, freshness: base.freshness, generatedAt: base.generatedAt)
        #expect(!LineTripPlan.make(m).arrivalIsStandalone, "an arrival with no words is no node")
        for (_, theme) in LineProbe.themes {
            let d = LineProbe.draw(LineProbe.tripScreen(m), theme: theme)
            #expect(!d.slots.contains(.tripETA), "nothing drew the ETA, so it is not reported")
            #expect(d.slots.contains(.tripNextStop) && d.slots.contains(.tripProgress))
        }
    }

    @Test func callingPointsAreReportedOnlyWhenTheirTicksAreDrawn() {
        let f05 = LabData.model(.f05, now: LineProbe.now, expanded: true)
        let withCalls = LineProbe.draw(LineProbe.boardScreen(f05))
        #expect(withCalls.slots.contains(.callingPoints) && withCalls.fields.contains(.callingPoint))
        // F05-2 (Dartford) carries no calling points: the Chassis builds the slot, Line has nothing to draw.
        let none = LineProbe.board(f05, expanding: "F05-2")
        let d = LineProbe.draw(LineProbe.boardScreen(none))
        #expect(!d.slots.contains(.callingPoints), "no ticks, no slot")
    }

    @Test func theSelfReportingWrappersAreGone() {
        let all = LineProbe.sourceCode().map(\.code).joined()
        #expect(!all.contains("OptionalSlot") && !all.contains("CallsSlot"))
    }
}

@Suite("Line review: Theme Lab counts only what Line draws")
@MainActor
struct LineThemeLabHonestyTests {
    static let skin = "theme skin (not used by this template)"

    @Test func slotSkinsAreRecordedNotCounted() throws {
        let fm = FileManager.default
        let dir = try SharedThemeLabExport.commuterLineAndTraveler().dir
        let report = try JSONDecoder().decode(ThemeLabExport.Report.self, from: Data(contentsOf: dir.appendingPathComponent("template-line/completeness.json")))
        var screens = 0, drawn = 0
        for (_, fixtures) in report.results {
            for (_, entries) in fixtures {
                for (name, status) in entries {
                    if name.hasPrefix("screen-") {
                        if status.hasPrefix("drawn") { drawn += 1 }
                        if status != "not shown in this state" { screens += 1 }
                    } else {
                        #expect(status == Self.skin || status == "not shown in this state", "\(name): \(status)")
                    }
                }
            }
        }
        #expect(report.required == screens && report.drawn == drawn && report.complete, "board \(report.drawn)/\(report.required) vs screens \(drawn)/\(screens)")
        var tripScreens = 0
        for (_, fixtures) in report.tripResults {
            for (_, entries) in fixtures {
                for (name, status) in entries {
                    if name.hasPrefix("screen-") { tripScreens += 1 } else {
                        #expect(status == Self.skin || status == "not shown in this state", "\(name): \(status)")
                    }
                }
            }
        }
        #expect(report.tripRequired == tripScreens && report.tripComplete)
        // No slot PNG of a theme skin is in Line's folder.
        let files = (fm.enumerator(atPath: dir.appendingPathComponent("template-line").path)?.compactMap { $0 as? String } ?? [])
            .filter { $0.hasSuffix(".png") }.map { ($0 as NSString).lastPathComponent }
        #expect(!files.isEmpty && files.allSatisfy { $0.hasPrefix("screen-") }, "\(files.filter { !$0.hasPrefix("screen-") }.prefix(3))")
    }
}

@Suite("Line review: lock gate and slot visibility from the model")
@MainActor
struct LineHostTests {
    @Test func theTripRendererIsLockGatedLikeTheOtherScreens() throws {
        let code = try SourceTree.read("Presentation/Trip/TripScreen.swift")   // rk: shared locator
        #expect(code.contains("chassisLockGated(lock)"), "the template's trip renderer sits inside the lock gate")
    }

    @Test(arguments: [LabFixture.f05, .f06, .f07, .f08, .f20])
    func visibleSlotsFollowTheModelAndAgreeWithTheBuiltOnes(_ f: LabFixture) {
        for (name, theme) in LineProbe.themes {
            for (tab, expanded) in [(BoardTab.departures, false), (.departures, true), (.platforms, false), (.arrivals, false)] {
                let m = LabData.model(f, now: LineProbe.now, tab: tab, expanded: expanded)
                let ctx = SlotContext(tokens: theme.tokens, send: { _ in })
                let built = BoardScreen.slotViews(m, skins: theme.skins, ctx: ctx, now: LineProbe.now).slots
                #expect(BoardScreen.visibleSlots(m, now: LineProbe.now, skins: theme.skins) == built, "\(f.rawValue) \(name) \(tab) \(expanded)")
            }
        }
    }

    /// A theme with no skin for the optional slots does not make Line drop filters, calling points or messages.
    @Test func aThemeWithoutOptionalSkinsDoesNotMakeLineDropThem() {
        var skins = ThemeWayfinder.theme.skins
        skins.callingPoints = nil
        skins.boardMessages = nil
        skins.boardFilters = nil
        let bare = Theme(id: .wayfinder, tokens: ThemeWayfinder.theme.tokens, skins: skins, maxDynamicType: ThemeWayfinder.theme.maxDynamicType)
        let m = LabData.model(.f05, now: LineProbe.now, expanded: true)
        let d = LineProbe.draw(LineProbe.boardScreen(m), theme: bare)
        #expect([SlotID.boardMessages, .callingPoints, .boardFilters].allSatisfy(d.slots.contains), "\(d.slots.map(\.rawValue).sorted())")
    }
}

@Suite("Line review: row identity on the board")
@MainActor
struct LineBoardIdentityTests {
    @Test func aRepeatedRowIdOpensOneRowOnly() throws {
        let f05 = LabData.model(.f05, now: LineProbe.now, expanded: true)
        let rows = f05.rows
        let first = try #require(rows.first { $0.id == "F05-1" })
        let twice = LineProbe.board(f05, expanding: "F05-1", rows: rows + rows)
        let plan = LineBoardPlan.make(twice, now: LineProbe.now)
        let pieces = LineBoardStrip.pieces(model: twice, plan: plan, showsCalls: true)
        let calls = pieces.filter { if case .call = $0 { true } else { false } }
        #expect(calls.count == first.callingPoints.count && !calls.isEmpty, "the first row opens, its twin does not: \(calls.count)")
        #expect(Set(pieces.map(\.id)).count == pieces.count, "every piece has its own id")
    }
}

@Suite("Line review: direction on a bus stop board")
@MainActor
struct LineBusStopDirectionTests {
    @Test func aStopFlagIsShownAloneWithNoHeading() {
        let board = LineProbe.busStop(now: LineProbe.now, flag: true)
        #expect(board.rows.allSatisfy { $0.direction?.sign != nil && $0.direction?.heading == nil })
        let d = LineProbe.draw(LineProbe.boardScreen(board))
        #expect(d.fields.contains(.sign) && !d.fields.contains(.heading), "\(d.fields.map(\.rawValue).sorted())")
    }

    @Test func withNoFlagTheWorkedOutHeadingIsDrawnAlone() {
        let d = LineProbe.draw(LineProbe.boardScreen(LineProbe.busStop(now: LineProbe.now)))
        #expect(d.fields.contains(.heading) && !d.fields.contains(.sign))
    }

    /// "Next three buses" is said only when there are three to name.
    @Test func nextThreeIsSaidOnlyOverThreeRows() throws {
        let one = try #require(LineProbe.platformScreen(LabData.model(.f05, now: LineProbe.now, tab: .platforms)))
        #expect(!LineProbe.draw(one).fields.contains(.nextTrains), "one train is not three")
        let three = try #require(LineProbe.platformScreen(LineProbe.busStop(now: LineProbe.now, tab: .platforms)))
        #expect(LineProbe.draw(three).fields.contains(.nextTrains))
    }
}

@Suite("Line review: the source scanners catch what they claim to")
@MainActor
struct LineScannerSelfTests {
    @Test func plantedViolationsAreCaught() {
        #expect(LineScan.banned("v.onTapGesture { }", LineScan.gestureTokens) == ["onTapGesture"])
        #expect(LineScan.banned("ScrollView(.horizontal) { }", LineScan.gestureTokens) == ["ScrollView("])
        #expect(LineScan.banned("withAnimation { x = 1 }", LineScan.motionTokens) == ["withAnimation"])
        #expect(LineScan.banned("v.animation(.default, value: x)", LineScan.motionTokens) == [".animation("])
        #expect(LineScan.buttonsNotSendingThroughContext("Button { print(1) } label: { Text(x) }") == ["print(1)"])
        #expect(LineScan.buttonsNotSendingThroughContext("Button { ctx.send(.retry) } label: { Text(x) }").isEmpty)
        #expect(LineScan.hasGround(Template(id: .line, board: ScreenTemplate(ground: { _ in AnyView(EmptyView()) }))))
        #expect(!LineScan.hasGround(TemplateLine.template))
    }

    @Test func lineIsCleanUnderEveryScanner() {
        for (file, code) in LineProbe.sourceCode() {
            #expect(LineScan.banned(code, LineScan.gestureTokens).isEmpty, "\(file) gesture or scroll view")
            #expect(LineScan.banned(code, LineScan.motionTokens).isEmpty, "\(file) motion")
            #expect(LineScan.buttonsNotSendingThroughContext(code).isEmpty, "\(file) a Button that does not send through ctx.send")
            // Glue between spoken parts is Copy's separator, never a literal.
            #expect(!code.contains("\", \"") && !code.contains("\". \""), "\(file) literal glue")
        }
        // The trip screen's controls are TripActionButtons only.
        let trip = LineProbe.sourceCode().first { $0.file == "LineTripScreen.swift" }?.code ?? ""
        let withoutActionButtons = trip.replacingOccurrences(of: "TripActionButton", with: "")
        #expect(!trip.isEmpty && trip.contains("TripActionButton(") && !withoutActionButtons.contains("Button"))
    }
}

@Suite("Line review: the persisted look keeps the rest of what is stored")
struct LineLookMergeTests {
    @Test func theSettingsRowsWriteKeepsAStoredTheme() throws {
        let suite = "LineLookMerge-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(["template": "commuter", "theme": "wireframe"], forKey: LabsLook.key)
        LabsLook(defaults: defaults).write(.init(template: "line"))
        #expect(LabsLook(defaults: defaults).read() == .value(.init(template: "line", theme: "wireframe")))
    }
}
