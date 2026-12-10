import Domain
import Application
import SwiftUI

/// T6: the device services v4's app-target screens called directly, handed in by the composition root as SwiftUI
/// environment values. Defaults do nothing (previews).
private struct WeatherSourceKey: EnvironmentKey { static let defaultValue: any WeatherSource = NoWeather() }

extension EnvironmentValues {
    public var weatherSource: any WeatherSource {
        get { self[WeatherSourceKey.self] }
        set { self[WeatherSourceKey.self] = newValue }
    }
}
