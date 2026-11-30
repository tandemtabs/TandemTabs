// swift-tools-version: 6.0
// M1 spike: the experiments that must run from a real LSUIElement agent app (E4 cooperative
// activation, E6 panel ordering). Throwaway: not shipped, not linked by the app.
// Wrap it with scripts/make-app.sh; a bare executable inherits its terminal's TCC grant.
import PackageDescription

let package = Package(
    name: "SpikeAgent",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(path: "../WindowSpike"),
        .package(path: "../../Packages/TandemKit"),
    ],
    targets: [
        .executableTarget(
            name: "SpikeAgent",
            dependencies: [
                .product(name: "SpikeKit", package: "WindowSpike"),
                .product(name: "TandemKit", package: "TandemKit"),
            ]
        ),
    ]
)
