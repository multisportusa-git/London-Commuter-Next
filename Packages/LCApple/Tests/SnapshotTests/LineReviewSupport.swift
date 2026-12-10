@testable import Presentation
@testable import Application
@testable import Domain
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import Foundation
import SwiftUI
import Testing
@testable import TemplateLine

// Review follow-ups for P1: a bus-stop board fixture, and the source scanners as functions of a code string, so each
// can be shown to catch a planted violation (a scanner that never fires proves nothing).

extension LineProbe {
    /// A bus stop board (Stop M, Nadine Street): TfL rows. With `flag`, every row's stop flag says "towards Charlton",
    /// which differs from where the bus ends up: an official sign, shown alone (no worked-out heading).
    static func busStop(now: Date, tab: BoardTab = .departures, flag: Bool = false) -> BoardModel {
        func t(_ m: Double) -> String { LabData.iso(now.addingTimeInterval(m * 60)) }
        func row(_ line: String, _ dest: String, _ mins: Double, _ towards: String, _ dir: String, _ vehicle: String) -> [String: Any] {
            ["line": line, "operator": "", "mode": "bus", "platform": "M", "stopLetter": "M", "destination": dest, "scheduledAt": t(mins),
             "expectedAt": t(mins), "secondsToArrive": Int(mins * 60), "serviceId": "", "vehicleId": vehicle,
             "towards": flag ? "Charlton" : towards, "directionEstimate": dir, "destinations": [["name": dest, "crs": ""]]]
        }
        let wire = LabData.decode(["board": "departures", "generatedAt": LabData.iso(now), "messages": [], "rows": [
            row("486", "North Greenwich", 2, "North Greenwich", "Northbound", "YX61DPF"),
            row("486", "North Greenwich", 11, "North Greenwich", "Northbound", "YX61DPG"),
            row("486", "Bexleyheath", 14, "Bexleyheath", "Southbound", "LJ61NUV"),
            row("380", "Abbey Wood", 17, "Abbey Wood", "Eastbound", "SN10ABC"),
        ]])
        let data = BoardData(board: wire, source: .liveTfL, fetchedAt: now.addingTimeInterval(-6), platformChanges: [:])
        return BoardModel.make(stationName: "Nadine Street", isNationalRail: false, state: .loaded(data), capabilities: LabData.withArrivals,
                               tab: tab, filter: .all, expandedRowID: nil)
    }

    /// The board with `expandedRowID` set (the memberwise init: every other field as the model has it).
    static func board(_ m: BoardModel, expanding id: String?, rows: [BoardRowModel]? = nil) -> BoardModel {
        BoardModel(station: m.station, tabs: m.tabs, selectedTab: m.selectedTab, filters: m.filters, selectedFilter: m.selectedFilter,
                   content: rows.map { .rows($0) } ?? m.content, platformGroups: m.platformGroups, messages: m.messages,
                   freshness: m.freshness, provider: m.provider, hint: m.hint, expandedRowID: id, points: m.points,
                   servesOnlyBuses: m.servesOnlyBuses, headerGlyph: m.headerGlyph, pointKinds: [:])
    }

    /// The colour of Wayfinder's `info` token (the colour the Line rail used to be), and of its accent.
    static func pixels(near rgb: (Int, Int, Int), in png: Data, tolerance: Int = 14) -> Int {
        guard let p = GoldenRender.pixels(png) else { return -1 }
        return PixelScan.count(p.rgba) { r, g, b, _ in
            abs(Int(r) - rgb.0) <= tolerance && abs(Int(g) - rgb.1) <= tolerance && abs(Int(b) - rgb.2) <= tolerance
        }
    }
}

/// Source scanners over a code string (comments already removed by `LineProbe.sourceCode()`).
enum LineScan {
    /// Every token in `banned` that `code` contains.
    static func banned(_ code: String, _ banned: [String]) -> [String] { banned.filter { code.contains($0) } }

    static let gestureTokens = ["onTapGesture", ".gesture(", "DragGesture", "onLongPressGesture", "simultaneousGesture", "highPriorityGesture",
                                "ScrollView("]
    static let motionTokens = ["withAnimation", ".animation(", "repeatForever", ".transition(", "TimelineView", "Timer", "phaseAnimator",
                               "keyframeAnimator"]

    /// The text of each `Button { ... } label:` action closure that does not send through `ctx.send(`.
    static func buttonsNotSendingThroughContext(_ code: String) -> [String] {
        var bad: [String] = []
        var rest = Substring(code)
        while let start = rest.range(of: "Button {") {
            let after = rest[start.upperBound...]
            guard let end = after.range(of: "} label:") else { break }
            let action = String(after[..<end.lowerBound])
            if !action.contains("ctx.send(") { bad.append(action.trimmingCharacters(in: .whitespacesAndNewlines)) }
            rest = after[end.upperBound...]
        }
        return bad
    }

    /// Whether any screen of `template` has a ground renderer.
    @MainActor static func hasGround(_ t: Template) -> Bool {
        t.board.ground != nil || t.platform.ground != nil || t.find.ground != nil || t.trip.ground != nil
    }
}
