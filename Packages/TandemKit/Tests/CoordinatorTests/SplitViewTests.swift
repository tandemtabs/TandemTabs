import CoreGraphics
import Foundation
import TandemCore
import TandemTesting
import Testing
@testable import Coordinator

private typealias W = FakeWindowEngine

/// ADR-0016: two tabs side by side in one group.
@MainActor
@Suite struct SplitViewTests {
    private func frame(_ h: Harness, _ id: WindowIdentifier) async -> CGRect? {
        await h.engine.windows.first { $0.id == id }?.frame
    }

    /// Group of terminal (active) + chrome, then chrome shown side by side with terminal.
    private func splitGroup(_ h: Harness) async throws -> (WindowGroup.ID, terminal: GroupTab.ID, chrome: GroupTab.ID) {
        let groupID = try await h.startWithGroup(front: W.terminal)
        _ = try #require(await h.coordinator.addWindow(W.chromeDocs, to: groupID))
        let tabs = try #require(h.coordinator.group(groupID)?.tabs)
        await h.coordinator.selectTab(tabs[0].id)
        await h.coordinator.showSideBySide(tabs[1].id)
        await h.coordinator.waitForFrameSync()
        return (groupID, tabs[0].id, tabs[1].id)
    }

    @Test func sideBySideSplitsTheGroupFrame() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let (groupID, terminal, chrome) = try await splitGroup(h)
        let split = try #require(h.coordinator.group(groupID)?.split)
        #expect(split.leading == terminal && split.trailing == chrome)
        let panes = split.paneFrames(in: Harness.content)
        #expect(h.coordinator.group(groupID)?.contentFrame == Harness.content)
        #expect(await frame(h, W.terminal) == panes.leading)
        #expect(await frame(h, W.chromeDocs) == panes.trailing)
        #expect(h.coordinator.group(groupID)?.activeTabID == chrome)
        #expect(h.bar(for: groupID)?.isShown == true)
    }

    @Test func switchingBetweenPanesMovesNothing() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let (groupID, terminal, _) = try await splitGroup(h)
        await h.engine.resetCalls()
        await h.coordinator.selectTab(terminal)
        #expect(await h.engine.calls(of: .setFrame).isEmpty)
        #expect(h.coordinator.group(groupID)?.split != nil)
        #expect(h.coordinator.group(groupID)?.activeTabID == terminal)
    }

    @Test func selectingAThirdTabEndsSideBySide() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let (groupID, _, _) = try await splitGroup(h)
        _ = try #require(await h.coordinator.addWindow(W.finder, to: groupID))
        let finderTab = try #require(h.coordinator.group(groupID)?.tabs.last?.id)
        await h.coordinator.selectTab(finderTab)
        await h.coordinator.waitForFrameSync()
        #expect(h.coordinator.group(groupID)?.split == nil)
        #expect(await frame(h, W.terminal) == Harness.content)
        #expect(await frame(h, W.chromeDocs) == Harness.content)
    }

    @Test func endSideBySideRestoresTheFullFrame() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let (groupID, _, chrome) = try await splitGroup(h)
        await h.coordinator.endSideBySide(groupID)
        #expect(h.coordinator.group(groupID)?.split == nil)
        #expect(h.coordinator.group(groupID)?.activeTabID == chrome)
        #expect(await frame(h, W.terminal) == Harness.content)
        #expect(await frame(h, W.chromeDocs) == Harness.content)
    }

    @Test func hotkeyTogglesWithThePreviousTab() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let groupID = try await h.startWithGroup(front: W.terminal)
        _ = try #require(await h.coordinator.addWindow(W.chromeDocs, to: groupID))
        _ = try #require(await h.coordinator.addWindow(W.finder, to: groupID))
        let tabs = try #require(h.coordinator.group(groupID)?.tabs)
        await h.coordinator.selectTab(tabs[0].id)
        await h.coordinator.selectTab(tabs[2].id) // finder now, terminal before it
        await h.coordinator.perform(.toggleSideBySide)
        let split = try #require(h.coordinator.group(groupID)?.split)
        #expect(split.leading == tabs[0].id && split.trailing == tabs[2].id)
        await h.coordinator.perform(.toggleSideBySide)
        #expect(h.coordinator.group(groupID)?.split == nil)
    }

    @Test func resizingAPaneMovesTheDivider() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let (groupID, _, _) = try await splitGroup(h)
        let left = Harness.content.width / 2
        // The user drags the left pane's right edge 150 pt to the right.
        let resized = CGRect(x: Harness.content.minX, y: Harness.content.minY, width: left + 150, height: Harness.content.height)
        await h.engine.simulateUserMove(W.terminal, to: resized)
        let expected = Double((left + 150) / Harness.content.width)
        try await eventually {
            guard let ratio = h.coordinator.group(groupID)?.split?.ratio else { return false }
            return abs(ratio - expected) < 0.001
        }
        await h.coordinator.waitForFrameSync()
        let panes = try #require(h.coordinator.group(groupID)?.split).paneFrames(in: Harness.content)
        try await eventually { await frame(h, W.chromeDocs) == panes.trailing }
        #expect(h.coordinator.group(groupID)?.contentFrame == Harness.content)
    }

    @Test func movingAPaneMovesTheGroup() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let (groupID, _, _) = try await splitGroup(h)
        let split = try #require(h.coordinator.group(groupID)?.split)
        let panes = split.paneFrames(in: Harness.content)
        await h.engine.simulateUserMove(W.chromeDocs, to: panes.trailing.offsetBy(dx: -40, dy: 30))
        let moved = Harness.content.offsetBy(dx: -40, dy: 30)
        try await eventually { h.coordinator.group(groupID)?.contentFrame == moved }
        await h.coordinator.waitForFrameSync()
        try await eventually { await frame(h, W.terminal) == split.paneFrames(in: moved).leading }
    }

    @Test func closingAPaneGivesTheOtherTheWholeGroup() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let (groupID, terminal, _) = try await splitGroup(h)
        _ = try #require(await h.coordinator.addWindow(W.finder, to: groupID))
        await h.coordinator.selectTab(terminal)
        let chrome = try #require(h.coordinator.group(groupID)?.tabs[1].id)
        await h.coordinator.showSideBySide(chrome, with: terminal)
        await h.coordinator.waitForFrameSync()
        #expect(h.coordinator.group(groupID)?.split != nil)
        await h.engine.simulateWindowClosed(W.chromeDocs)
        try await eventually { h.coordinator.group(groupID)?.split == nil }
        await h.coordinator.waitForFrameSync()
        try await eventually { await frame(h, W.terminal) == Harness.content }
        #expect(h.coordinator.group(groupID)?.activeTabID == terminal)
    }

    @Test func splitPanesAreNeverMinimizedAsBackgroundTabs() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let (groupID, terminal, _) = try await splitGroup(h)
        await h.coordinator.setMinimizesInactiveTabs(groupID, true)
        await h.coordinator.selectTab(terminal)
        #expect(await h.engine.windows.first { $0.id == W.chromeDocs }?.isMinimized == false)
    }

    @Test func splitSurvivesSaveAndLoad() throws {
        let a = UUID(), b = UUID()
        let group = WindowGroup(tabs: [], split: SplitLayout(leading: a, trailing: b, ratio: 0.3))
        let data = try JSONEncoder().encode(group)
        let decoded = try JSONDecoder().decode(WindowGroup.self, from: data)
        #expect(decoded.split == SplitLayout(leading: a, trailing: b, ratio: 0.3))
        #expect(SplitLayout(leading: a, trailing: b, ratio: 2).ratio == SplitLayout.ratioRange.upperBound)
    }
}
