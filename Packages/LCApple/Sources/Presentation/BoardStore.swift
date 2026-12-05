import Foundation
import Observation
import Application
import Domain

/// Holds the screen's state and asks the use case for it. No rules here: wording and ordering are Application's.
@MainActor @Observable
public final class BoardStore {
    public private(set) var state: BoardScreenState = .loading
    private let show: ShowDepartureBoard
    private let station: StationID
    private let title: String

    public init(show: ShowDepartureBoard, station: StationID, title: String) {
        self.show = show
        self.station = station
        self.title = title
    }

    public func load() async {
        state = await show(station, title: title)
    }
}
