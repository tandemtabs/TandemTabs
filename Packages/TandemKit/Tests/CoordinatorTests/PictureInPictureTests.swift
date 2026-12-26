import CoreGraphics
import Foundation
import TandemCore
import TandemTesting
import TandemUI
import Testing
@testable import Coordinator

private typealias W = FakeWindowEngine

@MainActor
final class FakePictureInPicture: PictureInPictureHosting {
    var onActivate: @MainActor (WindowIdentifier) -> Void = { _ in }
    var onClosed: @MainActor (WindowIdentifier) -> Void = { _ in }
    var failWith: PictureInPictureError?
    private(set) var open: [WindowIdentifier: CGRect] = [:]
    private(set) var visible: [WindowIdentifier: Bool] = [:]
    private(set) var containers: [WindowIdentifier: CGRect] = [:]

    func open(_ window: WindowIdentifier, sourceFrame: CGRect, container: CGRect) async throws(PictureInPictureError) {
        if let failWith { throw failWith }
        open[window] = sourceFrame
        containers[window] = container
        visible[window] = false
    }
    func place(_ window: WindowIdentifier, in container: CGRect) { if open[window] != nil { containers[window] = container } }
    func close(_ window: WindowIdentifier) { open[window] = nil; visible[window] = nil }
    func setVisible(_ visible: Bool, for window: WindowIdentifier) { if open[window] != nil { self.visible[window] = visible } }
    /// The user clicks the close button on the panel.
    func userCloses(_ window: WindowIdentifier) { close(window); onClosed(window) }
}

/// ADR-0017: picture in picture of whole windows.
@MainActor
@Suite struct PictureInPictureTests {
    private func setUp(_ h: Harness) async throws -> (WindowGroup.ID, FakePictureInPicture, terminal: GroupTab.ID, chrome: GroupTab.ID) {
        let pip = FakePictureInPicture()
        h.coordinator.pictureInPicture = pip
        let groupID = try await h.startWithGroup(front: W.terminal)
        _ = try #require(await h.coordinator.addWindow(W.chromeDocs, to: groupID))
        let tabs = try #require(h.coordinator.group(groupID)?.tabs)
        await h.coordinator.selectTab(tabs[0].id)
        return (groupID, pip, tabs[0].id, tabs[1].id)
    }

