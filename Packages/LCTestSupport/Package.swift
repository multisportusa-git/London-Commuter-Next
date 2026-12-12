// swift-tools-version: 6.0
// rk (10 Dec): test-only helpers shared by LCCore's and LCApple's suites. Its own package so that LCCore and LCApple ship
// no test helper as a product: only their test targets (and LCApple's TestSupport target) depend on it, and no app target
// or app product links it (checked on the built app binaries: no SourceTree symbol).
import PackageDescription
let package = Package(
    name: "LCTestSupport",
    platforms: [.iOS(.v17), .watchOS(.v10), .macOS(.v14)],
    products: [.library(name: "SourceTreeSupport", targets: ["SourceTreeSupport"])],
    targets: [.target(name: "SourceTreeSupport", swiftSettings: [.enableUpcomingFeature("MemberImportVisibility")])]
)
