import Application
import Domain
import SwiftUI

/// The station list shipped in the app, handed down by the shell (Device loads it; Presentation never reads a file).
private struct StationGazetteerKey: EnvironmentKey { static let defaultValue: StationGazetteer? = nil }
extension EnvironmentValues {
    public var stationGazetteer: StationGazetteer? {
        get { self[StationGazetteerKey.self] }
        set { self[StationGazetteerKey.self] = newValue }
    }
}
