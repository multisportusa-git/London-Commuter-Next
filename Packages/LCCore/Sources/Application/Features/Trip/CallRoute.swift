import Domain
import Foundation

// L2 defect F1 (recorded ride 2026-10-12_221639-Northern): the broker's line sequence for a station can be a branch the
// rider's train does not run on. From London Bridge (`HUBLBG`) the Northern line sequence came back as the Charing Cross
// branch (stationIndex -1: London Bridge not on it) while the train ran via Bank. The trip then had no route before
// boarding (no stop list, no worked-out bound), and on board its list was the calls cut to that branch: "Euston, the next
// stop", with London Bridge ("You board here") and Bank, Moorgate, Old Street, Angel and King's Cross gone.
// Standing rule: a route is built from the data there is. A sequence that does not name the boarding stop is never the
// leg's route; the train's own calls are: the boarding stop, then the calls in order, then (when the calls end on the
// line's sequence and the front display, if any, is on it) the rest of that line the way the calls go, so stops past
// TfL's horizon are still there, without a time. The boarding stop is never dropped.

enum CallRoute {
    /// Within this of the first call's time the boarding stop may still come first (the row's minute and TfL's call
    /// time are rounded differently).
    static let boardingSlack: TimeInterval = 60

    /// Modes whose run has its own calls (TfL's vehicle feed): only these can build a route from them. A DLR train (no
    /// vehicle id) is followed station by station on the line's sequence, as before.
    static func mayBuild(_ leg: TripPlanLeg) -> Bool {
        [.tube, .bus, .tram, .overground, .elizabethLine].contains(leg.mode)
    }

    static func isBus(_ leg: TripPlanLeg) -> Bool { [.bus, .replacementBus].contains(leg.mode) }

    /// The sequence names the boarding stop by its id.
    static func names(_ sequence: LineSequence, board: StopRef) -> Bool {
        !board.id.isEmpty && sequence.stations.contains { $0.id == board.id }
    }

    /// A hub boarding id ("HUBLBG") that the sequence lists only under its station's own id ("940GZZLULNB", "London Bridge
    /// Underground Station"): that one station takes the hub's id, so the leg boards on the line (the train's calls at the
    /// station's id are then that stop, `VehicleRunTracker.sameStationIds`). nil when the board is no hub, the sequence
    /// already names it, or the place is on the line zero times or more than once.
    static func aliasingHubBoard(_ sequence: LineSequence, board: StopRef) -> LineSequence? {
        guard board.id.uppercased().hasPrefix("HUB"), !names(sequence, board: board) else { return nil }
        let key = TripPlan.placeKey(board.name)
        guard !key.isEmpty else { return nil }
        let matches = sequence.stations.indices.filter { TripPlan.placeKey(sequence.stations[$0].name) == key }
        guard matches.count == 1, let i = matches.first else { return nil }
        var stations = sequence.stations
        let s = stations[i]
        stations[i] = LineStation(id: board.id, name: s.name, lat: s.lat, lon: s.lon, chainage: s.chainage)
        return LineSequence(lineId: sequence.lineId, lineName: sequence.lineName, direction: sequence.direction, stations: stations,
                            stationIndex: i, path: sequence.path)
    }

    static func date(_ s: String) -> Date? { DepartureFormatting.date(fromISO8601: s).flatMap { $0.isFiniteInstant ? $0 : nil } }

