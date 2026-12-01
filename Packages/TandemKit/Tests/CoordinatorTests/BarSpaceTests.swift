import CoreGraphics
import Foundation
import TandemCore
import TandemTesting
import Testing
@testable import Coordinator

private typealias W = FakeWindowEngine

/// Regression: a maximized window used to give the group a content frame starting right under the
/// menu bar, leaving no room for the tab bar, which then covered the apps' title bars.
@MainActor
@Suite struct BarSpaceTests {
    static let visible = CGRect(x: 0, y: 25, width: 1440, height: 800)

    private func harness(maximize ids: Set<WindowIdentifier>) -> Harness {
        let windows = FakeWindowEngine.mockWindows.map { window -> WindowDescriptor in
            var copy = window
            if ids.contains(window.id) { copy.frame = Self.visible }
            return copy
        }
        let h = Harness(windows: windows)
        h.screen = Self.visible
        return h
    }

    @Test func groupFromMaximizedWindowReservesTheBarStrip() async throws {
        let h = harness(maximize: [W.terminal])
        defer { h.cleanUp() }
        let groupID = try await h.startWithGroup(front: W.terminal)
        let content = try #require(h.coordinator.workspace.group(withID: groupID)?.contentFrame)
        #expect(content.minY >= Self.visible.minY + Harness.barHeight - 0.5)
        #expect(content.maxY <= Self.visible.maxY + 0.5)
    }

    @Test func addingMaximizedWindowNeverPushesContentUnderTheBarStrip() async throws {
        let h = harness(maximize: [W.finder])
        defer { h.cleanUp() }
        _ = try await h.startWithGroup(front: W.terminal)
        try await h.userFocus(W.finder)
        _ = try #require(await h.coordinator.addFrontWindowToRecentGroup())
        await h.coordinator.waitForFrameSync()
        let content = try #require(h.coordinator.workspace.groups.first?.contentFrame)
        #expect(content.minY >= Self.visible.minY + Harness.barHeight - 0.5)
    }
}
