import Application
import Domain
import SwiftUI


private struct ChassisMapFeedKey: EnvironmentKey {
    static let defaultValue: (any ChassisMapFeed)? = nil
}

extension EnvironmentValues {
    /// The map feed (nil unless the composition root sets one: then no screen has a map).
    public var chassisMapFeed: (any ChassisMapFeed)? {
        get { self[ChassisMapFeedKey.self] }
        set { self[ChassisMapFeedKey.self] = newValue }
    }
}

extension View {
    /// Sets the map feed for everything below (the composition root does this once).
    public func chassisMapFeed(_ feed: (any ChassisMapFeed)?) -> some View { environment(\.chassisMapFeed, feed) }
}
