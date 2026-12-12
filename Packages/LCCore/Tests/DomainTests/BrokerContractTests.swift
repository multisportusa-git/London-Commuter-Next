import Foundation
import Testing
@testable import Domain

// F5: the broker and the app agree on the wire. The files in
// Fixtures/broker are recorded by the broker repo's Go tests from real handler
// output and copied by Tools/broker_contract.sh; here the app's own models
// decode them, at both contract levels (broker/2 is the current one). A new Go fixture without a decode below fails
// `everyFixtureIsDecoded`.

private func fixture(_ name: String) throws -> Data {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures/broker"),
                           "missing Fixtures/broker/\(name).json")
    return try Data(contentsOf: url)
}

private func decode<T: Decodable>(_ type: T.Type, _ name: String) throws -> T {
    try JSONDecoder().decode(T.self, from: fixture(name))
}

/// Every fixture name and the model that decodes it.
private let decoders: [String: @Sendable (String) throws -> Void] = [
    "status": { _ = try decode(BrokerStatus.self, $0) },
    "arrivals-tfl": { _ = try decode([Departure].self, $0) },
    "arrivals-bus": { _ = try decode([Departure].self, $0) },
    "arrivals-rail": { _ = try decode([Departure].self, $0) },
    "arrivals-empty": { _ = try decode([Departure].self, $0) },
    "disruptions-tfl": { _ = try decode([Disruption].self, $0) },
    "disruptions-rail": { _ = try decode([Disruption].self, $0) },
    "line-sequence": { _ = try decode(LineSequence.self, $0) },
    "vehicle-calls": { _ = try decode([VehicleCall].self, $0) },
    "rail-calls": { _ = try decode([RailCall].self, $0) },
    "stations-search": { _ = try decode([Station].self, $0) },
    "stations-nearby": { _ = try decode([Station].self, $0) },
    "journey": { _ = try decode([JourneyRoute].self, $0) },
    "fare": { _ = try decode(JourneyFare.self, $0) },
    "board-rail": { _ = try decode(BoardWire.self, $0) },
    "board-rail-arrivals": { _ = try decode(BoardWire.self, $0) },
    "board-tfl": { _ = try decode(BoardWire.self, $0) },
    "board-bus": { _ = try decode(BoardWire.self, $0) },
    // Change 105 (data at the source).
    "board-hub": { _ = try decode(BoardWire.self, $0) },
    "line-sequence-dlr-branch": { _ = try decode(LineSequence.self, $0) },
    "journey-no-journey": { _ = try decode([String: String].self, $0) },
    // Change 196 (R39): `GET /v1/lines/status`.
    "lines-status": { _ = try decode([LineStatusWire].self, $0) },
]

