@testable import Presentation
@testable import Application
@testable import Domain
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

// P1 (Line x Wayfinder), the trip screen's failure modes (presentation brief section 6, rows 1-8): each test ran
// first against a stub Line renderer that returns EmptyView and failed; the failing summary is in the PR.

@Suite("Line: trip with no trip, or nothing to draw (failure mode 1)")
@MainActor
struct LineTripEmptyTests {
    @Test(arguments: [0, 1])
    func noTripDrawsTheEmptyStateWords(_ themeIndex: Int) throws {
        let theme = LineProbe.themes[themeIndex].theme
        let m = LineProbe.trip(nil)
        #expect(m.isNoTrip && m.now.emptyState != nil)
        let d = LineProbe.draw(LineProbe.tripScreen(nil), theme: theme)
        #expect(d.slots == [.tripNow], "slots \(d.slots)")
        #expect(d.fields.contains(.instruction))
        #expect(!LineProbe.isBlank(d.png), "never a blank screen")
        // The same screen with no template word for it differs from skins-only's: Line really drew it.
        let commuter = LineProbe.draw(LineProbe.tripScreen(nil), theme: theme, template: .skinsOnly)
        #expect(d.png != commuter.png)
    }

    @Test(arguments: [TripFixture.ended, .abandoned, .arrived, .futureUnknown])
    func anEndedOrUnknownTripStillSaysSo(_ f: TripFixture) {
        let m = LineProbe.trip(f)
        for (_, theme) in LineProbe.themes {
            let d = LineProbe.draw(LineProbe.tripScreen(m), theme: theme)
            #expect(Set(m.slots).isSubset(of: d.slots), "\(f.rawValue): missing \(Set(m.slots).subtracting(d.slots))")
            #expect(!LineProbe.isBlank(d.png), "\(f.rawValue)")
        }
    }

    @Test func aTripWithNoHeaderDrawsOnlyTheSentence() {
        let m = LineProbe.trip(.onBoard)
        let headerless = TripScreenModel(isActive: false, phase: m.phase, header: nil, now: m.now, vehicle: nil, progress: [], nextStop: nil,
                                         eta: nil, freshness: m.freshness, generatedAt: m.generatedAt)
        let d = LineProbe.draw(LineProbe.tripScreen(headerless))
        #expect(d.slots == [.tripNow] && !LineProbe.isBlank(d.png))
    }
}

@Suite("Line: strip shape, 0 / 1 / 200 rows (failure mode 2)")
@MainActor
struct LineStripShapeTests {
    @Test func noRowsDrawsNoStripAndNoCrash() {
        let m = LineProbe.trip(LineProbe.trip(.onBoard), progress: [])
        let plan = LineTripPlan.make(m)
        #expect(plan.items.isEmpty && plan.dot == .none)
        let d = LineProbe.draw(LineProbe.tripScreen(m))
        #expect(d.slots.contains(.tripNow) && !d.slots.contains(.tripProgress) && !LineProbe.isBlank(d.png))
    }

    @Test func oneRowIsASingleNode() {
        let m = LineProbe.trip(LineProbe.trip(.onBoard), progress: [LineProbe.row("A", "Alpha", .next, minutes: 4, isBoarding: true, isAlighting: true)])
        let plan = LineTripPlan.make(m)
        #expect(plan.items.count == 1 && plan.stops.first?.title == "Alpha" && plan.stops.first?.isArrival == true)
        let d = LineProbe.draw(LineProbe.tripScreen(m))
        #expect(d.slots.contains(.tripProgress) && !LineProbe.isBlank(d.png))
    }

