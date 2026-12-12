@testable import AppScene
import AppDevice
import AppFeature
import Application
import Composition
import Device
import Domain
import Foundation
import LookFeature
import Testing

/// The scene root: it builds its graph once, from the real adapters, and hands the screens one set of values over it.
/// Nothing here asks the network, the GPS, WeatherKit or the shop: those are asked when a screen is shown.
@MainActor @Suite struct RootTests {
    @Test func theSceneBuildsTheGraphAndInstallsItsValues() throws {
        _ = LondonCommuterScene()
        let graph = AppGraph.shared
        let values = try #require(ambient as? LiveAmbient, "the root installs its own values")
        #expect(values.stores === graph.values.stores && values.recorder === graph.values.recorder, "one set of stores")
        #expect(values.watch === graph.watch.relay, "the screens' Watch link is the adapter's")
        #expect(values.counter === AppServices.app.counter, "one request counter")
        #expect(values.liveLook === LiveLook.shared && values.shop === ShopStore.shared)
        // The clock the screens read is the real one, not a pinned or a zero one.
        let before = Date(), read = ambient.now(), after = Date()
        #expect(before <= read && read <= after)
        #expect(URL(string: values.settingsURLString)?.scheme == "app-settings")
        // A second scene value shares the graph (a second install would stop the process).
        _ = LondonCommuterScene()
        #expect(AppGraph.shared === graph)
    }
}