@Suite("Broker contract (F5)")
struct BrokerContractTests {
    @Test func everyFixtureIsDecoded() throws {
        let folder = try #require(Bundle.module.url(forResource: "broker", withExtension: nil, subdirectory: "Fixtures"))
        for level in ["", "2/"] {
            let names = try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent(level).path)
                .filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) }
            #expect(Set(names) == Set(decoders.keys), "fixtures and decoders differ")
            for name in names.sorted() {
                let decodeFixture = try #require(decoders[name]) // two lines: one expression crashes Swift 6.4's type checker
                try decodeFixture(level + name)
            }
        }
    }

    @Test func status() throws {
        let s = try decode(BrokerStatus.self, "status")
        #expect(s.status == "ok")
        #expect(s.apiVersion == BrokerContract.apiVersion)
        #expect(s.has(.arrivals) && s.has(.fares) && s.has(.callingPoints) && s.has(.routeGeometry))
        // Change 196 (R39): the broker serves line status (`/v1/lines/status`).
        #expect(s.has(.lineStatus) && !s.has(.reasons) && !s.capabilities.contains(.unknown))
        #expect(s.has(.directionLabel) && s.has(.plannerStopIds))
        // The fixed list: the baseline older brokers are assumed to have, plus the Station Board (S3.0). The rail
        // extras (coaches, reasons, arrivalsBoard) are learned live and are not in this fixture.
        // Change 105 adds the data-at-the-source capabilities (rail's board-hub-rail is learned with the rail key).
        #expect(Set(s.capabilities) == Set(BrokerStatus.baselineCapabilities + [.board, .directionLabel, .plannerStopIds, .plannerNoJourney, .boardHubBuses, .lineSequenceBranch, .clientContract2, .boardStopStatus, .rowTimeBasis, .unknownStop404, .lineStatus,
                                                                                  .arrivalsUnavailableModes, .tubeVia]))
        #expect(BrokerStatus.from(statusBody: try fixture("status")) == s)
    }

    @Test func lineStatusCarriesTheDiversion() throws {
        let list = try decode([LineStatusWire].self, "lines-status")
        let bus380 = try #require(list.first { $0.lineId == "380" })
        #expect(bus380.isGoodService == false && bus380.severityDescription == "Special Service" && bus380.reason?.isEmpty == false)
        #expect(list.first { $0.lineId == "486" }?.isGoodService == true)
    }

    @Test func emptyBoardIsAnEmptyArray() throws {
        #expect(try decode([Departure].self, "arrivals-empty").isEmpty)
    }

    @Test func tflArrivals() throws {
        let d = try decode([Departure].self, "arrivals-tfl")
        #expect(d.map(\.secondsToArrive) == [60, 210])
        #expect(d[0].platform == "2" && d[0].direction == "Eastbound" && d[0].directionAbbreviation == "EB")
        #expect(d[0].wireMode == .tube && d[0].vehicleId == "305" && d[0].currentLocation == "At Canary Wharf")
        #expect(d[0].scheduledAt == d[0].expectedAt && d[0].operatorName == nil && d[0].serviceId == nil)
        let bus = try decode([Departure].self, "arrivals-bus")
        #expect(bus.first?.wireMode == .bus && bus.first?.destination == "North Greenwich")
    }

    @Test func railArrivals() throws {
        let d = try decode([Departure].self, "arrivals-rail")
        #expect(d.allSatisfy { $0.wireMode == .nationalRail && $0.serviceId != nil && $0.operatorName != nil })
        #expect(d.map(\.status) == ["On time", "Delayed", "Cancelled"])
        let delayed = d[1]
        #expect(delayed.scheduledAt != delayed.expectedAt)
        #expect(DepartureFormatting.date(fromISO8601: delayed.expectedAt) != nil)
    }

    @Test func disruptions() throws {
        #expect(try decode([Disruption].self, "disruptions-tfl").first?.category == "RealTime")
        #expect(try decode([Disruption].self, "disruptions-rail").map(\.category) == ["Delay", "Alert", "Cancellation"])
    }

    @Test func lineSequence() throws {
        let s = try decode(LineSequence.self, "line-sequence")
        #expect(s.stationIndex == 1 && s.stations[1].name == "Charlton House")
        #expect(s.stations.allSatisfy { $0.chainage != nil && $0.coordinate != nil })
        #expect((s.path?.count ?? 0) >= 2 && s.path?.allSatisfy { $0.count == 2 } == true)
    }

    @Test func dataAtTheSource() throws {
        // directionLabel: every member present, null when unknown.
        let hub = try decode(BoardWire.self, "board-hub")
        #expect(hub.rows.filter { $0.wireMode == .dlr }.count == 6)
        #expect(hub.rows.contains { $0.wireMode == .nationalRail })
        #expect(hub.messages.isEmpty || hub.rows.isEmpty == false)
        let seq = try decode(LineSequence.self, "line-sequence-dlr-branch")
        #expect(seq.stations.map(\.id)[seq.stationIndex] == "940GZZDLWHM")
        let none = try decode([String: String].self, "journey-no-journey")
        #expect(none["error"] == "no_journey" && none["reason"]?.isEmpty == false)
    }

    @Test func calls() throws {
        let v = try decode([VehicleCall].self, "vehicle-calls")
        #expect(v.map(\.stopName) == ["Charlton House", "Shooters Hill Police Station"])
        let r = try decode([RailCall].self, "rail-calls")
        #expect(r.map(\.name) == ["Charlton", "Woolwich Dockyard", "Woolwich Arsenal"])
        #expect(r[0].actualTime != nil && r[2].actualTime == nil)
    }

    @Test func stations() throws {
        let search = try decode([Station].self, "stations-search")
        #expect(search.map(\.id) == ["HUBLBG", "LBG"] && search.allSatisfy { $0.distanceM == nil })
        let nearby = try decode([Station].self, "stations-nearby")
        #expect(nearby.allSatisfy { $0.distanceM != nil && $0.coordinate != nil && $0.stationKind != nil })
        #expect(nearby.contains { $0.stationKind == .busStop })
        #expect(nearby.contains { $0.stationKind == .pier && $0.wireModes == [.riverBus] })
        #expect(!nearby.contains { $0.stationKind == .unknown || $0.wireModes?.contains(.unknown) == true })
    }

    @Test func journeyAndFare() throws {
        let j = try #require(try decode([JourneyRoute].self, "journey").first)
        #expect(j.durationMinutes == 17 && j.legs.map(\.wireMode) == [.walking, .nationalRail])
        // The planned boarding time is London time (R251: older contract levels keep TfL's offset-less strings).
        #expect(j.plannedBoarding == ISO8601DateFormatter().date(from: "2026-10-12T07:04:00Z"))
        let rail = j.legs[1]
        #expect(rail.lineName == "Southeastern" && rail.stops?.count == rail.stopCoords?.count)
        #expect(rail.coordinates.count == 3 && rail.directionAbbreviation.hasPrefix("["))
        #expect(j.fare?.shortText == "£4.60" && j.fare?.match == nil)
        let f = try decode(JourneyFare.self, "fare")
        #expect(f.totalPence == 460 && f.match == "exact" && f.detailText == "Peak · off-peak £3.70 · zones 1-3")
    }
}

