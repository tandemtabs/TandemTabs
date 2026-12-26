import CoreGraphics
import Foundation
import TandemCore
import TandemTesting
import Testing
@testable import Coordinator

private typealias W = FakeWindowEngine

/// "One window per group in Mission Control": background tabs minimized as soon as they are left.
@MainActor
@Suite struct MissionControlTests {
    private func isMinimized(_ h: Harness, _ id: WindowIdentifier) async -> Bool {
        await h.engine.windows.first { $0.id == id }?.isMinimized == true
    }

    @Test func leftTabsAreMinimizedRightAway() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        h.coordinator.minimizesBackgroundTabsByDefault = true
        let groupID = try await h.startWithGroup(front: W.terminal)
        _ = try #require(await h.coordinator.addWindow(W.chromeDocs, to: groupID))
        let tabs = try #require(h.coordinator.group(groupID)?.tabs)
        await h.coordinator.selectTab(tabs[0].id)
        // Chrome has a window outside the group: it can't be hidden, and the app-wide setting
        // never minimizes, so it stays behind the selected tab.
        #expect(!(await isMinimized(h, W.chromeDocs)))
        #expect(!(await h.engine.hiddenPIDs.contains(W.chromeDocs.pid)))
        await h.coordinator.selectTab(tabs[1].id)
        // Terminal's only window is a background tab: the app is hidden, no minimize animation.
        #expect(await h.engine.hiddenPIDs.contains(W.terminal.pid))
        #expect(!(await isMinimized(h, W.terminal)))
        #expect(!(await isMinimized(h, W.chromeDocs)))
        // Back to Terminal: the app is shown again; Chrome stays behind it (not minimized).
        await h.coordinator.selectTab(tabs[0].id)
        #expect(!(await h.engine.hiddenPIDs.contains(W.terminal.pid)))
        #expect(h.coordinator.focusedWindow == W.terminal)
        #expect(!(await isMinimized(h, W.chromeDocs)))
        #expect(!(await h.engine.hiddenPIDs.contains(W.chromeDocs.pid)))
        // The bar shows the background tab as normal, not as "minimized".
        let group = try #require(h.coordinator.group(groupID))
        #expect(h.coordinator.statuses(for: group)[tabs[0].id] == nil)
    }

    @Test func aGroupCanOptOut() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        h.coordinator.minimizesBackgroundTabsByDefault = true
        let groupID = try await h.startWithGroup(front: W.terminal)
        _ = try #require(await h.coordinator.addWindow(W.chromeDocs, to: groupID))
        await h.coordinator.setMinimizesInactiveTabs(groupID, false)
        #expect(h.coordinator.group(groupID)?.minimizesInactiveTabs == false)
        let tabs = try #require(h.coordinator.group(groupID)?.tabs)
        await h.coordinator.selectTab(tabs[0].id)
        #expect(!(await isMinimized(h, W.chromeDocs)))
        // Back to the app-wide choice: nothing stored for the group.
        await h.coordinator.setMinimizesInactiveTabs(groupID, true)
        #expect(h.coordinator.group(groupID)?.minimizesInactiveTabs == nil)
        #expect(!(await isMinimized(h, W.chromeDocs))) // can't be hidden; the default never minimizes
        // The group's own explicit choice does minimize.
        h.coordinator.minimizesBackgroundTabsByDefault = false
        await h.coordinator.setMinimizesInactiveTabs(groupID, true)
        #expect(h.coordinator.group(groupID)?.minimizesInactiveTabs == true)
        #expect(await isMinimized(h, W.chromeDocs))
    }

    @Test func turningTheSettingOnAppliesToExistingGroups() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let groupID = try await h.startWithGroup(front: W.terminal)
        _ = try #require(await h.coordinator.addWindow(W.chromeDocs, to: groupID))
        let tabs = try #require(h.coordinator.group(groupID)?.tabs)
        await h.coordinator.selectTab(tabs[1].id)
        #expect(!(await h.engine.hiddenPIDs.contains(W.terminal.pid)))
        h.coordinator.minimizesBackgroundTabsByDefault = true
        try await eventually { await h.engine.hiddenPIDs.contains(W.terminal.pid) }
        #expect(!(await isMinimized(h, W.terminal)))
    }

    @Test func turningTheSettingOffShowsHiddenAppsAgain() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        h.coordinator.minimizesBackgroundTabsByDefault = true
        let groupID = try await h.startWithGroup(front: W.terminal)
        _ = try #require(await h.coordinator.addWindow(W.chromeDocs, to: groupID))
        let tabs = try #require(h.coordinator.group(groupID)?.tabs)
        await h.coordinator.selectTab(tabs[1].id)
        #expect(await h.engine.hiddenPIDs.contains(W.terminal.pid))
        await h.coordinator.setMinimizesInactiveTabs(groupID, false)
        #expect(!(await h.engine.hiddenPIDs.contains(W.terminal.pid)))
    }

    @Test func anAppIsNeverHiddenWhileItHasAWindowInUse() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        h.coordinator.minimizesBackgroundTabsByDefault = true
        let groupID = try await h.startWithGroup(front: W.chromeDocs)
        _ = try #require(await h.coordinator.addWindow(W.chromePR, to: groupID))
        let tabs = try #require(h.coordinator.group(groupID)?.tabs)
        await h.coordinator.selectTab(tabs[1].id)
        #expect(!(await h.engine.hiddenPIDs.contains(W.chromeDocs.pid)))
        #expect(!(await isMinimized(h, W.chromeDocs))) // stays behind, never minimized by the default
        #expect(!(await isMinimized(h, W.chromePR)))
    }
}
