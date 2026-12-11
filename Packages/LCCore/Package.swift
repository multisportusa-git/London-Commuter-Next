// swift-tools-version: 6.0
// Trial (PREP, 10 Dec): v4 CommuterCore as LC Next Domain, CommuterCopy as Application, COA-B rule.
import PackageDescription
let package = Package(
    name: "LCCore",
    platforms: [.iOS(.v17), .watchOS(.v10), .macOS(.v14)],
    products: [.library(name: "Domain", targets: ["Domain"]), .library(name: "Application", targets: ["Application"])],
    // rk (10 Dec): the source-text checks' file locator is test-only, in its own package; only DomainTests uses it.
    dependencies: [.package(path: "../LCTestSupport")],
    targets: [
        .target(name: "Domain", swiftSettings: [.enableUpcomingFeature("MemberImportVisibility")]),
        .target(name: "Application", dependencies: ["Domain"], swiftSettings: [.enableUpcomingFeature("MemberImportVisibility")]),  // words: Copy/CopyTable.generated.swift (no resources)
        .testTarget(name: "DomainTests", dependencies: ["Domain", "Application", .product(name: "SourceTreeSupport", package: "LCTestSupport")],
                    resources: [.copy("Fixtures")], swiftSettings: [.enableUpcomingFeature("MemberImportVisibility")]),
    ]
)