    @Test func twoHundredRowsAreAllDrawnAndScroll() throws {
        let rows = (0..<200).map { LineProbe.row("S\($0)", "Stop \($0)", $0 < 90 ? .passed : ($0 == 90 ? .next : .upcoming), minutes: Double($0)) }
        let m = LineProbe.trip(LineProbe.trip(.onBoard), progress: rows)
        let plan = LineTripPlan.make(m)
        #expect(plan.stops.count == 200 && Set(plan.items.map(\.id)).count == plan.items.count, "unique ids, none lost")
        #expect(plan.dot == .before(position: 90))
        let d = LineProbe.draw(LineProbe.tripScreen(m))
        #expect(d.slots.contains(.tripProgress))
        let one = LineProbe.draw(LineProbe.tripScreen(LineProbe.trip(LineProbe.trip(.onBoard), progress: Array(rows.prefix(3)))))
        let tall = try #require(d.size), short = try #require(one.size)
        #expect(tall.h > short.h * 10,"the long list is long (the host scrolls it): \(tall.h) vs \(short.h)")
    }
}

@Suite("Line: the rider's dot (failure mode 3)")
@MainActor
struct LineDotRuleTests {
    typealias S = StopStatus
    nonisolated static let table: [(String, [StopStatus], LineDot)] = [
        ("empty", [], .none),
        ("passed then next", [.passed, .passed, .next, .upcoming], .before(position: 2)),
        ("all passed", [.passed, .passed, .passed], .none),
        ("no next", [.upcoming, .upcoming], .none),
        ("two next", [.passed, .next, .passed, .next], .none),
        ("two next in a row", [.passed, .next, .next], .none),
        ("current", [.passed, .current, .upcoming], .onNode(position: 1)),
        ("current wins over next", [.passed, .current, .next, .upcoming], .onNode(position: 1)),
        ("two current", [.current, .current], .none),
        ("skipped is ignored", [.passed, .skipped, .next], .before(position: 2)),
        ("two skipped", [.passed, .skipped, .skipped, .next, .upcoming], .before(position: 3)),
        ("unknown breaks the boundary", [.passed, .unknown, .next], .none),
        ("unknown only", [.unknown, .unknown], .none),
        ("boarding stop next", [.next, .upcoming], .none),
        ("passed skipped only", [.passed, .skipped], .none),
    ]

    @Test(arguments: table.map { $0.0 })
    func theDotRule(_ name: String) throws {
        let (_, statuses, expected) = try #require(Self.table.first { $0.0 == name })
        #expect(LineDot.resolve(LineProbe.rows(statuses)) == expected, "\(name)")
    }

    @Test func thePlanCarriesTheDotAndDrawsItBetweenTwoNodes() {
        let m = LineProbe.trip(LineProbe.trip(.onBoard), progress: LineProbe.rows([.passed, .passed, .next, .upcoming]))
        let plan = LineTripPlan.make(m)
        #expect(plan.dot == .before(position: 2))
        // The dot is an item between stop 1 and stop 2, so the strip draws it on the rail between them.
        let kinds = plan.items.map { item -> String in
            switch item {
            case .stop(let s): "stop\(s.position)"
            case .dot(let p): "dot\(p)"
            }
        }
        #expect(kinds == ["stop0", "stop1", "dot2", "stop2", "stop3"], "\(kinds)")
        #expect(plan.stops.map(\.kind) == [.passed, .passed, .next, .upcoming])
    }

    @Test func aDotOnTheNodeAddsNoItem() {
        let plan = LineTripPlan.make(LineProbe.trip(LineProbe.trip(.onBoard), progress: LineProbe.rows([.passed, .current, .next])))
        #expect(plan.dot == .onNode(position: 1) && plan.items.count == 3)
    }

    @Test func skippedStopsAreDrawnAsNotCalling() throws {
        let m = LineProbe.trip(LineProbe.trip(.onBoard), progress: LineProbe.rows([.passed, .skipped, .next]))
        let plan = LineTripPlan.make(m)
        let skipped = try #require(plan.stops.first { $0.kind == .skipped })
        #expect(skipped.statusWord == Phrase(.tripStopSkipped).text(.short) && skipped.statusWord == "Not calling")
        let d = LineProbe.draw(LineProbe.tripScreen(m))
        #expect(d.slots.contains(.tripProgress) && d.fields.contains(.state), "the \"Not calling\" word is drawn: \(d.fields)")
    }