    /// The leg's route from its run's calls (see the header). `line` is the line's sequence that does not name the
    /// boarding stop (another branch), used only for the stops after the calls and for places. nil when the calls can't
    /// say it: no call with a readable time; calls that don't list the boarding stop while its time is after their first
    /// call's and the rider is not on board (a train still to come that names its stops ahead of ours is no route); or a
    /// front display (`towards`) the line names that the route never reaches (calls going the other way).
    static func build(line: LineSequence?, calls: [VehicleCall], leg: TripPlanLeg, departure: Date?, riding: Bool, network: RailNetwork?) -> LineSequence? {
        let board = leg.board
        guard !board.id.isEmpty else { return nil }
        let bus = isBus(leg)
        let boardKey = TripPlan.placeKey(board.name)
        // A bus stop's name is also the stop across the road's: by id only.
        func isBoard(_ c: VehicleCall) -> Bool {
            c.stopId == board.id || (!bus && !boardKey.isEmpty && TripPlan.placeKey(c.stopName) == boardKey)
        }
        // This trip's calls: in order, with a readable time, until a stop is listed again (the vehicle's next trip).
        var run: [VehicleCall] = []
        var seenIds = Set<String>()
        for c in calls {
            guard date(c.expectedAt) != nil else { continue }
            guard seenIds.insert(c.stopId).inserted else { break }
            run.append(c)
        }
        let ahead: [VehicleCall]
        var boardingCall: VehicleCall?
        if let k = run.firstIndex(where: isBoard) {
            boardingCall = run[k]
            ahead = Array(run[(k + 1)...])
        } else {
            // The calls start beyond the boarding stop (the train has left it): it comes first when the times say so.
            guard let first = run.first.flatMap({ date($0.expectedAt) }) else { return nil }
            guard riding || (departure.map { $0 <= first.addingTimeInterval(boardingSlack) } ?? false) else { return nil }
            ahead = run
        }
        guard !ahead.isEmpty else { return nil }

        let lineStations = line?.stations ?? []
        var index: [String: Int] = [:]
        for (i, s) in lineStations.enumerated() where index[s.id] == nil { index[s.id] = i }
        func networkPlace(_ id: String?) -> Coordinate? { place(id, bus: bus, network: network) }
        // Positions along another branch's path mean nothing on this route: no chainage (and no path below).
        func station(_ id: String, _ name: String) -> LineStation {
            if let i = index[id] { let s = lineStations[i]; return LineStation(id: s.id, name: s.name, lat: s.lat, lon: s.lon) }
            let p = networkPlace(id)
            return LineStation(id: id, name: name, lat: p?.latitude, lon: p?.longitude)
        }
        let boardPlace: (Double, Double)? = {
            if let lat = board.latitude, let lon = board.longitude, Coordinate(latitude: lat, longitude: lon).isUsablePlace {
                return (lat, lon)
            }
            return networkPlace(boardingCall?.stopId ?? board.id).map { ($0.latitude, $0.longitude) }
        }()
        var stations = [LineStation(id: board.id, name: board.name, lat: boardPlace?.0, lon: boardPlace?.1)]
        var ids: Set<String> = [board.id]
        for c in ahead where !isBoard(c) && ids.insert(c.stopId).inserted { stations.append(station(c.stopId, c.stopName)) }

        // The rest of the line after the last call, the way the calls go along it: only when two calls on it say the way.
        // One call on another branch's line says nothing (a southbound train's Kennington, with the front display's name on
        // one side, would run the route on to Edgware). Review of #504: only when the last call is itself on the line (a
        // High Barnet train leaves it after Camden Town), and never for a front display the line does not name (a High
        // Barnet train whose calls stop at Camden Town is not run on to Edgware).
        let placed = ahead.compactMap { index[$0.stopId] }
        var way: Int?
        if placed.count >= 2, placed[placed.count - 2] != placed[placed.count - 1] {
            way = placed[placed.count - 1] > placed[placed.count - 2] ? 1 : -1
        }
        let towardsKey = leg.towards.map(TripPlan.placeKey) ?? ""
        let runsOn = towardsKey.isEmpty || lineStations.contains { TripPlan.placeKey($0.name) == towardsKey }
        if let way, runsOn, let lastCall = ahead.last, let last = index[lastCall.stopId] {
            var i = last + way
            while lineStations.indices.contains(i) {
                let s = lineStations[i]
                if ids.insert(s.id).inserted { stations.append(LineStation(id: s.id, name: s.name, lat: s.lat, lon: s.lon)) }
                i += way
            }
        }
        guard stations.count > 1 else { return nil }
        // Never a route the other way: a front display the line or the calls name must be on it.
        if let towards = leg.towards.map(TripPlan.placeKey), !towards.isEmpty {
            let named = lineStations.contains { TripPlan.placeKey($0.name) == towards } || run.contains { TripPlan.placeKey($0.stopName) == towards }
            if named, !stations.dropFirst().contains(where: { TripPlan.placeKey($0.name) == towards }) { return nil }
        }
        return LineSequence(lineId: line?.lineId ?? leg.line?.id ?? "", lineName: line?.lineName ?? leg.line?.name ?? "",
                            direction: line?.direction ?? "", stations: stations, stationIndex: 0, path: nil)
    }

    /// A rail station's place from the rail network (never a bus stop: its id is not there).
    static func place(_ id: String?, bus: Bool, network: RailNetwork?) -> Coordinate? {
        guard !bus, let network, let id, let i = network.station(id: id, coordinate: nil) else { return nil }
        return network.stations[i].coordinate
    }

    /// A route built from calls, with the stops a later answer lists beyond its last one appended (indices never move:
    /// the tracker's places stay right), each with its place as `build` gives one. nil when the answer adds nothing or
    /// does not run on from the route's end.
    static func extending(_ route: LineSequence, with calls: [VehicleCall], bus: Bool = false, network: RailNetwork?) -> LineSequence? {
        guard let end = route.stations.last, let k = calls.lastIndex(where: { $0.stopId == end.id }) else { return nil }
        var ids = Set(route.stations.map(\.id))
        var stations = route.stations
        for c in calls[(k + 1)...] {
            guard date(c.expectedAt) != nil else { continue }
            guard ids.insert(c.stopId).inserted else { break }
            let p = place(c.stopId, bus: bus, network: network)
            stations.append(LineStation(id: c.stopId, name: c.stopName, lat: p?.latitude, lon: p?.longitude))
        }
        guard stations.count > route.stations.count else { return nil }
        return LineSequence(lineId: route.lineId, lineName: route.lineName, direction: route.direction, stations: stations,
                            stationIndex: route.stationIndex, path: route.path)
    }
}
