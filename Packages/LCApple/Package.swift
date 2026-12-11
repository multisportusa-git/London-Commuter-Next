// swift-tools-version: 6.0
// Trial T2 (PREP, 10 Dec; T6 re-point M0: the iOS-only app layer moved to ../LCApp): v4 CommuterData -> Device; Chassis -> Presentation; templates and themes as Presentation plug-ins.
import PackageDescription
let ui: [Target.Dependency] = ["Presentation", .product(name: "Application", package: "LCCore"), .product(name: "Domain", package: "LCCore")]
let package = Package(
    name: "LCApple",
    platforms: [.iOS(.v17), .watchOS(.v10), .macOS(.v14)],
    products: [
        .library(name: "LCApple", targets: ["Device", "Presentation", "CommuterThemes", "LookFeature", "Composition"]),
        // Watch rehearsal (10 Dec): what the Watch app and its complication link; watchOS-safe targets only (no UIKit,
        // no MapKit, no Presentation). v4's equivalent was the CommuterWatchKit product.
        .library(name: "LCWatch", targets: ["WatchDevice", "WatchPresentation"]),
        // The mark shared by phone (LCApp's AppFeature), Watch and complication.
        .library(name: "BrandMark", targets: ["BrandMark"]),
    ],
    dependencies: [.package(path: "../LCCore"), .package(path: "../LCTestSupport")],  // rk: LCTestSupport for TestSupport only
    targets: [
        .target(name: "Device", dependencies: [.product(name: "Application", package: "LCCore"), .product(name: "Domain", package: "LCCore")],
                resources: [.copy("Resources/rail-track.json"), .copy("Resources/station-gazetteer.json")], swiftSettings: [.enableUpcomingFeature("MemberImportVisibility")]),
        .target(name: "Presentation", dependencies: [.product(name: "Application", package: "LCCore"), .product(name: "Domain", package: "LCCore")], swiftSettings: [.enableUpcomingFeature("MemberImportVisibility")]),
        // The slot skins Wayfinder, Convoy and Grid share (token-driven); the Traveler template falls back to them.
        .target(name: "TokenSkins", dependencies: ui, swiftSettings: [.enableUpcomingFeature("MemberImportVisibility")]),
        .target(name: "ThemeWayfinder", dependencies: ui + ["TokenSkins"], swiftSettings: [.enableUpcomingFeature("MemberImportVisibility")]),
        .target(name: "ThemeConvoy", dependencies: ui + ["TokenSkins"], resources: [.copy("Fonts")], swiftSettings: [.enableUpcomingFeature("MemberImportVisibility")]),
        .target(name: "ThemeGrid", dependencies: ui + ["TokenSkins"], resources: [.copy("Fonts")], swiftSettings: [.enableUpcomingFeature("MemberImportVisibility")]),
        .target(name: "TemplateLine", dependencies: ui, swiftSettings: [.enableUpcomingFeature("MemberImportVisibility")]),
        .target(name: "TemplateTraveler", dependencies: ui + ["TokenSkins"], swiftSettings: [.enableUpcomingFeature("MemberImportVisibility")]),
        .target(name: "LookFeature", dependencies: ui + ["CommuterThemes"], swiftSettings: [.enableUpcomingFeature("MemberImportVisibility")]),
        .target(name: "Composition", dependencies: ui + ["Device", "CommuterThemes", "LookFeature"], swiftSettings: [.enableUpcomingFeature("MemberImportVisibility")]),
        // Watch rehearsal (10 Dec). BrandMark: the mark shared by phone, Watch and complication (SwiftUI only).
        .target(name: "BrandMark", swiftSettings: [.enableUpcomingFeature("MemberImportVisibility")]),
        // The Watch's and complication's views (SwiftUI + WidgetKit view modifiers); Application and Domain only.
        .target(name: "WatchPresentation", dependencies: [.product(name: "Application", package: "LCCore"), .product(name: "Domain", package: "LCCore"), "BrandMark"], swiftSettings: [.enableUpcomingFeature("MemberImportVisibility")]),
        // The Watch's adapters: WCSession, App Group/defaults, WidgetKit provider and reload, wall clock.
        .target(name: "WatchDevice", dependencies: [.product(name: "Application", package: "LCCore"), .product(name: "Domain", package: "LCCore")], swiftSettings: [.enableUpcomingFeature("MemberImportVisibility")]),
        .target(name: "CommuterThemes", dependencies: ui + ["ThemeWayfinder", "ThemeConvoy", "ThemeGrid", "TemplateLine", "TemplateTraveler"], swiftSettings: [.enableUpcomingFeature("MemberImportVisibility")]),
        // The F4 reference theme (every slot boxed and labelled): for testing only, in no product, registry or picker (JB, 10 Dec).
        .target(name: "ThemeWireframe", dependencies: ui, path: "Tests/ThemeWireframe", swiftSettings: [.enableUpcomingFeature("MemberImportVisibility")]),
        .target(name: "TestSupport", dependencies: ui + [.product(name: "SourceTreeSupport", package: "LCTestSupport"), "Device", "LookFeature", "Composition", "CommuterThemes", "TokenSkins", "TemplateLine", "TemplateTraveler", "ThemeWireframe", "ThemeWayfinder", "ThemeConvoy", "ThemeGrid"], path: "Tests/TestSupport", swiftSettings: [.enableUpcomingFeature("MemberImportVisibility")]),
        .testTarget(name: "DataTests", dependencies: ui + ["Device", "LookFeature", "Composition", "CommuterThemes", "TokenSkins", "TemplateLine", "TemplateTraveler", "ThemeWireframe", "ThemeWayfinder", "ThemeConvoy", "ThemeGrid"] + ["TestSupport"], swiftSettings: [.enableUpcomingFeature("MemberImportVisibility")]),
        .testTarget(name: "AppLayerTests", dependencies: ui + ["Device", "LookFeature", "Composition", "CommuterThemes", "TokenSkins", "TemplateLine", "TemplateTraveler", "ThemeWireframe", "ThemeWayfinder", "ThemeConvoy", "ThemeGrid"] + ["TestSupport"], swiftSettings: [.enableUpcomingFeature("MemberImportVisibility")]),
        // R-INT (10 Dec): v4 CommuterCoreTests' device-side tests, on the Device layer (were parked in LCCore/Device_moved).
        .testTarget(name: "DeviceTests", dependencies: ["Device", "WatchDevice", "WatchPresentation", .product(name: "Application", package: "LCCore"), .product(name: "Domain", package: "LCCore"), "TestSupport"], swiftSettings: [.enableUpcomingFeature("MemberImportVisibility")]),
        // R-INT: v4's snapshot suite (rehearsal E)
        .testTarget(name: "SnapshotTests", dependencies: ui + ["Device", "LookFeature", "Composition", "CommuterThemes", "TokenSkins", "TemplateLine", "TemplateTraveler", "ThemeWireframe", "ThemeWayfinder", "ThemeConvoy", "ThemeGrid"] + ["TestSupport"],
                    resources: [.copy("Goldens")], swiftSettings: [.enableUpcomingFeature("MemberImportVisibility")]),
        .testTarget(name: "ReplayTests", dependencies: ui + ["Device", "LookFeature", "Composition", "CommuterThemes", "TokenSkins", "TemplateLine", "TemplateTraveler", "ThemeWireframe", "ThemeWayfinder", "ThemeConvoy", "ThemeGrid"] + ["TestSupport"], swiftSettings: [.enableUpcomingFeature("MemberImportVisibility")]),
    ]
)
