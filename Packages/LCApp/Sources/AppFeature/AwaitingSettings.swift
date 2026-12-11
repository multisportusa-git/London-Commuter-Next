import Application
import Combine

// Application's stores are `@Observable`; the Settings pages still read these two as environment objects. Both reach the
// views below `AppRootView` either way and redraw through Observation. Delete this file, and the two `.environmentObject`
// lines in `AppRootView`, when Settings*.swift take them with `@Environment(Type.self)` (the AppSettings move).
extension CommuteStore: @retroactive ObservableObject {}
extension LandingConfig: @retroactive ObservableObject {}