    @Test func unknownStatusIsDrawnWithoutAStatusWord() throws {
        let plan = LineTripPlan.make(LineProbe.trip(LineProbe.trip(.onBoard), progress: LineProbe.rows([.unknown, .upcoming])))
        let unknown = try #require(plan.stops.first)
        #expect(unknown.kind == .unknown && unknown.statusWord == nil && unknown.title == "Stop 0")
    }

    /// Explicit, not worked out by the code under test: `riding()` fixtures have passed two stops (dot before the third);
    /// `approaching` has passed five; `handover` six; a fixture with no stop list has no dot, and neither has one before
    /// boarding (Change 266: the route is drawn, every stop upcoming, nothing places the rider on it).
    @Test func theFixturesNeverGuessAPosition() {
        let explicit: [TripFixture: LineDot] = [.onBoard: .before(position: 2), .approaching: .before(position: 5), .handover: .before(position: 6)]
        var withDot = 0
        for f in TripFixture.allCases {
            let m = LineProbe.trip(f)
            let plan = LineTripPlan.make(m)
            let expected: LineDot = m.progress.isEmpty || m.isBeforeBoarding ? LineDot.none : (explicit[f] ?? .before(position: 2))
            #expect(plan.dot == expected, "\(f.rawValue): \(plan.dot)")
            if plan.dot != .none { withDot += 1 }
        }
        #expect(withDot >= 8, "the riding fixtures all show their dot: \(withDot)")
    }
}

@Suite("Line: row identity (failure mode 4)")
@MainActor
struct LineRowIdentityTests {
    @Test func aLoopRouteRepeatsAStopAndEveryRowIsDrawn() {
        let rows = [LineProbe.row("A", "Alpha", .passed), LineProbe.row("B", "Beta", .passed, minutes: 3), LineProbe.row("A", "Alpha", .next, minutes: 6),
                    LineProbe.row("A", "Alpha", .upcoming, minutes: 9)]
        let plan = LineTripPlan.make(LineProbe.trip(LineProbe.trip(.onBoard), progress: rows))
        #expect(plan.stops.count == 4)
        #expect(Set(plan.stops.map(\.id)).count == 4, "position + id, never id alone: \(plan.stops.map(\.id))")
        #expect(plan.stops.map(\.position) == [0, 1, 2, 3])
        #expect(plan.dot == .before(position: 2))
    }

    @Test func sameSecondBoardRowsAreAllDrawn() throws {
        let m = LabData.model(.f05, now: LineProbe.now)
        let rows = m.rows
        let twice = BoardModel(station: m.station, tabs: m.tabs, selectedTab: m.selectedTab, filters: m.filters, selectedFilter: m.selectedFilter,
                               content: .rows(rows + rows), platformGroups: m.platformGroups, messages: m.messages, freshness: m.freshness,
                               provider: m.provider, hint: m.hint, expandedRowID: nil, points: m.points, servesOnlyBuses: m.servesOnlyBuses,
                               headerGlyph: m.headerGlyph, pointKinds: [:])
        let plan = LineBoardPlan.make(twice, now: LineProbe.now)
        #expect(plan.rows.count == rows.count * 2)
        #expect(Set(plan.rows.map(\.id)).count == rows.count * 2, "position + id keeps duplicates apart")
        let d = LineProbe.draw(LineProbe.boardScreen(twice))
        #expect(d.slots.contains(.board) && !LineProbe.isBlank(d.png))
    }
}

@Suite("Line: times on the rail (failure mode 5)")
@MainActor
struct LineStripTimeTests {
    static let dash = Phrase(.lineNoTime).text()

    @Test func aMissingTimeIsADashNeverAGuess() {
        let rows = [LineProbe.row("A", "Alpha", .passed, minutes: nil), LineProbe.row("B", "Beta", .next, minutes: nil),
                    LineProbe.row("C", "Gamma", .upcoming, minutes: nil)]
        let plan = LineTripPlan.make(LineProbe.withoutNextStop(LineProbe.trip(LineProbe.trip(.onBoard), progress: rows)))
        #expect(plan.stops.map(\.timeText) == [Self.dash, Self.dash, Self.dash] && plan.stops.allSatisfy { !$0.hasTime })
        // With a next-stop slot, the next row borrows its time (the model's own number, not a guess).
        let withNext = LineTripPlan.make(LineProbe.trip(LineProbe.trip(.onBoard), progress: rows))
        #expect(withNext.stops[1].hasTime == (LineProbe.trip(.onBoard).nextStop?.at != nil))
        #expect(Self.dash == "\u{2014}")
    }

