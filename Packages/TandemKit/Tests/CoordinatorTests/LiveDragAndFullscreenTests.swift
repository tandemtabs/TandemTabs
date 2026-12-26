import CoreGraphics
import Foundation
import TandemCore
import TandemTesting
import Testing
@testable import Coordinator

private typealias W = FakeWindowEngine

/// ADR-0014: live drags and full screen as Fill Screen.
@MainActor
@Suite struct LiveDragAndFullscreenTests {
    static let screen = CGRect(x: 0, y: 25, width: 1440, height: 875)

    @Test func dragFollowsWithoutTouchingTheDraggedWindowThenClampsOnRelease() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        h.screen = Self.screen
        let groupID = try await h.startWithGroup(front: W.terminal)
        _ = try #require(await h.coordinator.addWindow(W.chromeDocs, to: groupID))
        let terminalTab = try #require(h.coordinator.group(groupID)?.tabs.first?.id)
        await h.coordinator.selectTab(terminalTab)
        await h.coordinator.waitForFrameSync()
        await h.engine.resetCalls()

        // Dragged half off the screen's right edge, mouse still down.
        h.mouseDown = true
        let dragged = Harness.content.offsetBy(dx: 700, dy: 0)
        await h.engine.simulateUserMove(W.terminal, to: dragged)
        try await eventually { await h.engine.windows.first { $0.id == W.chromeDocs }?.frame == dragged }
        #expect(await h.engine.calls(of: .setFrame).allSatisfy { $0 != .setFrame(dragged, W.terminal) })
        #expect(!(await h.engine.calls(of: .setFrame).contains { if case let .setFrame(_, id) = $0 { id == W.terminal } else { false } }))
        #expect(h.coordinator.group(groupID)?.contentFrame == dragged)

        // Released: one sync, clamped back onto the screen.
        h.mouseDown = false
        try await eventually {
            let frame = await h.engine.windows.first { $0.id == W.terminal }?.frame
            return frame.map { Self.screen.contains($0) } == true
        }
        await h.coordinator.waitForFrameSync()
        let content = try #require(h.coordinator.group(groupID)?.contentFrame)
        #expect(Self.screen.contains(content))
        #expect(await h.engine.windows.first { $0.id == W.chromeDocs }?.frame == content)
    }

    @Test func greenButtonFillsTheScreenWithTheGroup() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        h.screen = Self.screen
        let groupID = try await h.startWithGroup(front: W.terminal)
        _ = try #require(await h.coordinator.addWindow(W.chromeDocs, to: groupID))
        let chromeTab = try #require(h.coordinator.group(groupID)?.tabs.last?.id)
        await h.coordinator.selectTab(chromeTab)
        await h.engine.setIgnoredFullscreenExits(2) // still animating in: the first two are ignored

        await h.engine.simulateEnterFullscreen(W.chromeDocs, screen: CGRect(x: 0, y: 0, width: 1440, height: 900))
        try await eventually { h.coordinator.isFilled(groupID) && h.coordinator.windows[W.chromeDocs]?.isFullscreen == false }
        await h.coordinator.waitForFrameSync()
        let exits = await h.engine.calls.filter { $0 == .setFullscreen(false, W.chromeDocs) }
        #expect(exits.count == 3)
        let bounds = CGRect(x: 0, y: 25 + h.coordinator.barHeight, width: 1440, height: 875 - h.coordinator.barHeight)
        #expect(h.coordinator.group(groupID)?.contentFrame == bounds)
        #expect(await h.engine.windows.first { $0.id == W.terminal }?.frame == bounds)
        try await eventually { await h.engine.windows.first { $0.id == W.chromeDocs }?.frame == bounds }
        try await eventually { h.coordinator.focusedWindow == W.chromeDocs }
        #expect(h.bar(for: groupID)?.isShown == true)
    }

    @Test func greenButtonKeepsNativeFullscreenWhenTurnedOff() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        h.screen = Self.screen
        let groupID = try await h.startWithGroup(front: W.terminal)
        h.coordinator.fullscreenFillsGroup = false
        await h.engine.simulateEnterFullscreen(W.terminal, screen: CGRect(x: 0, y: 0, width: 1440, height: 900))
        try await settle(.milliseconds(150))
        #expect(await h.engine.calls(of: .setFullscreen).isEmpty)
        #expect(!h.coordinator.isFilled(groupID))
    }
}
