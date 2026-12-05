import Foundation
import Application
import Domain

/// Live board from the London Commuter broker.
public struct BrokerBoardSource: BoardSource {
    private let baseURL: URL
    private let apiKey: String
    private let session: URLSession

    public init(baseURL: URL, apiKey: String, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.session = session
    }

    public func board(for station: StationID) async throws -> DepartureBoard {
        var request = URLRequest(url: baseURL.appendingPathComponent("v1/stations/\(station.value)/board"))
        request.setValue(apiKey, forHTTPHeaderField: "X-API-Key")
        request.setValue("2", forHTTPHeaderField: "X-Client-Contract")
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw BoardWireError.badStatus(http.statusCode)
        }
        return try JSONDecoder().decode(BoardWire.self, from: data).board(for: station)
    }
}
