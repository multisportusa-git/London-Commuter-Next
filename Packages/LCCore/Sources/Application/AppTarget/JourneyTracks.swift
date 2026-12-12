import Domain
import Foundation

/// The track a planned ride is drawn on: the rail network shipped with the app, else a line's own track from the broker.
public struct JourneyTracks: Sendable {
    private let broker: any BrokerAPI
    private let network: RailNetwork?

    public init(broker: any BrokerAPI, network: RailNetwork?) {
        self.broker = broker; self.network = network
    }

    /// A rail leg's track from the shipped network, if it covers every stretch. `points`: the leg's stations, boarding
    /// to alighting.
    public func shipped(_ leg: JourneyLeg, points: [Coordinate?]) -> [Coordinate]? {
        guard leg.mode != "bus", !leg.isWalking, points.count > 1, let network else { return nil }
        var ids = [String?](repeating: nil, count: points.count)
        ids[0] = leg.fromId
        ids[ids.count - 1] = leg.toId
        let run = network.track(ids: ids, coordinates: points)
        return run.onTrack == run.stretches && run.path.count > 1 ? run.path : nil
    }

    /// A leg on a TfL line (Underground, Overground, DLR, Elizabeth line, tram, bus) is drawn on that line's own track,
    /// from the broker's line sequence (Change 57). National Rail has none: the broker knows its stations (TfL, the
    /// NaPTAN rail table) but not its track. nil: none to be had, or the task was cancelled.
    public func fetched(_ leg: JourneyLeg, points: [Coordinate?]) async -> [Coordinate]? {
        let name = leg.lineName?.isEmpty == false ? leg.lineName! : leg.label
        let mode = leg.mode ?? ""
        if mode == "bus" {
            // A bus leg: TfL's route line follows the road.
            guard let lineId = leg.lineId ?? Optional(name.lowercased()), let stationId = leg.fromId, !stationId.isEmpty,
                  let sequence = try? await broker.fetchLineSequence(lineId: lineId, stationId: stationId,
                                                                     towards: leg.to.map(lcDisplayName)),
                  !Task.isCancelled else { return nil }
            let track = (sequence.path ?? []).compactMap { p -> Coordinate? in
                p.count == 2 ? Coordinate(latitude: p[0], longitude: p[1]) : nil
            }
            guard let a = points.first.flatMap({ $0 }), let b = points.last.flatMap({ $0 }) else { return nil }
            return RouteGeometry.trackPiece(track, from: a, to: b, calls: points.compactMap { $0 })
        }
        // Rail sent as station-to-station chords (TfL's line shape is only the stations too): ask the planner for this
        // leg's two stations and take a journey whose track passes its calls in order. On National Rail any operator will
        // do: they share the rails (Change 100; the 13 Oct Thameslink was drawn off the track JB's GPS was on).
        guard let from = leg.fromId, !from.isEmpty, let to = leg.toId, !to.isEmpty,
              let routes = try? await broker.fetchJourneyRoutes(from: from, to: to, modes: RailTrack.plannerMode(mode)),
              !Task.isCancelled else { return nil }
        return RailTrack.pick(routes: routes, lineId: TfLLine.id(for: name), lineName: name,
                              stations: points, sameLine: mode != "national-rail")
    }
}