    @Test func clockTimesOnlyEvenInThePastOrOutOfOrder() {
        // Past, then earlier again (R47: out of order), then a time in the far past: shown as clock times, in the model's order.
        let rows = [LineProbe.row("A", "Alpha", .passed, minutes: -50), LineProbe.row("B", "Beta", .passed, minutes: 10),
                    LineProbe.row("C", "Gamma", .next, minutes: -30), LineProbe.row("D", "Delta", .upcoming, minutes: 600)]
        let plan = LineTripPlan.make(LineProbe.trip(LineProbe.trip(.onBoard), progress: rows))
        #expect(plan.stops.map(\.id) == ["0-A", "1-B", "2-C", "3-D"], "the model's order is kept")
        for (s, r) in zip(plan.stops, rows) {
            #expect(s.timeText == BoardFormat.clock(r.time!.value), "\(s.id)")
            #expect(!s.timeText.contains("-") && !s.timeText.lowercased().contains("due") && !s.timeText.contains("min"))
        }
    }

    @Test func midnightAndTheClocksChange() {
        // 25 Oct 2026: BST ends at 02:00 (01:00 UTC). 00:30 UTC and 01:30 UTC are both 01:30 on London clocks.
        func row(_ id: String, _ iso: String) -> TripProgressRowModel {
            let d = ISO8601DateFormatter().date(from: iso)!
            return TripProgressRowModel(id: id, name: Sourced(id, source: .liveTfL, asOf: d), time: Sourced(d, source: .liveTfL, asOf: d),
                                        status: .upcoming, isBoarding: false, isAlighting: false, honesty: nil)
        }
        let rows = [row("a", "2026-10-24T22:58:00Z"), row("b", "2026-10-24T23:03:00Z"), row("c", "2026-10-25T00:30:00Z"), row("d", "2026-10-25T01:30:00Z")]
        let plan = LineTripPlan.make(LineProbe.trip(LineProbe.trip(.onBoard), progress: rows))
        #expect(plan.stops.map(\.timeText) == ["23:58", "00:03", "01:30", "01:30"], "\(plan.stops.map(\.timeText))")
        let d = LineProbe.draw(LineProbe.tripScreen(LineProbe.trip(LineProbe.trip(.onBoard), progress: rows)))
        #expect(!LineProbe.isBlank(d.png))
    }

    @Test func theBoardRailShowsClockTimesToo() {
        let plan = LineBoardPlan.make(LabData.model(.f05, now: LineProbe.now), now: LineProbe.now)
        for r in plan.rows { #expect(r.timeText == BoardFormat.clock(r.row.scheduled.value)) }
    }
}

@Suite("Line: names and text size (failure mode 6)")
@MainActor
struct LineTextFitTests {
    @Test func aBlankNameStillDrawsANodeWithItsStatusWord() throws {
        let rows = [LineProbe.row("A", "  ", .passed), LineProbe.row("B", "", .next, minutes: 3), LineProbe.row("C", " ", .unknown, minutes: 6)]
        let plan = LineTripPlan.make(LineProbe.trip(LineProbe.trip(.onBoard), progress: rows))
        #expect(plan.stops.count == 3 && plan.stops.allSatisfy { $0.title == nil })
        #expect(plan.stops.map(\.statusWord) == [Phrase(.tripStopPassed).text(.short), Phrase(.tripStopNext).text(.short), nil])
        let d = LineProbe.draw(LineProbe.tripScreen(LineProbe.trip(LineProbe.trip(.onBoard), progress: rows)))
        #expect(!LineProbe.isBlank(d.png))
    }

