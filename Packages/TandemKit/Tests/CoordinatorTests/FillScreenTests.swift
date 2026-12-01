import CoreGraphics
import TandemCore
import TandemTesting
import Testing
@testable import Coordinator

private typealias W = FakeWindowEngine

/// ADR-0010: Fill Screen.
@MainActor
@Suite struct FillScreenTests {
    static let screen = CGRect(x: 0, y: 25, width: 1440, height: 875)
    static var filled: CGRect {
        CGRect(x: 0, y: 25 + Harness.barHeight, width: 1440, height: 875 - Harness.barHeight)
    }

    @Test func fillThenRestore() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        h.screen = Self.screen
        let groupID = try await h.startWithGroup(front: W.terminal)
        _ = try #require(await h.coordinator.addWindow(W.chromeDocs, to: groupID))
        let before = try #require(h.coordinator.group(groupID)?.contentFrame)

        await h.coordinator.toggleFillScreen(groupID)
        #expect(h.coordinator.isFilled(groupID))
        #expect(h.coordinator.group(groupID)?.contentFrame == Self.filled)
        #expect(await h.engine.windows.first { $0.id == W.terminal }?.frame == Self.filled)
        #expect(await h.engine.windows.first { $0.id == W.chromeDocs }?.frame == Self.filled)

        await h.coordinator.toggleFillScreen(groupID)
        #expect(!h.coordinator.isFilled(groupID))
        #expect(h.coordinator.group(groupID)?.contentFrame == before)
        #expect(await h.engine.windows.first { $0.id == W.terminal }?.frame == before)
    }

    @Test func hotkeyFillsTheFocusedGroup() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        h.screen = Self.screen
        let groupID = try await h.startWithGroup(front: W.terminal)
        await h.coordinator.perform(.toggleFillScreen)
        #expect(h.coordinator.isFilled(groupID))
        #expect(h.coordinator.group(groupID)?.contentFrame == Self.filled)
    }

    @Test func draggingTheBarEndsTheFilledState() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        h.screen = Self.screen
        let groupID = try await h.startWithGroup(front: W.terminal)
        await h.coordinator.toggleFillScreen(groupID)
        h.coordinator.moveGroup(groupID, by: CGSize(width: 0, height: 40), ended: true)
        await h.coordinator.waitForFrameSync()
        #expect(h.coordinator.fillRestoreFrames[groupID] == nil)
    }

    /// Owner test 2026-12-01: a group made from a maximized window already fills the screen;
    /// the toggle must still do something (shrink it, centered) instead of nothing.
    @Test func alreadyFilledGroupShrinksThenFillsAgain() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        h.screen = Self.screen
        let groupID = try await h.startWithGroup(front: W.terminal)
        await h.coordinator.toggleFillScreen(groupID)
        await h.coordinator.toggleFillScreen(groupID)   // restore to the original size
        h.coordinator.setGroupContentFrame(groupID, to: Self.filled)  // "maximized" by hand
        await h.coordinator.waitForFrameSync()
        #expect(h.coordinator.isFilled(groupID))

        await h.coordinator.toggleFillScreen(groupID)
        let shrunk = try #require(h.coordinator.group(groupID)?.contentFrame)
        #expect(shrunk.width < Self.filled.width && shrunk.height < Self.filled.height)
        #expect(abs(shrunk.midX - Self.filled.midX) <= 1 && abs(shrunk.midY - Self.filled.midY) <= 1)
        #expect(!h.coordinator.isFilled(groupID))

        await h.coordinator.toggleFillScreen(groupID)
        #expect(h.coordinator.group(groupID)?.contentFrame == Self.filled)
    }

    @Test func withoutAGroupItExplains() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        await h.start()
        await h.coordinator.toggleFillScreen()
        #expect(h.coordinator.notices.last?.message.contains("fill the screen") == true)
    }
}
