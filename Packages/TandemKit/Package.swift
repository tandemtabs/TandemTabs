// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TandemKit",
    platforms: [.macOS(.v14)],
    products: [
        .library(
            name: "TandemKit",
            targets: [
                "TandemCore", "PrivateBridge", "WindowEngine", "Persistence", "GroupManager", "TandemUI",
                "Coordinator", "TandemControl", "ControlServer", "WindowMirror",
            ]
        ),
        .executable(name: "tandemctl", targets: ["tandemctl"]),
        .executable(name: "tandemtabs-mcp", targets: ["tandemtabs-mcp"]),
        .library(name: "TandemTesting", targets: ["TandemTesting"]),
    ],
    targets: [
        // Shared models, protocols, errors. No AppKit. Owned by the Tech Lead.
        .target(name: "TandemCore"),
        // The ONLY place private symbols may live (see ADR-0002).
        .target(name: "PrivateBridge"),
        .target(name: "WindowEngine", dependencies: ["TandemCore", "PrivateBridge"]),
        .target(name: "Persistence", dependencies: ["TandemCore"]),
        .target(name: "GroupManager", dependencies: ["TandemCore", "Persistence"]),
        .target(name: "TandemUI", dependencies: ["TandemCore", "GroupManager"]),
        // GroupCoordinator: the single consumer of engine events; wires groups, persistence and tab bars.
        .target(name: "Coordinator", dependencies: ["TandemCore", "GroupManager", "Persistence", "TandemUI"]),
        .target(name: "TandemTesting", dependencies: ["TandemCore"]),
        // ADR-0015: the control protocol (Foundation only), the app's socket server, and the clients.
        .target(name: "TandemControl"),
        // ADR-0017: picture in picture; the only module that imports ScreenCaptureKit.
        .target(name: "WindowMirror", dependencies: ["Coordinator", "TandemCore"]),
        .target(name: "ControlServer", dependencies: ["Coordinator", "TandemControl", "TandemCore", "GroupManager"]),
        .executableTarget(name: "tandemctl", dependencies: ["TandemControl"]),
        .executableTarget(name: "tandemtabs-mcp", dependencies: ["TandemControl"]),
        .testTarget(name: "TandemCoreTests", dependencies: ["TandemCore"]),
        .testTarget(name: "WindowMirrorTests", dependencies: ["WindowMirror"]),
        .testTarget(name: "GroupManagerTests", dependencies: ["GroupManager", "TandemCore", "TandemTesting"]),
        .testTarget(
            name: "PersistenceTests",
            dependencies: ["Persistence", "TandemCore"],
            resources: [.copy("Fixtures")]
        ),
        .testTarget(name: "WindowEngineTests", dependencies: ["WindowEngine", "PrivateBridge", "TandemCore"]),
        .testTarget(name: "TandemTestingTests", dependencies: ["TandemTesting"]),
        .testTarget(name: "TandemUITests", dependencies: ["TandemUI", "TandemTesting"]),
        .testTarget(
            name: "ControlTests",
            dependencies: ["ControlServer", "TandemControl", "Coordinator", "TandemCore", "TandemTesting", "Persistence", "TandemUI"]
        ),
        .testTarget(
            name: "CoordinatorTests",
            dependencies: ["Coordinator", "GroupManager", "Persistence", "TandemUI", "TandemCore", "TandemTesting"]
        ),
    ]
)
