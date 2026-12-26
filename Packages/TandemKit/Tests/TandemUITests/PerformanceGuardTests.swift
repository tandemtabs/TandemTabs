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

/// The Settings window is kept and reused after closing (see SettingsWindowController).
@MainActor
@Suite struct SettingsWindowReuseTests {
    @Test func reopeningReusesTheWindow() async throws {
        _ = NSApplication.shared
        let controller = SettingsWindowController {
            SettingsView(appearance: TabBarAppearance(defaults: UserDefaults(suiteName: "SettingsWindowReuseTests")!),
                         autoMinimizeMinutes: .constant(5), autoMinimizeChoices: [5])
        }
        controller.show()
        let first = try #require(controller.window)
        first.close()
        controller.show()
        #expect(controller.window === first)
        controller.window?.close()
    }

    @Test func settingsFitOnTheScreenInToolbarPanes() async throws {
        _ = NSApplication.shared
        let controller = SettingsWindowController {
            SettingsView(appearance: TabBarAppearance(defaults: UserDefaults(suiteName: "SettingsWindowReuseTests")!),
                         autoMinimizeMinutes: .constant(5), autoMinimizeChoices: [5])
        }
        for pane in SettingsView.Pane.allCases {
            controller.show(pane)
            let window = try #require(controller.window)
            let tabs = try #require(window.contentViewController as? NSTabViewController)
            #expect(tabs.tabViewItems.count == 3)
            #expect(tabs.tabStyle == .toolbar)
            if let visible = (window.screen ?? NSScreen.main)?.visibleFrame {
                #expect(visible.contains(window.frame), "\(pane): \(window.frame) not inside \(visible)")
            }
        }
        controller.window?.close()
    }
}