    @Test func veryLongNamesWrapWithoutWideningTheScreen() throws {
        let long = String(repeating: "Llanfairpwllgwyngyll ", count: 20)
        let rows = [LineProbe.row("A", long, .passed), LineProbe.row("B", long, .next, minutes: 3, isAlighting: true)]
        let m = LineProbe.trip(LineProbe.trip(.onBoard), progress: rows)
        let normal = LineProbe.draw(LineProbe.tripScreen(LineProbe.trip(LineProbe.trip(.onBoard), progress: LineProbe.rows([.passed, .next]))))
        for (_, theme) in LineProbe.themes {
            let d = LineProbe.draw(LineProbe.tripScreen(m), theme: theme)
            #expect(d.size?.w == normal.size?.w, "the screen stays one screen wide")
            #expect(try #require(d.size).h > #require(normal.size).h, "the long name wraps onto more lines")
        }
        let board = LabData.model(.f05, now: LineProbe.now)
        let d = LineProbe.draw(LineProbe.boardScreen(board))
        #expect(d.size?.w == 780)
    }

    @Test func aboveTheThemesLimitSkinsOnlyDrawsTheThemesSkinsInOneColumnAndLineDrawsItself() throws {
        // F17 (P1b): skins-only has no renderer, so above the theme's limit the one-column layout draws it in the theme's skins
        // (Change 248; the stored golden). Line declares the largest size as its limit and draws itself there.
        for g in Golden.variants where g.variant == .largestText {
            let view = GoldenRender.screen(g)
            let theme = GoldenRender.theme(g.theme)
            let commuter = GoldenRender.png(view.look(Look(theme: theme, template: .skinsOnly)), variant: .largestText)
            // Grid (Change 220) is dark only and lowers Line's limit below the largest size, so Line falls back to the Chassis
            // accessible layout there too, and the look-wrapped skins-only layout is drawn in Grid's dark colours, not the plain
            // light render its F17 golden records: it only has to draw.
            if theme.maxDynamicTypeInTemplates != nil {
                #expect(commuter != nil, "\(g.name): skins-only above the theme's limit drew nothing")
                continue
            }
            GoldenRender.expectMatches(commuter, golden: g, "skins-only above the theme's limit")
            let line = LineProbe.draw(view, theme: theme, variant: .largestText)
            #expect(line.png != nil && line.png != commuter, "\(g.name): Line must not fall back to the Chassis accessible layout")
            #expect(!line.slots.isEmpty, "\(g.name): Line reported no slot, so it did not draw")
        }
    }

    @Test func atTheThemesLargestSizeEveryScreenStillDraws() {
        for (_, theme) in LineProbe.themes {
            for (name, view) in LineProbe.allScreens() {
                let d = LineProbe.draw(view, theme: theme, typeSize: theme.maxDynamicType)
                #expect(!LineProbe.isBlank(d.png), "\(name)")
            }
        }
    }
}

@Suite("Line: the direction rule (failure mode 7)")
@MainActor
struct LineDirectionRuleTests {
    @Test func aSignAloneIsDrawnWithoutAHeading() {
        // Interchange to the Jubilee line: platform sign "Eastbound".
        let m = LineProbe.trip(.interchange)
        #expect(m.header?.direction?.sign != nil && m.header?.direction?.heading == nil)
        let d = LineProbe.draw(LineProbe.tripScreen(m))
        #expect(d.fields.contains(.sign) && !d.fields.contains(.heading), "\(d.fields)")
    }

    @Test func aWorkedOutHeadingIsDrawnWhenThereIsNoSign() {
        let m = LineProbe.trip(.onBoard)
        #expect(m.header?.direction?.sign == nil && m.header?.direction?.heading != nil && m.header?.direction?.headingPoint == .n)
        let d = LineProbe.draw(LineProbe.tripScreen(m))
        #expect(d.fields.contains(.heading) && !d.fields.contains(.sign))
    }

    @Test func lineDrawsDirectionOnlyThroughTheChassisLabel() {
        for (file, code) in LineProbe.sourceCode() {
            #expect(!code.contains("direction?.heading") && !code.contains("direction.heading") && !code.contains("d.heading")
                    && !code.contains("headingPoint"), "\(file) builds its own heading text")
        }
        let all = LineProbe.sourceCode().map(\.code).joined()
        #expect(all.contains("TripDirectionText("), "the sign-alone / italic-plus-arrow label is the Chassis one")
    }

