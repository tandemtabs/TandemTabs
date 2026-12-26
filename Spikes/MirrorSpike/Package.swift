// swift-tools-version: 6.0
// PiP spike (docs/research/pip-whole-window.md): mirror one window live into a floating panel with
// ScreenCaptureKit and measure cost and correctness. Throwaway: not shipped, not linked by the app.
// Wrap it with scripts/make-app.sh so it has its own Screen Recording (TCC) identity.
import PackageDescription

let package = Package(
    name: "MirrorSpike",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "MirrorSpike", swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
