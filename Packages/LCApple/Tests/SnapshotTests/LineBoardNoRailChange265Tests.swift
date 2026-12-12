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

// Change 265 / K19 (JB, 19 Oct: "GO WITH OPTION B WITHOUT LINES OR DOTS", re-confirmed 22:00 for the bus boards): a
// station or stop board, a platform's board and the lists of stations are never joined by a rail and carry no circle,
// the "now" ring at the head of a board included. Rows are told apart by a thin divider in the theme's separator role.
// A trip's own stops (one vehicle's route) keep their rail. The rows report what they drew (`LineRowMarksKey`), so the
// rule is proved in every theme and variant, not by eye.

/// Keeps the last value the screen reported (the marks are one total per draw; nothing to union).
@MainActor
final class LineMarksRecorder {
    var marks = LineRowMarks()
}

private extension View {
    func recordingRowMarks(into recorder: LineMarksRecorder) -> some View {
        backgroundPreferenceValue(LineRowMarksKey.self) { value in
            let _ = { recorder.marks = value }()
            Color.clear
        }
    }
}

@Suite("Line: boards and station lists draw no rail and no circles (Change 265, K19)")
@MainActor
struct LineBoardNoRailChange265Tests {
    private let now = LineProbe.now

    private func marks(_ view: AnyView, theme: Theme, variant: GoldenVariant = .normal) -> LineRowMarks {
        let rec = LineMarksRecorder()
        let content = AnyView(view.look(Look(theme: theme, template: TemplateLine.template))
            .appLock(AppLockState(isLocked: false)).recordingRowMarks(into: rec))
        _ = GoldenRender.png(content, variant: variant)
        return rec.marks
    }

    private func screens() throws -> [(name: String, view: AnyView)] {
        // Nadine Street stop M (JB, 22:00: the bus boards too): two services at one stop.
        let bus = try busBoard(nadine486 + "," + nadine380)
        let departures = LabData.model(.f05, now: now), platforms = LabData.model(.f05, now: now, tab: .platforms)
        var out: [(String, AnyView)] = [
            ("board", LineProbe.boardScreen(departures)),
            ("bus-board", LineProbe.boardScreen(bus)),
            ("find-lists", LineProbe.findScreen(LabData.find(now: now))),
            ("find-results", LineProbe.findScreen(LabData.find(now: now, .results))),
            ("board-platforms", LineProbe.boardScreen(platforms)),
        ]
        if let p = LineProbe.platformScreen(platforms) { out.append(("platform", p)) }
        return out
    }

    @Test(arguments: [GoldenVariant.normal, .highContrast, .largestText])
    func noBoardOrListInAnyThemeDrawsARailOrANode(variant: GoldenVariant) throws {
        for (name, view) in try screens() {
            for (themeName, theme) in LineProbe.themes {
                let m = marks(view, theme: theme, variant: variant)
                #expect(m.rails.isEmpty, "\(name) in \(themeName) \(variant.rawValue) drew a rail or node: \(m.rails)")
            }
        }
    }

    /// What tells the rows apart instead: a thin divider between them (the station, then two buses: two dividers), in every theme.
    @Test func aBoardsRowsAreDividedByThinRulesNotARail() throws {
        let bus = try busBoard(nadine486 + "," + nadine380)
        for (themeName, theme) in LineProbe.themes {
            let m = marks(LineProbe.boardScreen(bus), theme: theme)
            #expect(m.dividers == 2, "\(themeName): the station block and two buses are divided by two rules, got \(m.dividers)")
            let lists = marks(LineProbe.findScreen(LabData.find(now: now)), theme: theme)
            // Favourites (2 stations) and nearby (2 stations): one rule inside each list.
            #expect(lists.dividers == 2, "\(themeName): one rule inside each of the two lists, got \(lists.dividers)")
        }
    }

    /// The calling points of an open departure are one vehicle's own stops: that IS a route, so they keep their rail, and
    /// nothing else on the board does (no station node, no departure node).
    @Test func onlyTheOpenDeparturesCallingPointsKeepARail() throws {
        let open = LabData.model(.f05, now: now, expanded: true)
        let calls = try #require(open.rows.first { $0.id == open.expandedRowID }).callingPoints.count
        try #require(calls > 0)
        for (themeName, theme) in LineProbe.themes {
            let m = marks(LineProbe.boardScreen(open), theme: theme)
            #expect(m.rails == Array(repeating: .tick, count: calls), "\(themeName): only the calling points' ticks, got \(m.rails)")
            // Rules: one under the station block and under each departure, none between a departure and its calling points or
            // between them, one after the last of them: one per row.
            #expect(m.dividers == open.rows.count, "\(themeName): \(m.dividers) rules for \(open.rows.count) rows")
        }
    }

    @Test func aTripTimelineKeepsItsRail() {
        for (themeName, theme) in LineProbe.themes {
            let m = marks(LineProbe.tripScreen(LineProbe.trip(.onBoard)), theme: theme)
            #expect(!m.rails.isEmpty, "\(themeName): a trip is one vehicle's route and draws its rail")
        }
    }
}
