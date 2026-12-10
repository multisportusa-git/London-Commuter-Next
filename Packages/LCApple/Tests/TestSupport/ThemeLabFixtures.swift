import Application
@testable import Presentation
import Domain
import Foundation
import SwiftUI

#if DEBUG

/// Theme Lab fixtures for the Station Board (spec 10.3): F05-F08 and F20 as
/// board states, each also drawn High Contrast (F16) and at the largest
/// accessibility text size (F17). Rows are timed from `now`, so countdowns
/// read as on a live board.
public enum LabFixture: String, CaseIterable, Sendable {
    /// London Bridge: on time, delayed (Exp), cancelled with a reason, platform
    /// hidden, divided train with via, 12 coaches, delay reason, no estimate,
    /// replacement bus, a platform change, a station message.
    case f05 = "F05"
    /// Offline: last good board 3 min old.
    case f06 = "F06"
    /// Failed: provider unreachable, nothing to show.
    case f07 = "F07"
    /// Empty: no departures in the next hour.
    case f08 = "F08"
    /// Capability absent: no arrivalsBoard, so no Arrivals tab (the board's
    /// F20 case; linesStrip and serviceStatus arrive in S4/S8).
    case f20 = "F20"
}

/// How a fixture is drawn: as is, High Contrast (F16), at the theme's own
/// largest text size (each slot in the theme's skin, where truncation would
/// show), and at the largest accessibility size (F17: above every theme's
/// limit, so the Chassis accessible layout draws the screen, AR3).
public enum LabVariant: String, CaseIterable, Sendable {
    case normal
    case highContrast = "F16"
    case themeMaxText = "F17-themeMax"
    case largestText = "F17"
    /// System dark mode (P0b review SHOULD 7): a Day/Night theme draws its dark tokens; a one-appearance theme its own.
    case dark

    /// The colour scheme the variant is drawn in (the look then pins a one-appearance theme to its own).
    public var scheme: ColorScheme { self == .dark ? .dark : .light }

    /// The colour scheme the variant draws `theme` in (KD, 21 Oct): every variant but `dark` draws the theme's primary form;
    /// `dark` draws its other form (system dark for a light-first theme, system light for a night-first one like Grid), so
    /// Theme Lab shows both forms of a Day and Night theme. A one-form theme is pinned to its form by the look either way.
    public func scheme(for theme: Theme) -> ColorScheme {
        let own = theme.primaryScheme
        guard self == .dark else { return own }
        return own == .light ? .dark : .light
    }
}

public enum FindKind: String, CaseIterable, Sendable {
    case idle, results, noMatch, failed
}

public enum LabData {
    static let withArrivals = BrokerStatus(status: "ok", apiVersion: "1", capabilities: [.arrivals, .board, .arrivalsBoard, .coaches, .reasons])