    @Test func backgroundTabOpensInPictureInPictureAndShowsItsBadge() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let (groupID, pip, _, chrome) = try await setUp(h)
        await h.coordinator.togglePictureInPicture(chrome)
        #expect(pip.open[W.chromeDocs] != nil)
        #expect(pip.visible[W.chromeDocs] == true)
        let group = try #require(h.coordinator.group(groupID))
        #expect(h.coordinator.statuses(for: group)[chrome] == .pictureInPicture)
        await h.coordinator.togglePictureInPicture(chrome)
        #expect(pip.open[W.chromeDocs] == nil)
        #expect(h.coordinator.statuses(for: group)[chrome] == nil)
    }

    @Test func panelShowsOnlyWhileItsGroupIsInUse() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let (_, pip, _, chrome) = try await setUp(h)
        await h.coordinator.togglePictureInPicture(chrome)
        #expect(pip.visible[W.chromeDocs] == true)
        await h.engine.simulateFocus(W.finder) // another app, not in the group
        try await eventually { pip.visible[W.chromeDocs] == false }
        await h.engine.simulateFocus(W.terminal) // back in the group
        try await eventually { pip.visible[W.chromeDocs] == true }
    }

    @Test func panelStaysInsideTheGroupWhenItMoves() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let (groupID, pip, _, chrome) = try await setUp(h)
        await h.coordinator.togglePictureInPicture(chrome)
        #expect(pip.containers[W.chromeDocs] == Harness.content)
        let moved = Harness.content.offsetBy(dx: -60, dy: 20)
        h.coordinator.setGroupContentFrame(groupID, to: moved)
        await h.coordinator.waitForFrameSync()
        #expect(pip.containers[W.chromeDocs] == h.coordinator.group(groupID)?.contentFrame)
    }

    @Test func onlyGroupedWindowsGoIntoPictureInPicture() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let (_, pip, _, _) = try await setUp(h)
        _ = await h.coordinator.setPictureInPicture(true, for: W.finder)
        #expect(pip.open[W.finder] == nil)
        #expect(h.coordinator.notices.last?.message.contains("group") == true)
    }

    @Test func detachingTheTabClosesItsPanel() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let (_, pip, _, chrome) = try await setUp(h)
        await h.coordinator.togglePictureInPicture(chrome)
        await h.coordinator.detachTab(chrome, at: nil)
        #expect(pip.open[W.chromeDocs] == nil)
        #expect(!h.coordinator.isInPictureInPicture(W.chromeDocs))
    }

    @Test func panelHidesWhileItsWindowIsFocused() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let (_, pip, terminal, chrome) = try await setUp(h)
        await h.coordinator.togglePictureInPicture(chrome)
        await h.coordinator.selectTab(chrome)
        #expect(pip.visible[W.chromeDocs] == false)
        await h.coordinator.selectTab(terminal)
        #expect(pip.visible[W.chromeDocs] == true)
    }

    @Test func clickingThePanelSelectsTheTab() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let (groupID, pip, _, chrome) = try await setUp(h)
        await h.coordinator.togglePictureInPicture(chrome)
        pip.onActivate(W.chromeDocs)
        try await eventually { h.coordinator.group(groupID)?.activeTabID == chrome }
        try await eventually { h.coordinator.focusedWindow == W.chromeDocs }
    }

    @Test func closingTheWindowClosesThePanel() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let (_, pip, _, chrome) = try await setUp(h)
        await h.coordinator.togglePictureInPicture(chrome)
        await h.engine.simulateWindowClosed(W.chromeDocs)
        try await eventually { pip.open[W.chromeDocs] == nil }
        #expect(!h.coordinator.isInPictureInPicture(W.chromeDocs))
    }

    @Test func panelClosedByTheUserIsForgotten() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let (_, pip, _, chrome) = try await setUp(h)
        await h.coordinator.togglePictureInPicture(chrome)
        pip.userCloses(W.chromeDocs)
        #expect(!h.coordinator.isInPictureInPicture(W.chromeDocs))
    }

    @Test func pictureInPictureWindowsAreNeverMinimized() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let (groupID, _, _, chrome) = try await setUp(h)
        await h.coordinator.togglePictureInPicture(chrome)
        await h.coordinator.setMinimizesInactiveTabs(groupID, true)
        #expect(await h.engine.windows.first { $0.id == W.chromeDocs }?.isMinimized == false)
        #expect(!h.coordinator.minimizesWhenInactive(W.chromeDocs))
    }

    @Test func minimizedWindowIsRestoredFirstBecauseItDrawsNothing() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let (groupID, pip, _, chrome) = try await setUp(h)
        await h.coordinator.setMinimizesInactiveTabs(groupID, true)
        #expect(await h.engine.windows.first { $0.id == W.chromeDocs }?.isMinimized == true)
        await h.coordinator.togglePictureInPicture(chrome)
        #expect(await h.engine.windows.first { $0.id == W.chromeDocs }?.isMinimized == false)
        #expect(pip.open[W.chromeDocs] != nil)
        #expect(h.coordinator.focusedWindow == W.terminal)
    }

    /// PiP of a third, hidden tab while two tabs are side by side (Claude via MCP, 2026-12-26):
    /// the brought-back window must not stay on top of either pane.
    @Test func bringingBackAWindowForPictureInPictureKeepsBothSplitPanesOnTop() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let (groupID, pip, terminal, chrome) = try await setUp(h)
        _ = try #require(await h.coordinator.addWindow(W.vsCode, to: groupID))
        let code = try #require(h.coordinator.group(groupID)?.tabs.last?.id)
        await h.coordinator.setMinimizesInactiveTabs(groupID, true)
        await h.coordinator.selectTab(chrome)
        await h.coordinator.showSideBySide(code, with: chrome)
        try await settle()
        #expect(h.coordinator.isOffScreen(W.terminal)) // hidden (⌘H) or minimized
        await h.engine.resetCalls()
        await h.coordinator.togglePictureInPicture(terminal)
        #expect(pip.open[W.terminal] != nil)
        let focuses = await h.engine.calls.compactMap { call -> WindowIdentifier? in
            if case let .focus(id) = call { return id } else { return nil }
        }
        #expect(Array(focuses.suffix(2)) == [W.chromeDocs, W.vsCode])
        try await settle()
        // Refocusing the panes must not hide the window again: a hidden app draws nothing.
        #expect(!h.coordinator.isOffScreen(W.terminal))
    }

    @Test func missingScreenRecordingPermissionIsExplained() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let (_, pip, _, chrome) = try await setUp(h)
        pip.failWith = .permissionDenied
        await h.coordinator.togglePictureInPicture(chrome)
        #expect(!h.coordinator.isInPictureInPicture(W.chromeDocs))
        #expect(h.coordinator.notices.last?.message.contains("Screen Recording") == true)
    }

    @Test func hotkeyTogglesTheFocusedWindow() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let (_, pip, _, _) = try await setUp(h)
        await h.coordinator.perform(.togglePictureInPicture)
        #expect(pip.open[W.terminal] != nil)
        #expect(pip.visible[W.terminal] == false) // it is the focused window
        await h.coordinator.perform(.togglePictureInPicture)
        #expect(pip.open[W.terminal] == nil)
    }
}
