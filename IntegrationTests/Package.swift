// swift-tools-version: 6.0
import PackageDescription

// Integration tests that drive real windows (FixtureApp) through the production
// AXWindowEngine. They need the Accessibility grant (inherited from the terminal / IDE that
// runs `swift test`) and are never run in CI. Run with `IntegrationTests/run.sh`.
let package = Package(
    name: "IntegrationTests",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(path: "../Packages/TandemKit"),
        .package(path: "../Fixtures/FixtureApp"),
    ],
    targets: [
        .testTarget(
            name: "WindowEngineIntegrationTests",
            dependencies: [
                .product(name: "TandemKit", package: "TandemKit"),
                .product(name: "FixtureProtocol", package: "FixtureApp"),
            ]
        ),
    ]
)
