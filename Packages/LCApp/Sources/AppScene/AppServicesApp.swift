import Composition
import Domain
import Application
import Device
import AppDevice
import Foundation

extension AppServices {
    @MainActor static let app = AppServices(endpoint: BrokerEndpoint(
        baseURL: URL(string: BrokerConfig.baseURL)!,
        apiKeyHeader: BrokerConfig.apiKeyHeaderName,
        apiKey: BrokerConfig.apiKey))
}
