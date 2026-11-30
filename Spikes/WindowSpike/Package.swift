// swift-tools-version: 6.0
// M1 feasibility spike (PROJECT_PLAN §9). Throwaway code: not shipped, not linked by the app.
import PackageDescription

let package = Package(
    name: "WindowSpike",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "tt-spike", targets: ["WindowSpike"]),
        // Shared experiment code, also used by Spikes/SpikeAgent (the LSUIElement host).
        .library(name: "SpikeKit", targets: ["SpikeKit"]),
    ],
    dependencies: [
        .package(path: "../../Packages/TandemKit"),
    ],
    targets: [
        .target(
            name: "SpikeKit",
            dependencies: [.product(name: "TandemKit", package: "TandemKit")]
        ),
        .executableTarget(
            name: "WindowSpike",
            dependencies: ["SpikeKit", .product(name: "TandemKit", package: "TandemKit")]
        ),
    ]
)
