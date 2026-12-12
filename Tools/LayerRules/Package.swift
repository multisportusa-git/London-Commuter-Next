// swift-tools-version: 6.0
// LayerRules (R-INT, 10 Dec): source rules the compiler cannot state. Runs in seconds on macOS: `swift test`.
import PackageDescription
let package = Package(
    name: "LayerRules",
    platforms: [.macOS(.v14)],
    targets: [.testTarget(name: "LayerRulesTests", path: "Tests/LayerRulesTests")]
)