    @Test func aBoardRowsDirectionFollowsTheSameRule() throws {
        let m = LabData.model(.f05, now: LineProbe.now)
        let d = LineProbe.draw(LineProbe.boardScreen(m))
        #expect(m.rows.contains { $0.direction?.heading != nil })
        #expect(d.fields.contains(.heading))
    }
}

@Suite("Line: freshness (failure mode 8)")
@MainActor
struct LineFreshnessTests {
    nonisolated static let kinds: [TripFixture] = [.stale, .offline, .offlineNoData, .offlineFromGPS, .refused, .timetable, .loading]

    @Test(arguments: kinds)
    func theFooterSaysWhichAndKeepsTheRows(_ f: TripFixture) {
        let m = LineProbe.trip(f)
        let footer = LineFooter.trip(m, now: LineProbe.now)
        #expect(footer.state == m.footerLine(now: LineProbe.now)?.text() && footer.state != nil)
        let plan = LineTripPlan.make(m)
        #expect(plan.stops.count == m.progress.count, "last good rows kept as the model gives them")
        for (_, theme) in LineProbe.themes {
            let d = LineProbe.draw(LineProbe.tripScreen(m), theme: theme)
            #expect(d.slots.contains(.tripFooter) && d.fields.contains(.state), "\(f.rawValue)")
        }
    }

    @Test func aLiveTripSaysLiveAndHowOld() {
        let m = LineProbe.trip(.onBoard)
        let footer = LineFooter.trip(m, now: LineProbe.now.addingTimeInterval(30))
        #expect(footer.state == Phrase(.tripFreshLive).text())
        #expect(footer.updated == m.updated(now: LineProbe.now.addingTimeInterval(30))?.text())
    }

    @Test func lostTrackNamesTheVehicleAndTheTime() {
        let lost = TripFreshness(kind: .stale, asOf: LineProbe.now.addingTimeInterval(-240), reasonCode: TripFreshness.lostTrackReason)
        let m = LineProbe.trip(LineProbe.trip(.onBoard), freshness: lost)
        let footer = LineFooter.trip(m, now: LineProbe.now)
        #expect(footer.state?.contains(BoardFormat.clock(lost.asOf!)) == true, "\(footer.state ?? "nil")")
        #expect(footer.state == m.stateLine(now: LineProbe.now)?.text())
        #expect(LineTripPlan.make(m).stops.count == m.progress.count)
    }

    /// Change 134 / R53: the provider answered but the run's calls were refused: the footer says it cannot follow this
    /// vehicle (never "Couldn't reach"), through the same `footerLine` as every other state, and the rows stay.
    @Test func cannotFollowIsDrawnLikeTheOtherStates() {
        let stale = TripFreshness(kind: .stale, asOf: LineProbe.now, reasonCode: TripFreshness.cannotFollowReason)
        let refused = TripFreshness(kind: .refused, asOf: nil, reasonCode: "no_journey")
        for freshness in [stale, refused] {
            let m = LineProbe.trip(LineProbe.trip(.onBoard), freshness: freshness)
            let footer = LineFooter.trip(m, now: LineProbe.now)
            let words = m.footerLine(now: LineProbe.now)
            #expect(words?.key == .tripFreshCannotFollow && footer.state == words?.text(), "\(footer.state ?? "nil")")
            #expect(LineTripPlan.make(m).stops.count == m.progress.count)
            for (_, theme) in LineProbe.themes {
                let d = LineProbe.draw(LineProbe.tripScreen(m), theme: theme)
                #expect(d.slots.contains(.tripFooter) && d.fields.contains(.state))
            }
        }
    }

    @Test func staleCarriesItsAge() {
        let m = LineProbe.trip(.stale)
        let footer = LineFooter.trip(m, now: LineProbe.now)
        #expect(footer.state != nil)
        #expect(footer.state == m.stateLine(now: LineProbe.now)?.text())
    }
}
