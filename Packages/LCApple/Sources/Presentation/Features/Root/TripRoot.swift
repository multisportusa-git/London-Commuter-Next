import Application
import Domain
import Foundation
import SwiftUI

/// The trip screen as the root's overlay draws it (moved out of TripRoot: Application holds no SwiftUI type).
public typealias TripScreenFactory = @MainActor (_ now: NowModel?, _ send: @escaping @MainActor (Intent) -> Void, _ close: @escaping @MainActor () -> Void) -> AnyView

/// What the shell gets from wiring the trip root: the root (Application state), its screen and look (Presentation).
@MainActor
public struct TripRootWiring {
    public let root: TripRoot
    public let screen: TripScreenFactory?
    public let look: (@MainActor () -> Look)?
    /// The look the trip screen is drawn in now (nil: a root built without wiring).
    public var screenLook: Look? { look?() }
    public init(root: TripRoot, screen: TripScreenFactory?, look: (@MainActor () -> Look)?) { self.root = root; self.screen = screen; self.look = look }
}

private struct TripScreenFactoryKey: EnvironmentKey { static let defaultValue: TripScreenFactory? = nil }
extension EnvironmentValues {
    public var tripScreenFactory: TripScreenFactory? {
        get { self[TripScreenFactoryKey.self] }
        set { self[TripScreenFactoryKey.self] = newValue }
    }
}

