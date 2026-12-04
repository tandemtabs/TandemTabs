import AppKit
import Observation
import TandemCore
import Testing
@testable import TandemUI

/// Guards for the CPU/memory work of 2026-12-01.
@MainActor
@Suite struct PerformanceGuardTests {
    static func group() -> WindowGroup {
        let tabs = (0..<3).map { index in
            GroupTab(reference: WindowReference(
                bundleIdentifier: "com.example.app\(index)", appDisplayName: "App \(index)", lastKnownTitle: "Title \(index)"
            ))
        }
        return WindowGroup(tabs: tabs, activeTabID: tabs[0].id)
    }

    @Test func unchangedPushDoesNotInvalidateTheBar() {
        let group = Self.group()
        let model = TabBarViewModel(group: group)
        let flag = Flag()
        withObservationTracking { _ = model.tabs; _ = model.activeTabID } onChange: { flag.set() }
        model.apply(group: group, statuses: [:])
        #expect(!flag.value)

        var renamed = group
        renamed.tabs[1].reference.lastKnownTitle = "New title"
        model.apply(group: renamed, statuses: [:])
        #expect(flag.value)
    }

    @Test func cachedIconsAreOneSmallBitmap() {
        let big = NSImage(size: NSSize(width: 1024, height: 1024))
        big.addRepresentation(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        )!)
        let provider = AppIconProvider { _ in big }
        let icon = provider.icon(forBundleIdentifier: "com.example.big")
        #expect(icon.size == NSSize(width: 16, height: 16))
        #expect(icon.representations.count == 1)
        #expect(icon.representations.first?.pixelsWide == 32)
        #expect(provider.icon(forBundleIdentifier: "com.example.big") === icon)
    }
}

/// A thread-safe Bool for observation callbacks (macOS 14: no `Mutex`).
private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = false
    var value: Bool { lock.withLock { stored } }
    func set() { lock.withLock { stored = true } }
}

/// The Settings window is released on close (it held ~20 MB while closed).
@MainActor
@Suite struct SettingsWindowReleaseTests {
    @Test func closingReleasesTheWindow() async throws {
        _ = NSApplication.shared
        let controller = SettingsWindowController {
            SettingsView(appearance: TabBarAppearance(defaults: UserDefaults(suiteName: "SettingsWindowReleaseTests")!),
                         autoMinimizeMinutes: .constant(5), autoMinimizeChoices: [5])
        }
        controller.show()
        weak var window = controller.window
        #expect(window != nil)
        window?.close()
        try await Task.sleep(for: .milliseconds(50))
        #expect(controller.window == nil)
    }
}
