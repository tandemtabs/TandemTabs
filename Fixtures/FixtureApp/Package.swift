// swift-tools-version: 6.0
import PackageDescription

// Standalone fixture for TandemTabs integration tests. Intentionally NOT part of
// TandemKit or project.yml so it can never ship inside the product.
let package = Package(
    name: "FixtureApp",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "FixtureApp", targets: ["FixtureApp"]),
        .executable(name: "fixturectl", targets: ["fixturectl"]),
        .library(name: "FixtureProtocol", targets: ["FixtureProtocol"]),
    ],
    targets: [
        // Command parsing + notification names, shared by the app, fixturectl and tests.
        .target(name: "FixtureProtocol"),
        .executableTarget(name: "FixtureApp", dependencies: ["FixtureProtocol"]),
        .executableTarget(name: "fixturectl", dependencies: ["FixtureProtocol"]),
        .testTarget(name: "FixtureProtocolTests", dependencies: ["FixtureProtocol"]),
    ]
)