@Suite("Tolerant wire decoding")
struct TolerantDecodingTests {
    @Test func unknownCapabilityAndExtraFields() throws {
        let json = #"{"status":"ok","apiVersion":"2","capabilities":["arrivals","teleport"],"region":"europe-west2"}"#
        let s = try JSONDecoder().decode(BrokerStatus.self, from: Data(json.utf8))
        #expect(s.capabilities == [.arrivals, .unknown] && s.has(.arrivals) && !s.has(.fares))
    }

    @Test func unknownModeAndKindDoNotFailTheResponse() throws {
        let dep = #"[{"line":"IFS Cloud","mode":"gondola","platform":"","destination":"Royal Docks","expectedAt":"2026-10-12T07:00:00Z","secondsToArrive":30,"coaches":4}]"#
        let d = try JSONDecoder().decode([Departure].self, from: Data(dep.utf8))
        #expect(d[0].wireMode == .unknown && d[0].mode == "gondola" && d[0].scheduledAt == d[0].expectedAt)
        let st = #"[{"id":"X","name":"Somewhere","modes":["tube","hovercraft"],"kind":"heliport"}]"#
        let s = try JSONDecoder().decode([Station].self, from: Data(st.utf8))
        #expect(s[0].wireModes == [.tube, .unknown] && s[0].stationKind == .unknown)
    }

    @Test func olderBrokerStatusFallsBackToBaseline() {
        // Every rollback revision (00031, 00036, 00037) answers plain "ok".
        let s = BrokerStatus.from(statusBody: Data("ok".utf8))
        #expect(s == .baseline && s.apiVersion == "0" && s.has(.arrivals) && s.has(.fares) && !s.has(.lineStatus))
    }

    @Test func unknownModesAndKindsDecodeThroughJSON() throws {
        let modes = try JSONDecoder().decode([WireMode].self, from: Data(#"["tube","national-rail","gondola"]"#.utf8))
        #expect(modes == [.tube, .nationalRail, .unknown])
        let kinds = try JSONDecoder().decode([StationKind].self, from: Data(#"["bus-stop","pier","heliport"]"#.utf8))
        #expect(kinds == [.busStop, .pier, .unknown])
    }

    @Test func knownValuesRoundTrip() throws {
        for mode in [WireMode.elizabethLine, .riverBus, .nationalRail, .cableCar, .dlr] {
            let data = try JSONEncoder().encode(mode)
            #expect(try JSONDecoder().decode(WireMode.self, from: data) == mode)
        }
        #expect(WireMode(wire: "elizabeth-line") == .elizabethLine)
        #expect(StationKind(wire: "bus-station") == .busStation)
    }

    // S3.0 board parity (spec section 6), as the app receives it.
    @Test func railBoard() throws {
        let b = try decode(BoardWire.self, "board-rail")
        #expect(!b.isArrivals && b.servicesUnavailable == nil)
        #expect(b.messages.map(\.category) == ["station", "train"])
        let divided = try #require(b.rows.first { $0.destinations?.count == 2 })
        #expect(divided.destinations?[1].via == "via Gravesend")
        #expect(divided.coaches == 8 && divided.uncertainty == "Delay" && divided.operatorCode == "TL")
        #expect(divided.delayReason?.hasSuffix("near Lewisham") == true)
        let noEstimate = try #require(b.rows.first { $0.serviceId == "202610127100004" })
        #expect(noEstimate.status == "Delayed" && noEstimate.expectedAt.isEmpty && noEstimate.platform.isEmpty)
        let cancelled = try #require(b.rows.first { $0.status == "Cancelled" })
        #expect(cancelled.cancelReason?.isEmpty == false)
        #expect(b.rows.first?.callingPoints?.map(\.name) == ["Westcombe Park", "London Bridge", "London Cannon Street"])
        #expect(b.rows.contains { $0.wireMode == .replacementBus && $0.startsHere == true })
        #expect(b.rows.allSatisfy { $0.directionEstimate != nil })
    }

    @Test func arrivalsAndTflBoards() throws {
        let a = try decode(BoardWire.self, "board-rail-arrivals")
        #expect(a.isArrivals && a.rows.contains { $0.terminatesHere == true })
        #expect(a.rows.first?.origins?.first?.name == "London Cannon Street")
        let t = try decode(BoardWire.self, "board-tfl")
        // Every row carries a direction: official, or estimated where TfL gave none.
        #expect(t.rows.allSatisfy { !($0.direction ?? "").isEmpty || $0.directionEstimate != nil })
        #expect(t.rows.contains { ($0.direction ?? "").isEmpty && $0.directionEstimate == "Northbound" })
        #expect(t.messages.count == 1)
        let bus = try decode(BoardWire.self, "board-bus")
        #expect(bus.rows.first?.directionEstimate == "Westbound")
    }
}
