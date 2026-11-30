import AppKit
import CoreGraphics
import Testing
@testable import TandemUI

@Suite struct TabStripLayoutTests {
    @Test func fewTabsUseMaxWidth() {
        let layout = TabStripLayout(tabCount: 2, availableWidth: 1000, minTabWidth: 100, maxTabWidth: 200, spacing: 2)
        #expect(layout.tabWidth == 200)
        #expect(layout.contentWidth == 402)
        #expect(!layout.isOverflowing)
    }

    @Test func tabsShrinkToFit() {
        let layout = TabStripLayout(tabCount: 4, availableWidth: 606, minTabWidth: 100, maxTabWidth: 200, spacing: 2)
        #expect(layout.tabWidth == 150)
        #expect(layout.contentWidth == 606)
        #expect(!layout.isOverflowing)
    }

    @Test func overflowsBelowMinimumWidth() {
        let layout = TabStripLayout(tabCount: 10, availableWidth: 500, minTabWidth: 100, maxTabWidth: 200, spacing: 2)
        #expect(layout.tabWidth == 100)
        #expect(layout.contentWidth == 1018)
        #expect(layout.isOverflowing)
    }

    @Test func emptyAndDegenerateInputs() {
        let empty = TabStripLayout(tabCount: 0, availableWidth: 500)
        #expect(empty.contentWidth == 0)
        #expect(!empty.isOverflowing)
        #expect(empty.index(atX: 50) == 0)
        let negative = TabStripLayout(tabCount: 3, availableWidth: -20, minTabWidth: 100, maxTabWidth: 200)
        #expect(negative.tabWidth == 100)
        #expect(negative.isOverflowing)
    }

    @Test func hitTestingClamps() {
        let layout = TabStripLayout(tabCount: 3, availableWidth: 1000, minTabWidth: 100, maxTabWidth: 98, spacing: 2)
        // stride = 100 (width clamps to the minimum here).
        #expect(layout.index(atX: -10) == 0)
        #expect(layout.index(atX: 150) == 1)
        #expect(layout.index(atX: 5000) == 2)
    }

    @Test func dragTargetSwapsAtNeighborMidpoint() {
        let layout = TabStripLayout(tabCount: 4, availableWidth: 406, minTabWidth: 100, maxTabWidth: 100, spacing: 2)
        // stride 102; tab 0 center at 50.
        #expect(layout.targetIndex(draggingFrom: 0, translation: 40) == 0)
        #expect(layout.targetIndex(draggingFrom: 0, translation: 60) == 1)
        #expect(layout.targetIndex(draggingFrom: 0, translation: 1000) == 3)
        #expect(layout.targetIndex(draggingFrom: 2, translation: -160) == 0)
    }

    @Test func scrollRevealsTabWithMinimalMovement() {
        let layout = TabStripLayout(tabCount: 10, availableWidth: 300, minTabWidth: 100, maxTabWidth: 100, spacing: 0)
        // content 1000, viewport 300.
        #expect(layout.scrollOffset(revealing: 0, currentOffset: 0, viewportWidth: 300) == 0)
        #expect(layout.scrollOffset(revealing: 5, currentOffset: 0, viewportWidth: 300) == 300)
        #expect(layout.scrollOffset(revealing: 2, currentOffset: 300, viewportWidth: 300) == 200)
        #expect(layout.scrollOffset(revealing: 4, currentOffset: 300, viewportWidth: 300) == 300, "Already visible")
        #expect(layout.scrollOffset(revealing: 9, currentOffset: 0, viewportWidth: 300) == 700)
        #expect(layout.scrollOffset(revealing: 99, currentOffset: 0, viewportWidth: 300) == 700)
    }

    @Test func noScrollWhenNotOverflowing() {
        let layout = TabStripLayout(tabCount: 2, availableWidth: 1000)
        #expect(layout.scrollOffset(revealing: 1, currentOffset: 50, viewportWidth: 1000) == 0)
    }

    @Test func panelSitsDirectlyAboveContent() {
        let content = CGRect(x: 100, y: 200, width: 800, height: 600)
        let frame = TabBarGeometry.panelFrame(forContentFrame: content, barHeight: 34, primaryScreenHeight: 1000)
        #expect(frame == CGRect(x: 100, y: 800, width: 800, height: 34))
        let point = TabBarGeometry.topLeftPoint(fromAppKit: CGPoint(x: 10, y: 900), primaryScreenHeight: 1000)
        #expect(point == CGPoint(x: 10, y: 100))
    }
}

@MainActor
@Suite struct TabBarPanelTests {
    @Test func panelConfiguration() {
        let panel = TabBarPanel.make()
        #expect(panel.styleMask.contains(.nonactivatingPanel))
        #expect(panel.styleMask.contains(.borderless))
        #expect(panel.becomesKeyOnlyIfNeeded)
        #expect(panel.level == .normal)
        #expect(!panel.hidesOnDeactivate)
        #expect(!panel.canBecomeMain)
        #expect(!panel.canBecomeKey, "Clicks must not steal keyboard focus from the managed app")
        panel.allowsKeyboardFocus = true
        #expect(panel.canBecomeKey)
        #expect(!panel.collectionBehavior.contains(.participatesInCycle))
    }
}

@MainActor
@Suite struct AppIconProviderTests {
    @Test func cachesAndFallsBack() {
        var lookups: [String] = []
        let provider = AppIconProvider { id in
            lookups.append(id)
            return id == "known" ? NSImage(size: NSSize(width: 1, height: 1)) : nil
        }
        let known = provider.icon(forBundleIdentifier: "known")
        #expect(provider.icon(forBundleIdentifier: "known") === known)
        _ = provider.icon(forBundleIdentifier: "missing")
        _ = provider.icon(forBundleIdentifier: nil)
        #expect(lookups == ["known", "missing"])
    }
}

@MainActor
@Suite struct AccessibilityPermissionMonitorTests {
    final class Flag { var value = false }

    @Test func refreshReportsChanges() {
        let flag = Flag()
        let monitor = AccessibilityPermissionMonitor { flag.value }
        var changes: [Bool] = []
        monitor.onChange = { changes.append($0) }
        #expect(!monitor.isTrusted)
        monitor.refresh()
        flag.value = true
        monitor.refresh()
        monitor.refresh()
        #expect(monitor.isTrusted)
        #expect(changes == [true])
    }

    @Test func pollingPicksUpGrant() async throws {
        let flag = Flag()
        let monitor = AccessibilityPermissionMonitor(interval: .milliseconds(10)) { flag.value }
        monitor.startPolling()
        #expect(monitor.isPolling)
        flag.value = true
        for _ in 0..<200 where !monitor.isTrusted {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(monitor.isTrusted)
        monitor.stopPolling()
        #expect(!monitor.isPolling)
    }
}
