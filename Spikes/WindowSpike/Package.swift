// swift-tools-version: 6.0
// M1 feasibility spike (PROJECT_PLAN §9). Throwaway code: not shipped, not linked by the app.
import PackageDescription

let package = Package(
    name: "WindowSpike",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "tt-spike", targets: ["WindowSpike"]),
    ],
    dependencies: [
        .package(path: "../../Packages/TandemKit"),
    ],
    targets: [
        .executableTarget(
            name: "WindowSpike",
            dependencies: [.product(name: "TandemKit", package: "TandemKit")]
        ),
    ]
)
