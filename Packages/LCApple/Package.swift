// swift-tools-version: 6.0
// The Apple-side layers. The dependency lines below ARE the architecture: the compiler refuses any import that is
// not declared here, so Presentation can never reach Device, and themes can only reach Presentation.
import PackageDescription

let package = Package(
    name: "LCApple",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "Device", targets: ["Device"]),
        .library(name: "Presentation", targets: ["Presentation"]),
        .library(name: "ThemeClassic", targets: ["ThemeClassic"]),
        .library(name: "ThemeNight", targets: ["ThemeNight"]),
    ],
    dependencies: [.package(path: "../LCCore")],
    targets: [
        // Device: implements Application's ports (network, recorded data; location later). No UI.
        .target(name: "Device",
                dependencies: [.product(name: "Application", package: "LCCore"), .product(name: "Domain", package: "LCCore")],
                resources: [.process("Resources")]),
        // Presentation: SwiftUI screens, the Theme contract, screen stores. Sees Application, never Device.
        .target(name: "Presentation",
                dependencies: [.product(name: "Application", package: "LCCore"), .product(name: "Domain", package: "LCCore")]),
        // Themes: plug-ins. Each sees only Presentation's Theme contract.
        .target(name: "ThemeClassic", dependencies: ["Presentation"]),
        .target(name: "ThemeNight", dependencies: ["Presentation"]),
        // Layer rules over every source file of both packages and the app (runs in seconds).
        .testTarget(name: "LayerRulesTests"),
    ]
)
