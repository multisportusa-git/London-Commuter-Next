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
                resources: [.copy("Resources/rail-track.json"), .copy("Resources/station-gazetteer.json")]),
        .target(name: "Presentation", dependencies: [.product(name: "Application", package: "LCCore"), .product(name: "Domain", package: "LCCore")]),
        .target(name: "ThemeWireframe", dependencies: ui),
        .target(name: "TemplateCommuter", dependencies: ui),
        .target(name: "ThemeWayfinder", dependencies: ui + ["TemplateCommuter"]),
        .target(name: "ThemeConvoy", dependencies: ui + ["TemplateCommuter"], resources: [.copy("Fonts")]),
        .target(name: "ThemeGrid", dependencies: ui + ["TemplateCommuter"], resources: [.copy("Fonts")]),
        .target(name: "ThemeObsidian", dependencies: ui + ["TemplateCommuter"], resources: [.copy("Fonts")]),
        .target(name: "ThemeHallows", dependencies: ui + ["TemplateCommuter"], resources: [.copy("Fonts")]),
        .target(name: "TemplateLine", dependencies: ui),
        .target(name: "TemplateTraveler", dependencies: ui + ["TemplateCommuter"]),
        .target(name: "LookFeature", dependencies: ui + ["CommuterThemes"]),
        .target(name: "Composition", dependencies: ui + ["Device", "CommuterThemes", "LookFeature"]),
        // Watch rehearsal (10 Dec). BrandMark: the mark shared by phone, Watch and complication (SwiftUI only).
        .target(name: "BrandMark"),
        // The Watch's and complication's views (SwiftUI + WidgetKit view modifiers); Application and Domain only.
        .target(name: "WatchPresentation", dependencies: [.product(name: "Application", package: "LCCore"), .product(name: "Domain", package: "LCCore"), "BrandMark"]),
        // The Watch's adapters: WCSession, App Group/defaults, WidgetKit provider and reload, wall clock.
        .target(name: "WatchDevice", dependencies: [.product(name: "Application", package: "LCCore"), .product(name: "Domain", package: "LCCore")]),
        .target(name: "CommuterThemes", dependencies: ui + ["ThemeWireframe", "ThemeWayfinder", "ThemeConvoy", "ThemeGrid", "ThemeObsidian", "ThemeHallows", "TemplateLine", "TemplateTraveler"]),
        .target(name: "TestSupport", dependencies: ui + [.product(name: "SourceTreeSupport", package: "LCTestSupport"), "Device", "LookFeature", "Composition", "CommuterThemes", "TemplateCommuter", "TemplateLine", "TemplateTraveler", "ThemeWireframe", "ThemeWayfinder", "ThemeConvoy", "ThemeGrid", "ThemeObsidian", "ThemeHallows"], path: "Tests/TestSupport"),
        .testTarget(name: "DataTests", dependencies: ui + ["Device", "LookFeature", "Composition", "CommuterThemes", "TemplateCommuter", "TemplateLine", "TemplateTraveler", "ThemeWireframe", "ThemeWayfinder", "ThemeConvoy", "ThemeGrid", "ThemeObsidian", "ThemeHallows"] + ["TestSupport"]),
        .testTarget(name: "AppLayerTests", dependencies: ui + ["Device", "LookFeature", "Composition", "CommuterThemes", "TemplateCommuter", "TemplateLine", "TemplateTraveler", "ThemeWireframe", "ThemeWayfinder", "ThemeConvoy", "ThemeGrid", "ThemeObsidian", "ThemeHallows"] + ["TestSupport"]),
        // R-INT (10 Dec): v4 CommuterCoreTests' device-side tests, on the Device layer (were parked in LCCore/Device_moved).
        .testTarget(name: "DeviceTests", dependencies: ["Device", "WatchDevice", "WatchPresentation", .product(name: "Application", package: "LCCore"), .product(name: "Domain", package: "LCCore"), "TestSupport"]),
        // R-INT: v4's snapshot suite (rehearsal E)
        .testTarget(name: "SnapshotTests", dependencies: ui + ["Device", "LookFeature", "Composition", "CommuterThemes", "TemplateCommuter", "TemplateLine", "TemplateTraveler", "ThemeWireframe", "ThemeWayfinder", "ThemeConvoy", "ThemeGrid", "ThemeObsidian", "ThemeHallows"] + ["TestSupport"],
                    resources: [.copy("Goldens")]),
        .testTarget(name: "ReplayTests", dependencies: ui + ["Device", "LookFeature", "Composition", "CommuterThemes", "TemplateCommuter", "TemplateLine", "TemplateTraveler", "ThemeWireframe", "ThemeWayfinder", "ThemeConvoy", "ThemeGrid", "ThemeObsidian", "ThemeHallows"] + ["TestSupport"]),
    ]
)
