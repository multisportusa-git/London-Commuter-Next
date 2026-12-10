import Application
import Presentation
import Domain
import Foundation
import SwiftUI

/// The board the Look page's preview card draws (Change 217): three rows of Theme Lab's F05 London Bridge board, timed
/// from `now`, as a sample (`BoardModel.asSample()`: no freshness, so no theme prints "Live", an age or a state line),
/// drawn at a fixed instant, with "Sample, not live" on the card and under it. Release builds have no Theme Lab, so the
/// rows live here. A sample that doesn't decode gives nil and the page draws no preview card; it never traps.
enum LookPreviewSample {
    /// The preview card's text size (R401): a normal one, so a rider at an accessibility size sees the look drawn
    /// whole, not the Chassis accessible fallback squeezed into the card's fixed height (blank band, broken words).
    static let dynamicTypeSize: DynamicTypeSize = .large

    static let stationName = "London Bridge"

    static func model(now: Date) -> BoardModel? {
        guard let board = board(now: now) else { return nil }
        let data = BoardData(board: board, source: .timetable, fetchedAt: now, platformChanges: [:])
        return BoardModel.make(stationName: stationName, isNationalRail: true, state: .loaded(data), capabilities: .baseline,
                               tab: .departures, filter: .all, expandedRowID: nil).asSample()
    }

    static func board(now: Date) -> BoardWire? {
        let f = ISO8601DateFormatter()
        f.timeZone = Clock.london
        f.formatOptions = [.withInternetDateTime]
        func t(_ m: Double) -> String { f.string(from: now.addingTimeInterval(m * 60)) }
        let rows: [[String: Any]] = [
            ["mode": "national-rail", "secondsToArrive": 0, "line": "Thameslink", "operator": "Thameslink", "operatorCode": "TL",
             "platform": "5", "destination": "Brighton", "scheduledAt": t(2), "expectedAt": t(2), "status": "On time",
             "serviceId": "LOOK-1", "directionEstimate": "Southbound", "destinations": [["name": "Brighton", "crs": "BTN"]]],
            ["mode": "national-rail", "secondsToArrive": 0, "line": "Southeastern", "operator": "Southeastern", "operatorCode": "SE",
             "platform": "3", "destination": "Dartford", "scheduledAt": t(4), "expectedAt": t(8), "status": "Delayed",
             "serviceId": "LOOK-2", "directionEstimate": "Eastbound", "destinations": [["name": "Dartford", "crs": "DFD"]]],
            ["mode": "national-rail", "secondsToArrive": 0, "line": "Thameslink", "operator": "Thameslink", "operatorCode": "TL",
             "platform": "4", "destination": "Cambridge", "scheduledAt": t(6), "expectedAt": t(6), "status": "On time",
             "serviceId": "LOOK-3", "directionEstimate": "Northbound", "destinations": [["name": "Cambridge", "crs": "CBG"]]],
        ]
        let json: [String: Any] = ["board": "departures", "generatedAt": t(0), "rows": rows, "messages": []]
        do {
            let data = try JSONSerialization.data(withJSONObject: json)
            return try JSONDecoder().decode(BoardWire.self, from: data)
        } catch {
            return nil
        }
    }
}