    static func iso(_ d: Date) -> String {
        let f = ISO8601DateFormatter()
        f.timeZone = Clock.london
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: d)
    }

    /// The F05 board, as the broker sends it.
    static func londonBridge(now: Date) -> BoardWire {
        func t(_ m: Double) -> String { iso(now.addingTimeInterval(m * 60)) }
        func row(_ fields: [String: Any]) -> [String: Any] {
            var r: [String: Any] = ["mode": "national-rail", "platform": "", "secondsToArrive": 0]
            for (k, v) in fields { r[k] = v }
            return r
        }
        let rows: [[String: Any]] = [
            row(["line": "Thameslink", "operator": "Thameslink", "operatorCode": "TL", "platform": "5", "destination": "Brighton",
                 "scheduledAt": t(1), "expectedAt": t(1), "status": "On time", "serviceId": "F05-1", "coaches": 12,
                 "directionEstimate": "Southbound",
                 "destinations": [["name": "Brighton", "crs": "BTN"]],
                 "callingPoints": [["name": "East Croydon", "scheduledAt": t(15)], ["name": "Gatwick Airport", "scheduledAt": t(31)],
                                   ["name": "Haywards Heath", "scheduledAt": t(44)], ["name": "Brighton", "scheduledAt": t(62)]]]),
            row(["line": "Southeastern", "operator": "Southeastern", "operatorCode": "SE", "platform": "3", "destination": "Dartford",
                 "scheduledAt": t(3), "expectedAt": t(8), "status": "Delayed", "serviceId": "F05-2", "uncertainty": "Delay",
                 "delayReason": "This train has been delayed by a fault with the signalling system near Lewisham",
                 "directionEstimate": "Eastbound", "destinations": [["name": "Dartford", "crs": "DFD"]]]),
            row(["line": "Thameslink", "operator": "Thameslink", "operatorCode": "TL", "platform": "4", "destination": "Cambridge",
                 "scheduledAt": t(4), "expectedAt": t(4), "status": "On time", "serviceId": "F05-3", "coaches": 8,
                 "directionEstimate": "Northbound",
                 "destinations": [["name": "Cambridge", "crs": "CBG"], ["name": "Peterborough", "crs": "PBO", "via": "via Stevenage"]]]),
            row(["line": "Southeastern", "operator": "Southeastern", "operatorCode": "SE", "platform": "", "destination": "London Cannon Street",
                 "scheduledAt": t(6), "expectedAt": t(6), "status": "On time", "serviceId": "F05-4",
                 "directionEstimate": "Eastbound", "destinations": [["name": "London Cannon Street", "crs": "CST"]]]),
            row(["line": "Southeastern", "operator": "Southeastern", "operatorCode": "SE", "platform": "8", "destination": "Sevenoaks",
                 "scheduledAt": t(8), "expectedAt": "", "status": "Cancelled", "serviceId": "F05-5",
                 "cancelReason": "This train has been cancelled because of a shortage of train crew",
                 "directionEstimate": "Southbound", "destinations": [["name": "Sevenoaks", "crs": "SEV"]]]),
            row(["line": "Southeastern", "operator": "Southeastern", "operatorCode": "SE", "platform": "6", "destination": "Gillingham (Kent)",
                 "scheduledAt": t(10), "expectedAt": "", "status": "Delayed", "serviceId": "F05-6",
                 "directionEstimate": "Eastbound", "destinations": [["name": "Gillingham (Kent)", "crs": "GLM"]]]),
            row(["line": "Southeastern", "operator": "Southeastern", "operatorCode": "SE", "mode": "replacement-bus", "destination": "Hayes (Kent)",
                 "scheduledAt": t(12), "expectedAt": t(12), "status": "On time", "serviceId": "F05-7", "startsHere": true,
                 "directionEstimate": "Southbound", "destinations": [["name": "Hayes (Kent)", "crs": "HYS"]]]),
        ]
        return decode(["board": "departures", "generatedAt": iso(now), "rows": rows,
                       "messages": [["category": "station", "text": "Lifts to platforms 10-15 are out of order."]]])
    }

    /// London Bridge arrivals: an on-time arrival from Cannon Street, a
    /// late one, and a train terminating here.
    static func londonBridgeArrivals(now: Date) -> BoardWire {
        func t(_ m: Double) -> String { iso(now.addingTimeInterval(m * 60)) }
        let rows: [[String: Any]] = [
            ["line": "Southeastern", "operator": "Southeastern", "mode": "national-rail", "platform": "2", "destination": "Dartford",
             "scheduledAt": t(2), "expectedAt": t(2), "secondsToArrive": 120, "status": "On time", "serviceId": "F05A-1",
             "directionEstimate": "Eastbound", "origins": [["name": "London Cannon Street", "crs": "CST"]],
             "callingPoints": [["name": "London Cannon Street", "scheduledAt": t(-3)]]],
            ["line": "Thameslink", "operator": "Thameslink", "mode": "national-rail", "platform": "5", "destination": "Bedford",
             "scheduledAt": t(4), "expectedAt": t(7), "secondsToArrive": 420, "status": "Delayed", "serviceId": "F05A-2",
             "directionEstimate": "Northbound", "origins": [["name": "Brighton", "crs": "BTN"]]],
            ["line": "Southeastern", "operator": "Southeastern", "mode": "national-rail", "platform": "11", "destination": "London Bridge",
             "scheduledAt": t(6), "expectedAt": t(6), "secondsToArrive": 360, "status": "On time", "serviceId": "F05A-3",
             "terminatesHere": true, "directionEstimate": "Westbound", "origins": [["name": "Sevenoaks", "crs": "SEV"]]],
        ]
        return decode(["board": "arrivals", "generatedAt": iso(now), "rows": rows, "messages": []])
    }

    static func empty(now: Date) -> BoardWire {
        decode(["board": "departures", "generatedAt": iso(now), "rows": [], "messages": []])
    }

    static func decode(_ json: [String: Any]) -> BoardWire {
        do {
            let data = try JSONSerialization.data(withJSONObject: json)
            return try JSONDecoder().decode(BoardWire.self, from: data)
        } catch {
            preconditionFailure("Theme Lab fixture does not decode: \(error)")
        }
    }

    /// The board state and capabilities of a fixture.
    static func state(_ f: LabFixture, now: Date) -> (LoadState<BoardData>, BrokerStatus) {
        let lb = londonBridge(now: now)
        let change = ["F05-1": PlatformChange(from: "4", to: "5", seenAt: now.addingTimeInterval(-40))]
        switch f {
        case .f05:
            return (.loaded(BoardData(board: lb, source: .liveNationalRail, fetchedAt: now.addingTimeInterval(-30), platformChanges: change)), withArrivals)
        case .f06:
            let old = now.addingTimeInterval(-180)
            return (.offline(lastGood: BoardData(board: londonBridge(now: old), source: .liveNationalRail, fetchedAt: old, platformChanges: [:]), since: old), withArrivals)
        case .f07:
            return (.failed(Reason("upstream", detail: "HTTP 502")), withArrivals)
        case .f08:
            return (.loaded(BoardData(board: empty(now: now), source: .liveNationalRail, fetchedAt: now.addingTimeInterval(-10), platformChanges: [:])), withArrivals)
        case .f20:
            return (.loaded(BoardData(board: lb, source: .liveNationalRail, fetchedAt: now.addingTimeInterval(-30), platformChanges: change)), .baseline)
        }
    }

    static func model(_ f: LabFixture, now: Date, tab: BoardTab = .departures, expanded: Bool = false) -> BoardModel {
        var (s, caps) = state(f, now: now)
        // The Arrivals tab reads the arrivals board.
        if tab == .arrivals {
            let arr = londonBridgeArrivals(now: now)
            s = s.map { BoardData(board: $0.board.isArrivals || $0.board.rows.isEmpty ? $0.board : arr, source: $0.source,
                                  fetchedAt: $0.fetchedAt, platformChanges: [:]) }
        }
        return BoardModel.make(stationName: "London Bridge", isNationalRail: true, state: s, capabilities: caps,
                               tab: tab, filter: .all, expandedRowID: expanded ? "F05-1" : nil)
    }

    /// Find a board: favourites and nearby (no query), results, no match,
    /// search failed.
    static func find(now: Date, _ kind: FindKind = .idle) -> FindBoardModel {
        let found = [Station(id: "LBG", name: "London Bridge Rail Station", modes: ["national-rail", "tube"]),
                     Station(id: "HUBLBG", name: "London Bridge", modes: ["tube", "bus"])]
        switch kind {
        case .results:
            return FindBoardModel.make(query: "London Br", results: .loaded(found), favourites: [], nearby: [], favouriteIDs: [], now: now)
        case .noMatch:
            return FindBoardModel.make(query: "Zzz", results: .loaded([]), favourites: [], nearby: [], favouriteIDs: [], now: now)
        case .failed:
            return FindBoardModel.make(query: "London", results: .failed(Reason("upstream")), favourites: [], nearby: [], favouriteIDs: [], now: now)
        case .idle:
            break
        }
        return FindBoardModel.make(
            query: "", results: .empty(Reason("noQuery")),
            favourites: [Station(id: "LBG", name: "London Bridge", modes: ["national-rail", "tube"]),
                         Station(id: "CTN", name: "Charlton", modes: ["national-rail"])],
            nearby: [Station(id: "CTN", name: "Charlton", modes: ["national-rail"], distanceM: 320),
                     Station(id: "WCB", name: "Westcombe Park", modes: ["national-rail"], distanceM: 1100)],
            favouriteIDs: ["LBG", "CTN"], now: now)
    }
}
#endif
