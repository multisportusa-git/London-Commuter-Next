import Application
import Foundation

/// The one network seam: tests replace it, the app uses `URLSession`.
public protocol HTTPTransport: Sendable {
    func data(for request: URLRequest) async throws -> (Data, URLResponse)
}

extension URLSession: HTTPTransport {}

/// Where the broker is and how to present the key. The key comes from the
/// app's build configuration (`BrokerConfig`); it is never logged.
public struct BrokerEndpoint: Sendable {
    public let baseURL: URL
    public let apiKeyHeader: String
    public let apiKey: String

    public init(baseURL: URL, apiKeyHeader: String, apiKey: String) {
        self.baseURL = baseURL
        self.apiKeyHeader = apiKeyHeader
        self.apiKey = apiKey
    }
}
