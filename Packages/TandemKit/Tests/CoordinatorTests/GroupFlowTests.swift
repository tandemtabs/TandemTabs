import CoreGraphics
import Foundation
import GroupManager
import TandemCore
import TandemTesting
import TandemUI
import Testing
@testable import Coordinator

private typealias W = FakeWindowEngine

@MainActor
@Suite struct GroupFlowTests {
    // MARK: Create

    @Test func createGroupFromFrontWindow() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let groupID = try await h.startWithGroup(front: W.terminal)

        let group = try #require(h.coordinator.group(groupID))
        #expect(group.tabs.count == 1)
        #expect(group.contentFrame == Harness.content)
        #expect(group.tabs[0].preGroupFrame == Harness.frame)
        #expect(group.tabs[0].reference.bundleIdentifier == "com.apple.Terminal")
        #expect(h.coordinator.boundWindow(of: group.tabs[0].id) == W.terminal)
        #expect(await h.engine.calls(of: .setFrame) == [.setFrame(Harness.content, W.terminal)])
        #expect(h.coordinator.mostRecentGroupID == groupID)

        let bar = try #require(h.bar(for: groupID))
        #expect(bar.isShown)
        #expect(bar.shownFrames.last == Harness.content)
        try await eventually { h.ordering.calls.contains(.init(groupID: groupID, window: W.terminal)) }
    }

    @Test func createWithoutFrontWindowPostsNotice() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        await h.start()
        #expect(await h.coordinator.createGroupFromFrontWindow() == nil)
        #expect(h.coordinator.workspace.groups.isEmpty)
        #expect(h.coordinator.notices.last?.severity == .info)
    }

    @Test func createFailsWhenWindowCannotBeResized() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        await h.start()
        try await h.userFocus(W.finder)
        await h.engine.script(.error(.unsupported(W.finder, operation: "setFrame")), on: .setFrame)
        #expect(await h.coordinator.createGroupFromFrontWindow() == nil)
        #expect(h.coordinator.workspace.groups.isEmpty)
        let notice = try #require(h.coordinator.notices.last)
        #expect(notice.engineError == .unsupported(W.finder, operation: "setFrame"))
    }

    @Test func refusesWindowAlreadyInAGroupAndDialogs() async throws {
        var windows = FakeWindowEngine.mockWindows
        windows.append(WindowDescriptor(
            id: WindowIdentifier(pid: 2000, token: 50), bundleIdentifier: "com.example.app", appName: "Example",
            title: "Save", frame: Harness.frame, subrole: "AXDialog"
        ))
        let h = Harness(windows: windows)
        defer { h.cleanUp() }
        let groupID = try await h.startWithGroup(front: W.terminal)
        #expect(await h.coordinator.addWindow(W.terminal, to: groupID) == nil)
        #expect(await h.coordinator.addWindow(WindowIdentifier(pid: 2000, token: 50), to: groupID) == nil)
        #expect(h.coordinator.group(groupID)?.tabs.count == 1)
        #expect(h.coordinator.notices.count == 2)
    }

    // MARK: Add / select

    @Test func addWindowSyncsFrameBeforeFocus() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let groupID = try await h.startWithGroup(front: W.terminal)
        try await h.userFocus(W.chromeDocs)
        await h.engine.resetCalls()

        let tabID = try #require(await h.coordinator.addFrontWindowToRecentGroup())
        let group = try #require(h.coordinator.group(groupID))
        #expect(group.tabs.map(\.id).last == tabID)
        #expect(group.activeTabID == tabID)
        #expect(group.tabs.last?.preGroupFrame == Harness.frame)
        let calls = await h.engine.calls
        let setIndex = try #require(calls.firstIndex(of: .setFrame(Harness.content, W.chromeDocs)))
        let focusIndex = try #require(calls.firstIndex(of: .focus(W.chromeDocs)))
        #expect(setIndex < focusIndex)
    }

    @Test func addWithoutGroupPostsNotice() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        await h.start()
        try await h.userFocus(W.terminal)
        #expect(await h.coordinator.addFrontWindowToRecentGroup() == nil)
        #expect(h.coordinator.notices.last?.message.contains("⌃⌥T") == true)
    }

    @Test func addRollsBackWhenWindowRefusesToMove() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let groupID = try await h.startWithGroup(front: W.terminal)
        await h.engine.script(.error(.unsupported(W.slack, operation: "setFrame")), on: .setFrame, window: W.slack)
        #expect(await h.coordinator.addWindow(W.slack, to: groupID) == nil)
        #expect(h.coordinator.group(groupID)?.tabs.count == 1)
        #expect(h.coordinator.tabID(boundTo: W.slack) == nil)
        #expect(h.coordinator.notices.last?.engineError == .unsupported(W.slack, operation: "setFrame"))
    }

    @Test func selectTabSyncsIncomingFrameThenFocusesThenOrdersBar() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let groupID = try await h.startWithGroup(front: W.terminal)
        let terminalTab = try #require(h.coordinator.group(groupID)?.tabs.first?.id)
        try #require(await h.coordinator.addWindow(W.vsCode, to: groupID) != nil)
        // Terminal (inactive, behind VS Code) drifted, e.g. the app restored its own frame.
        await h.engine.simulateUserMove(W.terminal, to: Harness.content.offsetBy(dx: 15, dy: 0))
        try await settle()
        await h.engine.resetCalls()
        h.ordering.reset()
        await h.sleeps.reset()

        await h.coordinator.selectTab(terminalTab)
        #expect(h.coordinator.group(groupID)?.activeTabID == terminalTab)
        #expect(await h.engine.calls == [.setFrame(Harness.content, W.terminal), .focus(W.terminal)])
        try await eventually { h.ordering.calls.filter { $0.window == W.terminal }.count >= 4 }
        let sleeps = await h.sleeps.requests
        #expect(sleeps.prefix(3) == [.milliseconds(50), .milliseconds(100), .milliseconds(150)])
    }

    @Test func defaultOrderingScheduleMatchesADR0005() {
        #expect(CoordinatorEnvironment.defaultOrderingSchedule == [.zero, .milliseconds(50), .milliseconds(150), .milliseconds(300)])
    }

    @Test func focusFailureKeepsPreviousTabAndSurfacesError() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let groupID = try await h.startWithGroup(front: W.terminal)
        let chromeTab = try #require(await h.coordinator.addWindow(W.chromeDocs, to: groupID))
        let terminalTab = try #require(h.coordinator.group(groupID)?.tabs.first?.id)
        #expect(h.coordinator.group(groupID)?.activeTabID == chromeTab)

        await h.engine.script(.timeout(), on: .focus, window: W.terminal)
        await h.coordinator.selectTab(terminalTab)
        #expect(h.coordinator.group(groupID)?.activeTabID == chromeTab)
        #expect(h.coordinator.notices.last?.engineError == .timeout(W.terminal.pid))
        #expect(h.coordinator.unresponsivePIDs.contains(W.terminal.pid))
        #expect(h.bar(for: groupID)?.lastStatuses[terminalTab] == .unresponsive)
    }

    @Test func selectingUnboundTabDoesNotFocusAnything() async throws {
        let first = Harness()
        let groupID = try await first.startWithGroup(front: W.terminal)
        _ = try #require(await first.coordinator.addWindow(W.slack, to: groupID))
        await first.coordinator.flush()
        first.coordinator.stop()

        // Restart with Slack running but its window not open yet.
        let h = Harness(windows: FakeWindowEngine.mockWindows.filter { $0.id != W.slack }, directory: first.directory)
        defer { h.cleanUp() }
        await h.start()
        let slackTab = try #require(h.coordinator.group(groupID)?.tabs.last?.id)
        #expect(h.coordinator.boundWindow(of: slackTab) == nil)
        await h.engine.resetCalls()

        await h.coordinator.selectTab(slackTab)
        #expect(await h.engine.calls(of: .focus).isEmpty)
        #expect(h.coordinator.notices.last?.severity == .warning)
    }

    @Test func hotkeyNavigationWrapsAndSelectsByNumber() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let groupID = try await h.startWithGroup(front: W.terminal)
        _ = try #require(await h.coordinator.addWindow(W.chromeDocs, to: groupID))
        _ = try #require(await h.coordinator.addWindow(W.vsCode, to: groupID))
        let tabs = try #require(h.coordinator.group(groupID)?.tabs.map(\.id))
        #expect(h.coordinator.group(groupID)?.activeTabID == tabs[2])

        let hotkeys = FakeHotkeys()
        h.coordinator.installHotkeys(using: hotkeys)
        #expect(hotkeys.registered.count == 16)

        hotkeys.press(.nextTab)
        try await eventually { h.coordinator.group(groupID)?.activeTabID == tabs[0] }
        hotkeys.press(.previousTab)
        try await eventually { h.coordinator.group(groupID)?.activeTabID == tabs[2] }
        hotkeys.press(.selectTab(number: 2))
        try await eventually { h.coordinator.group(groupID)?.activeTabID == tabs[1] }
        hotkeys.press(.selectTab(number: 9))
        try await eventually { h.coordinator.group(groupID)?.activeTabID == tabs[2] }
    }

    @Test func hotkeysCreateAndAdd() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        await h.start()
        let hotkeys = FakeHotkeys()
        h.coordinator.installHotkeys(using: hotkeys)
        try await h.userFocus(W.terminal)
        hotkeys.press(.newGroupFromFrontWindow)
        try await eventually { h.coordinator.workspace.groups.count == 1 }
        try await h.userFocus(W.finder)
        hotkeys.press(.addFrontWindowToGroup)
        try await eventually { h.coordinator.workspace.groups.first?.tabs.count == 2 }
    }

    @Test func unavailableHotkeysAreReported() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let hotkeys = FakeHotkeys()
        hotkeys.refuse = [.newGroupFromFrontWindow]
        h.coordinator.installHotkeys(using: hotkeys)
        #expect(h.coordinator.notices.last?.message.contains("⌃⌥T") == true)
    }

    // MARK: Reorder / rename

    @Test func reorderAppliesFullOrderAndIgnoresInvalidOnes() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let groupID = try await h.startWithGroup(front: W.terminal)
        _ = try #require(await h.coordinator.addWindow(W.chromeDocs, to: groupID))
        _ = try #require(await h.coordinator.addWindow(W.vsCode, to: groupID))
        let tabs = try #require(h.coordinator.group(groupID)?.tabs.map(\.id))

        let bar = try #require(h.bar(for: groupID))
        bar.intents.reorder([tabs[2], tabs[0], tabs[1]])
        #expect(h.coordinator.group(groupID)?.tabs.map(\.id) == [tabs[2], tabs[0], tabs[1]])
        h.coordinator.reorderTabs(in: groupID, order: [tabs[0]])
        #expect(h.coordinator.group(groupID)?.tabs.map(\.id) == [tabs[2], tabs[0], tabs[1]])
        #expect(bar.lastGroup.tabs.map(\.id) == [tabs[2], tabs[0], tabs[1]])

        bar.intents.rename("  Work ")
        #expect(h.coordinator.group(groupID)?.name == "Work")
    }

    // MARK: Remove / detach / close / ungroup

    @Test func removeTabRestoresPreGroupFrameAndNeverCloses() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let groupID = try await h.startWithGroup(front: W.terminal)
        let chromeTab = try #require(await h.coordinator.addWindow(W.chromeDocs, to: groupID))
        await h.engine.resetCalls()

        await h.coordinator.removeTab(chromeTab)
        #expect(h.coordinator.group(groupID)?.tabs.count == 1)
        #expect(h.coordinator.binding(of: chromeTab) == nil)
        let calls = await h.engine.calls
        #expect(calls.contains(.setFrame(Harness.frame, W.chromeDocs)))
        #expect(!calls.contains { $0.operation == .close })
        // The removed window was focused, so the remaining tab is shown.
        #expect(calls.last == .focus(W.terminal))
    }

    @Test func removingLastTabDeletesGroupAndClosesBar() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let groupID = try await h.startWithGroup(front: W.terminal)
        let bar = try #require(h.bar(for: groupID))
        let tab = try #require(h.coordinator.group(groupID)?.tabs.first?.id)
        bar.intents.remove(tab)
        try await eventually { h.coordinator.workspace.groups.isEmpty }
        #expect(bar.isClosed)
        try await eventually { await h.engine.windows.first { $0.id == W.terminal }?.frame == Harness.frame }
    }

    @Test func restoreFailureIsReportedButTabStaysRemoved() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let groupID = try await h.startWithGroup(front: W.terminal)
        let chromeTab = try #require(await h.coordinator.addWindow(W.chromeDocs, to: groupID))
        await h.engine.script(.timeout(), on: .setFrame, window: W.chromeDocs)
        await h.coordinator.removeTab(chromeTab)
        #expect(h.coordinator.group(groupID)?.tabs.count == 1)
        #expect(h.coordinator.notices.contains { $0.engineError == .timeout(W.chromeDocs.pid) && $0.message.contains("original frame") })
    }

    @Test func detachOffsetsFrameAndFocusesWindow() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let groupID = try await h.startWithGroup(front: W.terminal)
        let chromeTab = try #require(await h.coordinator.addWindow(W.chromeDocs, to: groupID))
        await h.engine.resetCalls()
        await h.coordinator.detachTab(chromeTab, at: nil)
        let calls = await h.engine.calls
        #expect(calls.contains(.setFrame(Harness.frame.offsetBy(dx: 30, dy: 30), W.chromeDocs)))
        #expect(calls.last == .focus(W.chromeDocs))
        #expect(h.coordinator.group(groupID)?.tabs.count == 1)
    }

    @Test func closeWindowKeepsTabUntilWindowDisappears() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let groupID = try await h.startWithGroup(front: W.terminal)
        let chromeTab = try #require(await h.coordinator.addWindow(W.chromeDocs, to: groupID))

        // The app refuses (e.g. a save prompt is cancelled → the engine reports failure).
        await h.engine.script(.error(.axFailure(code: -25200, operation: "close")), on: .close)
        await h.coordinator.closeWindow(of: chromeTab)
        #expect(h.coordinator.group(groupID)?.tabs.count == 2)
        #expect(h.coordinator.notices.last?.engineError == .axFailure(code: -25200, operation: "close"))

        await h.coordinator.closeWindow(of: chromeTab)
        #expect(await h.engine.calls(of: .close).count == 2)
        try await eventually { h.coordinator.group(groupID)?.tabs.count == 1 }
        #expect(h.coordinator.notices.last?.message.contains("closed") == true)
        // The closed window had the focus, so the remaining tab is shown.
        try await eventually { await h.engine.calls.last == .focus(W.terminal) }
    }

    /// ADR-0013: a closed window's tab is removed at once.
    @Test func userClosingWindowRemovesTabImmediately() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let groupID = try await h.startWithGroup(front: W.terminal)
        _ = try #require(await h.coordinator.addWindow(W.chromeDocs, to: groupID))
        await h.engine.simulateWindowClosed(W.chromeDocs)
        try await eventually { h.coordinator.group(groupID)?.tabs.count == 1 }
        #expect(h.coordinator.notices.last?.severity == .info)
        #expect(h.coordinator.notices.last?.message.contains("closed") == true)
    }

    /// ADR-0013: closing the active tab's window hands over to the next tab; the bar stays up.
    @Test func closingTheActiveWindowKeepsTheBarUp() async throws {
        let h = Harness(barHideDelay: .seconds(5))
        defer { h.cleanUp() }
        let groupID = try await h.startWithGroup(front: W.terminal)
        _ = try #require(await h.coordinator.addWindow(W.chromeDocs, to: groupID))
        try await h.userFocus(W.chromeDocs)
        let bar = try #require(h.bar(for: groupID))
        let hidesBefore = bar.hideCount

        await h.engine.simulateFocus(nil)
        await h.engine.simulateWindowClosed(W.chromeDocs)
        try await eventually { h.coordinator.focusedWindow == W.terminal }
        #expect(bar.isShown)
        #expect(bar.hideCount == hidesBefore)
    }

    /// Switching to an ungrouped window still hides the bar, after `barHideDelay`.
    @Test func focusLeavingTheGroupHidesTheBarAfterTheDelay() async throws {
        let h = Harness(barHideDelay: .milliseconds(500)) // the test sleep scales this to 10 ms
        defer { h.cleanUp() }
        let groupID = try await h.startWithGroup(front: W.terminal)
        let bar = try #require(h.bar(for: groupID))
        try await h.userFocus(W.finder)
        #expect(bar.lowerCount > 0) // dropped below the other app's windows at once
        try await eventually { !bar.isShown }
    }

    @Test func ungroupRestoresEveryFrame() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let groupID = try await h.startWithGroup(front: W.terminal)
        _ = try #require(await h.coordinator.addWindow(W.chromeDocs, to: groupID))
        _ = try #require(await h.coordinator.addWindow(W.vsCode, to: groupID))
        let bar = try #require(h.bar(for: groupID))
        await h.engine.resetCalls()

        await h.coordinator.ungroupAll()
        #expect(h.coordinator.workspace.groups.isEmpty)
        #expect(h.coordinator.bindings.isEmpty)
        #expect(bar.isClosed)
        let setFrames = await h.engine.calls(of: .setFrame)
        #expect(Set(setFrames.map { "\($0)" }) == Set([W.terminal, W.chromeDocs, W.vsCode].map {
            "\(FakeWindowEngine.Call.setFrame(Harness.frame, $0))"
        }))
    }

    // MARK: Bar visibility

    @Test func barShowsOnlyWhileAMemberIsFrontmost() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let groupID = try await h.startWithGroup(front: W.terminal)
        let bar = try #require(h.bar(for: groupID))
        #expect(bar.isShown)
        try await h.userFocus(W.slack)
        #expect(!bar.isShown)
        try await h.userFocus(W.terminal)
        #expect(bar.isShown)
        await h.engine.simulateFocus(nil)
        try await eventually { !bar.isShown }
    }

    @Test func focusingAnInactiveMemberMakesItActive() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let groupID = try await h.startWithGroup(front: W.terminal)
        _ = try #require(await h.coordinator.addWindow(W.chromeDocs, to: groupID))
        let terminalTab = try #require(h.coordinator.group(groupID)?.tabs.first?.id)
        try await h.userFocus(W.terminal) // e.g. ⌘-Tab to Terminal
        #expect(h.coordinator.group(groupID)?.activeTabID == terminalTab)
    }

    @Test func applicationActivationAndMouseUpReorderBar() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let groupID = try await h.startWithGroup(front: W.terminal)
        try await eventually { h.ordering.calls.count >= 4 }
        try await settle()
        h.ordering.reset()
        h.coordinator.noteApplicationActivated(pid: W.terminal.pid)
        try await eventually { h.ordering.calls.count == 4 }
        h.coordinator.noteApplicationActivated(pid: W.slack.pid)
        try await settle()
        #expect(h.ordering.calls.count == 4)
        h.coordinator.noteMouseUp()
        try await eventually { h.ordering.calls.count == 8 }
        #expect(h.ordering.calls.allSatisfy { $0 == .init(groupID: groupID, window: W.terminal) })
    }
}
