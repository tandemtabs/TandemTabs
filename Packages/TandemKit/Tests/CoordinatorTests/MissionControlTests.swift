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
        #expect(await isMinimized(h, W.chromeDocs))
        #expect(!(await isMinimized(h, W.terminal)))
        await h.coordinator.selectTab(tabs[1].id)
        #expect(await isMinimized(h, W.terminal))
        #expect(!(await isMinimized(h, W.chromeDocs)))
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
        #expect(await isMinimized(h, W.chromeDocs))
    }

    @Test func turningTheSettingOnAppliesToExistingGroups() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let groupID = try await h.startWithGroup(front: W.terminal)
        _ = try #require(await h.coordinator.addWindow(W.chromeDocs, to: groupID))
        let tabs = try #require(h.coordinator.group(groupID)?.tabs)
        await h.coordinator.selectTab(tabs[0].id)
        #expect(!(await isMinimized(h, W.chromeDocs)))
        h.coordinator.minimizesBackgroundTabsByDefault = true
        try await eventually { await isMinimized(h, W.chromeDocs) }
        #expect(!(await isMinimized(h, W.terminal)))
    }
}
