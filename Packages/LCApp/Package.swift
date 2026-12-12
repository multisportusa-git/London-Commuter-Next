// swift-tools-version: 6.0
// T6 re-point M0 (PREP, 10 Dec): v4's app-target layer (views, device adapters, scene wiring) as its own iOS-only package.
// It imports UIKit / WatchConnectivity / WeatherKit, so it sits outside LCApple, whose `swift build --build-tests` runs on
// macOS (as v4's CommuterKit did: v4 never compiled its app target for the Mac test host).
import PackageDescription
let ui: [Target.Dependency] = [.product(name: "LCApple", package: "LCApple"), .product(name: "Application", package: "LCCore"), .product(name: "Domain", package: "LCCore")]
let package = Package(
    name: "LCApp",
    platforms: [.iOS(.v17)],
    products: [.library(name: "LCApp", targets: ["AppFeature", "AppDevice", "AppScene"])],
    dependencies: [.package(path: "../LCCore"), .package(path: "../LCApple")],
    targets: [
        .target(name: "AppDevice", dependencies: ui, swiftSettings: [.enableUpcomingFeature("MemberImportVisibility"), .swiftLanguageMode(.v5)]),
        .target(name: "AppFeature", dependencies: ui + [.product(name: "BrandMark", package: "LCApple")], swiftSettings: [.enableUpcomingFeature("MemberImportVisibility"), .swiftLanguageMode(.v5)]),
        .target(name: "AppScene", dependencies: ui + ["AppFeature", "AppDevice"], swiftSettings: [.enableUpcomingFeature("MemberImportVisibility")]),
        // The suite `app` (Tools/suites.sh), on a simulator: one test target per layer, each naming only what its layer may.
        .testTarget(name: "AppDeviceTests", dependencies: ["AppDevice", .product(name: "LCApple", package: "LCApple"), .product(name: "Application", package: "LCCore"), .product(name: "Domain", package: "LCCore")], swiftSettings: [.enableUpcomingFeature("MemberImportVisibility"), .swiftLanguageMode(.v5)]),
        .testTarget(name: "AppFeatureTests", dependencies: ui + ["AppFeature", .product(name: "BrandMark", package: "LCApple")], swiftSettings: [.enableUpcomingFeature("MemberImportVisibility"), .swiftLanguageMode(.v5)]),
        .testTarget(name: "AppSceneTests", dependencies: ui + ["AppScene", "AppFeature", "AppDevice"], swiftSettings: [.enableUpcomingFeature("MemberImportVisibility"), .swiftLanguageMode(.v5)]),
    ]
)
