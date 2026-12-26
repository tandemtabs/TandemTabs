import CoreGraphics
import Foundation
import GroupManager
import Persistence
import TandemCore
import TandemTesting
import TandemUI
import Testing
@testable import Coordinator

private typealias W = FakeWindowEngine

@MainActor
@Suite struct EventAndFrameTests {
    // MARK: Follow (echo-free)

    @Test func userMovingActiveWindowMovesTheOthersWithoutEcho() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let groupID = try await h.startWithGroup(front: W.terminal)
        _ = try #require(await h.coordinator.addWindow(W.chromeDocs, to: groupID))
        _ = try #require(await h.coordinator.addWindow(W.vsCode, to: groupID)) // active
        await h.engine.resetCalls()

        let moved = Harness.content.offsetBy(dx: 100, dy: 40)
        await h.engine.simulateUserMove(W.vsCode, to: moved)
        try await eventually { h.coordinator.group(groupID)?.contentFrame == moved }
        await h.coordinator.waitForFrameSync()
        let setFrames = await h.engine.calls(of: .setFrame)
        #expect(setFrames.count == 2)
        #expect(setFrames.contains(.setFrame(moved, W.terminal)))
        #expect(setFrames.contains(.setFrame(moved, W.chromeDocs)))
        #expect(!setFrames.contains { if case .setFrame(_, W.vsCode) = $0 { true } else { false } })
        #expect(h.bar(for: groupID)?.shownFrames.last == moved)

        // An engine echo of our own setFrame on another member is dropped: no new calls.
        await h.engine.resetCalls()
        let echo = try #require(await h.engine.windows.first { $0.id == W.terminal })
        await h.engine.emit(.changed(echo, .moved))
        // An echo for the active member at the content frame is a no-op too.
        let activeEcho = try #require(await h.engine.windows.first { $0.id == W.vsCode })
        await h.engine.emit(.changed(activeEcho, .moved))
        try await settle()
        await h.coordinator.waitForFrameSync()
        #expect(await h.engine.calls(of: .setFrame).isEmpty)
        #expect(h.coordinator.group(groupID)?.contentFrame == moved)
    }

    @Test func movingAnInactiveMemberDoesNotMoveTheGroup() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let groupID = try await h.startWithGroup(front: W.terminal)
        _ = try #require(await h.coordinator.addWindow(W.chromeDocs, to: groupID)) // active
        await h.engine.resetCalls()
        await h.engine.simulateUserMove(W.terminal, to: Harness.content.offsetBy(dx: 300, dy: 0))
        try await settle()
        #expect(await h.engine.calls(of: .setFrame).isEmpty)
        #expect(h.coordinator.group(groupID)?.contentFrame == Harness.content)
    }

    @Test func barDragMovesWholeGroupAndPersists() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let groupID = try await h.startWithGroup(front: W.terminal)
        _ = try #require(await h.coordinator.addWindow(W.chromeDocs, to: groupID))
        let bar = try #require(h.bar(for: groupID))
        bar.intents.moveGroup(CGSize(width: 10, height: 5), false)
        bar.intents.moveGroup(CGSize(width: 50, height: 20), false)
        bar.intents.moveGroup(CGSize(width: 60, height: 30), true)
        await h.coordinator.waitForFrameSync()
        let target = Harness.content.offsetBy(dx: 60, dy: 30)
        #expect(h.coordinator.group(groupID)?.contentFrame == target)
        let frames = await h.engine.windows.filter { [W.terminal, W.chromeDocs].contains($0.id) }.map(\.frame)
        #expect(frames == [target, target])
        await h.coordinator.flush()
        let saved = try await h.store.load().workspaces.first?.groups.first?.contentFrame
        #expect(saved == target)
    }

    // MARK: Negotiation (ADR-0004)

    @Test func rejectedFrameGrowsGroupToLargestMinimum() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let groupID = try await h.startWithGroup(front: W.terminal)
        await h.engine.setMinimumSize(CGSize(width: 1200, height: 700), for: W.chromeDocs)
        _ = try #require(await h.coordinator.addWindow(W.chromeDocs, to: groupID))

        let expected = CGRect(origin: Harness.content.origin, size: CGSize(width: 1200, height: 700))
        #expect(h.coordinator.group(groupID)?.contentFrame == expected)
        let terminal = await h.engine.windows.first { $0.id == W.terminal }?.frame
        #expect(terminal == expected)
        #expect(h.coordinator.minimizeFallback.isEmpty)
    }

    @Test func memberSmallerThanGroupIsCenteredBehind() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let groupID = try await h.startWithGroup(front: W.terminal)
        // The app snaps to its own grid and keeps a smaller size (Terminal-like).
        let snapped = CGRect(x: Harness.content.minX, y: Harness.content.minY, width: 1094, height: 680)
        await h.engine.script(.rejectFrame(actual: snapped), on: .setFrame, window: W.chromeDocs)
        _ = try #require(await h.coordinator.addWindow(W.chromeDocs, to: groupID))
        let centered = FrameMath.centered(snapped.size, in: Harness.content)
        #expect(await h.engine.calls(of: .setFrame).contains(.setFrame(centered, W.chromeDocs)))
        #expect(h.coordinator.group(groupID)?.contentFrame == Harness.content)
    }

    /// Owner test 2026-12-01: overhang the user cannot see (past the screen edge) must not trigger
    /// the Minimize fallback; inactive members simply stay behind the active one.
    @Test func offscreenOverhangIsNotMinimized() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        h.screen = CGRect(x: 0, y: 25, width: 1440, height: 875)
        let groupID = try await h.startWithGroup(front: W.terminal)
        // Wider than the screen: the extra width hangs off-screen, which nobody sees.
        await h.engine.setMinimumSize(CGSize(width: 1600, height: 700), for: W.chromeDocs)
        let chromeTab = try #require(await h.coordinator.addWindow(W.chromeDocs, to: groupID))
        #expect(!h.coordinator.minimizeFallback.contains(W.chromeDocs))
        #expect(h.coordinator.group(groupID)?.activeTabID == chromeTab)

        let terminalTab = try #require(h.coordinator.group(groupID)?.tabs.first?.id)
        await h.coordinator.selectTab(terminalTab)
        #expect(await h.engine.visibility[W.chromeDocs] != .hidden)
        #expect(h.bar(for: groupID)?.lastStatuses[chromeTab] != .minimized)
    }

    @Test func negotiationMath() {
        let target = CGRect(x: 100, y: 100, width: 800, height: 600)
        let grown = FrameMath.negotiatedFrame(target: target, accepted: [CGRect(x: 100, y: 100, width: 900, height: 500)], screen: nil)
        #expect(grown == CGRect(x: 100, y: 100, width: 900, height: 600))
        let clamped = FrameMath.negotiatedFrame(
            target: target, accepted: [CGRect(x: 0, y: 0, width: 2000, height: 600)], screen: CGRect(x: 0, y: 25, width: 1440, height: 875)
        )
        #expect(clamped == CGRect(x: 0, y: 100, width: 1440, height: 600))
        #expect(FrameMath.approximatelyEqual(target, target.insetBy(dx: 0.5, dy: 0.5)))
        #expect(!FrameMath.approximatelyEqual(target, target.insetBy(dx: 2, dy: 0)))
        #expect(FrameMath.peek(of: CGRect(x: 90, y: 100, width: 820, height: 600), outside: target) == 10)
        #expect(FrameMath.contentFrame(forWindowFrame: target, barHeight: 34) == CGRect(x: 100, y: 134, width: 800, height: 566))
        #expect(FrameMath.detachFrame(preGroupFrame: target, droppedAt: nil) == target.offsetBy(dx: 30, dy: 30))
    }

    // MARK: Minimized / fullscreen / hidden native tab

    @Test func minimizedMemberIsDimmedAndSelectingDeminimizes() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let groupID = try await h.startWithGroup(front: W.terminal)
        let chromeTab = try #require(await h.coordinator.addWindow(W.chromeDocs, to: groupID))
        let terminalTab = try #require(h.coordinator.group(groupID)?.tabs.first?.id)
        await h.coordinator.selectTab(terminalTab)
        await h.engine.simulateChange(W.chromeDocs, .minimized) { $0.isMinimized = true }
        try await eventually { h.bar(for: groupID)?.lastStatuses[chromeTab] == .minimized }
        #expect(TabStatus.minimized.isDimmed)
        await h.engine.resetCalls()

        await h.coordinator.selectTab(chromeTab)
        let calls = await h.engine.calls
        #expect(calls.first == .setVisibility(.visible, W.chromeDocs, .minimize))
        #expect(calls.last == .focus(W.chromeDocs))
        #expect(h.bar(for: groupID)?.lastStatuses[chromeTab] == nil)
    }

    @Test func fullscreenMemberIsUnsupportedAndNeverResized() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let groupID = try await h.startWithGroup(front: W.terminal)
        let chromeTab = try #require(await h.coordinator.addWindow(W.chromeDocs, to: groupID))
        h.coordinator.fullscreenFillsGroup = false // native full screen kept (ADR-0014 off)
        let fullscreen = CGRect(x: 0, y: 0, width: 1728, height: 1117)
        await h.engine.simulateChange(W.chromeDocs, .fullscreenChanged) { $0.isFullscreen = true; $0.frame = fullscreen }
        try await eventually { h.bar(for: groupID)?.lastStatuses[chromeTab] == .fullscreenUnsupported }
        #expect(h.bar(for: groupID)?.isShown == false) // never over a fullscreen Space
        await h.engine.resetCalls()

        // Moving the group never touches the fullscreen window.
        h.coordinator.setGroupContentFrame(groupID, to: Harness.content.offsetBy(dx: 20, dy: 0))
        await h.coordinator.waitForFrameSync()
        #expect(await h.engine.calls(of: .setFrame) == [.setFrame(Harness.content.offsetBy(dx: 20, dy: 0), W.terminal)])

        // Creating a group from a fullscreen window is refused.
        await h.coordinator.ungroup(groupID)
        try await h.userFocus(W.chromeDocs)
        #expect(await h.coordinator.createGroupFromFrontWindow() == nil)
        #expect(h.coordinator.notices.last?.message.contains("full screen") == true)
    }

    @Test func hiddenNativeTabIsDimmedNotClosed() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let groupID = try await h.startWithGroup(front: W.terminal)
        let finderTab = try #require(await h.coordinator.addWindow(W.finder, to: groupID))
        await h.engine.simulateNativeTabHidden(W.finder)
        await h.coordinator.reconcile()
        #expect(h.coordinator.binding(of: finderTab) == .bound(W.finder))
        #expect(h.coordinator.hiddenNativeTabs.contains(W.finder))
        #expect(h.bar(for: groupID)?.lastStatuses[finderTab] == .hiddenNativeTab)
        #expect(TabStatus.hiddenNativeTab.isDimmed)

        await h.coordinator.selectTab(finderTab)
        #expect(await h.engine.calls.last == .focus(W.finder))
        #expect(!h.coordinator.hiddenNativeTabs.contains(W.finder))
    }

    // MARK: App lifecycle and re-binding

    /// ADR-0013: quitting an app removes its tabs.
    @Test func appQuitRemovesItsTabs() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let groupID = try await h.startWithGroup(front: W.terminal)
        _ = try #require(await h.coordinator.addWindow(W.chromeDocs, to: groupID))
        _ = try #require(await h.coordinator.addWindow(W.chromePR, to: groupID))
        let terminalTab = try #require(h.coordinator.group(groupID)?.tabs.first?.id)
        await h.coordinator.selectTab(terminalTab)

        await h.engine.simulateAppTerminated(W.chromeDocs.pid)
        try await eventually { h.coordinator.group(groupID)?.tabs.map(\.id) == [terminalTab] }
        #expect(h.coordinator.notices.contains { $0.message.contains("was closed") || $0.message.contains("quit") })
        #expect(h.coordinator.bindings.count == 1)
    }

    /// ADR-0013: the active tab's app quits while the user is in it: the next tab comes forward
    /// and the bar never hides, even when macOS moved the focus to another app first.
    @Test func quittingTheActiveTabsAppHandsOverWithoutHidingTheBar() async throws {
        let h = Harness(barHideDelay: .seconds(5))
        defer { h.cleanUp() }
        let groupID = try await h.startWithGroup(front: W.terminal)
        _ = try #require(await h.coordinator.addWindow(W.slack, to: groupID))
        let terminalTab = try #require(h.coordinator.group(groupID)?.tabs.first?.id)
        try await h.userFocus(W.slack)
        let bar = try #require(h.bar(for: groupID))
        #expect(bar.isShown)
        let hidesBefore = bar.hideCount

        await h.engine.simulateFocus(W.finder) // macOS activates another app first
        await h.engine.simulateAppTerminated(W.slack.pid)
        try await eventually { await h.engine.calls.last == .focus(W.terminal) }
        #expect(h.coordinator.group(groupID)?.activeTabID == terminalTab)
        try await eventually { h.coordinator.focusedWindow == W.terminal }
        #expect(bar.isShown)
        #expect(bar.hideCount == hidesBefore)
    }

    /// A tab that is not bound at launch (its window is not open yet) rebinds when the window
    /// appears within the launch grace period.
    @Test func tabRebindsWhenItsWindowOpensAfterLaunch() async throws {
        let first = Harness()
        let groupID = try await first.startWithGroup(front: W.terminal)
        _ = try #require(await first.coordinator.addWindow(W.chromeDocs, to: groupID))
        await first.coordinator.flush()
        first.coordinator.stop()

        let windows = FakeWindowEngine.mockWindows.filter { $0.bundleIdentifier != "com.google.Chrome" }
        let h = Harness(windows: windows, directory: first.directory)
        defer { h.cleanUp() }
        await h.start()
        let chromeTab = try #require(h.coordinator.group(groupID)?.tabs.last?.id)
        #expect(h.coordinator.boundWindow(of: chromeTab) == nil)

        await h.engine.emit(.appLaunched(4242, bundleIdentifier: "com.google.Chrome"))
        let reopened = await h.engine.simulateWindowOpened(
            pid: 4242, bundleIdentifier: "com.google.Chrome", appName: "Google Chrome",
            title: "TandemTabs – Project Plan – Google Docs", frame: CGRect(x: 0, y: 0, width: 800, height: 500)
        )
        try await eventually { h.coordinator.binding(of: chromeTab) == .bound(reopened.id) }
        await h.coordinator.waitForFrameSync()
        #expect(await h.engine.windows.first { $0.id == reopened.id }?.frame == Harness.content)
    }

    @Test func ambiguousRelaunchIsSurfacedAndUserPicks() async throws {
        let first = Harness()
        let groupID = try await first.startWithGroup(front: W.terminal)
        _ = try #require(await first.coordinator.addWindow(W.chromeDocs, to: groupID))
        await first.coordinator.flush()
        first.coordinator.stop()

        let windows = FakeWindowEngine.mockWindows.filter { $0.bundleIdentifier != "com.google.Chrome" }
        let h = Harness(windows: windows, directory: first.directory)
        defer { h.cleanUp() }
        await h.start()
        let chromeTab = try #require(h.coordinator.group(groupID)?.tabs.last?.id)

        let far = CGRect(x: 0, y: 0, width: 400, height: 300)
        let candidate = await h.engine.simulateWindowOpened(pid: 4243, bundleIdentifier: "com.google.Chrome", appName: "Google Chrome", title: "New Tab", frame: far)
        try await eventually {
            if case .ambiguous = h.coordinator.binding(of: chromeTab) { return true }
            return false
        }
        #expect(h.coordinator.notices.last?.message.contains("could match") == true)
        #expect(h.bar(for: groupID)?.lastStatuses[chromeTab] == .ambiguous(candidates: 1))

        await h.coordinator.bind(chromeTab, to: candidate.id)
        #expect(h.coordinator.binding(of: chromeTab) == .bound(candidate.id))
        #expect(await h.engine.windows.first { $0.id == candidate.id }?.frame == Harness.content)
    }

    /// ADR-0013: after the launch grace period, tabs of apps that are not running are removed;
    /// tabs of running apps whose window is not open yet stay.
    @Test func launchSweepRemovesTabsOfAppsThatDidNotReopen() async throws {
        let first = Harness()
        let groupID = try await first.startWithGroup(front: W.terminal)
        _ = try #require(await first.coordinator.addWindow(W.chromeDocs, to: groupID))
        _ = try #require(await first.coordinator.addWindow(W.slack, to: groupID))
        await first.coordinator.flush()
        first.coordinator.stop()

        let windows = FakeWindowEngine.mockWindows.filter { $0.bundleIdentifier != "com.google.Chrome" && $0.id != W.slack }
        let h = Harness(windows: windows, directory: first.directory, launchGrace: .seconds(10))
        defer { h.cleanUp() }
        let slackBundle = try #require(FakeWindowEngine.mockWindows.first { $0.id == W.slack }?.bundleIdentifier)
        h.runningApps = ["com.apple.Terminal", slackBundle] // Chrome is not running
        await h.start()
        #expect(h.coordinator.group(groupID)?.tabs.count == 3) // nothing removed during the grace period
        try await eventually { await h.sleeps.requests.contains(.seconds(10)) }

        try await eventually { h.coordinator.group(groupID)?.tabs.count == 2 }
        let left = h.coordinator.group(groupID)?.tabs.map(\.reference.bundleIdentifier)
        #expect(left == ["com.apple.Terminal", slackBundle])
        #expect(h.coordinator.notices.last?.message.contains("did not reopen") == true)
    }

    @Test func unresponsiveAppIsMarked() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let groupID = try await h.startWithGroup(front: W.terminal)
        let tab = try #require(h.coordinator.group(groupID)?.tabs.first?.id)
        await h.engine.simulateAppUnresponsive(W.terminal.pid)
        try await eventually { h.bar(for: groupID)?.lastStatuses[tab] == .unresponsive }
        #expect(h.coordinator.notices.last?.message.contains("not responding") == true)
    }

    @Test func titleChangesUpdateTheReference() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let groupID = try await h.startWithGroup(front: W.terminal)
        await h.engine.simulateTitleChange(W.terminal, to: "~/src — vim")
        try await eventually { h.coordinator.group(groupID)?.tabs.first?.reference.lastKnownTitle == "~/src — vim" }
        #expect(h.bar(for: groupID)?.lastGroup.tabs.first?.reference.lastKnownTitle == "~/src — vim")
    }

    @Test func permissionLossIsSurfaced() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        _ = try await h.startWithGroup(front: W.terminal)
        await h.engine.simulatePermissionChange(granted: false)
        try await eventually { !h.coordinator.isPermissionGranted }
        #expect(h.coordinator.notices.last?.severity == .error)
    }

    @Test func discoveryFailureOnLaunchIsSurfaced() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        await h.engine.script(.error(.permissionDenied), on: .discoverWindows)
        await h.start()
        #expect(h.coordinator.notices.last?.engineError == .permissionDenied)
        #expect(!h.coordinator.isPermissionGranted)
    }

    // MARK: Persistence

    @Test func persistenceRoundTripThroughRestart() async throws {
        let first = Harness()
        let groupID = try await first.startWithGroup(front: W.terminal)
        _ = try #require(await first.coordinator.addWindow(W.chromeDocs, to: groupID))
        _ = try #require(await first.coordinator.addWindow(W.vsCode, to: groupID))
        first.coordinator.renameGroup(groupID, to: "Work")
        let terminalTab = try #require(first.coordinator.group(groupID)?.tabs.first?.id)
        await first.coordinator.selectTab(terminalTab)
        await first.coordinator.flush()
        let savedGroup = try #require(first.coordinator.group(groupID))
        first.coordinator.stop()

        // "Restart": new engine session with new PIDs/tokens, windows back at old frames.
        let relaunched: [WindowDescriptor] = FakeWindowEngine.mockWindows.enumerated().map { index, window in
            WindowDescriptor(
                id: WindowIdentifier(pid: window.id.pid + 100, token: UInt64(100 + index)),
                bundleIdentifier: window.bundleIdentifier, appName: window.appName, title: window.title,
                frame: window.frame
            )
        }
        let second = Harness(windows: relaunched, directory: first.directory)
        defer { second.cleanUp() }
        await second.start()

        let restored = try #require(second.coordinator.workspace.groups.first)
        #expect(restored.id == savedGroup.id)
        #expect(restored.name == "Work")
        #expect(restored.tabs.map(\.id) == savedGroup.tabs.map(\.id))
        #expect(restored.activeTabID == terminalTab)
        #expect(restored.contentFrame == Harness.content)
        #expect(restored.tabs.map(\.preGroupFrame) == savedGroup.tabs.map(\.preGroupFrame))
        let expectedTokens: [UInt64] = [102, 100, 103] // Terminal, Chrome Docs, VS Code
        for (tab, token) in zip(restored.tabs, expectedTokens) {
            #expect(second.coordinator.boundWindow(of: tab.id)?.token == token)
        }
        // Members were moved back into the group frame without stealing focus.
        #expect(await second.engine.calls(of: .focus).isEmpty)
        let frames = await second.engine.windows.filter { [100, 102, 103].contains($0.id.token) }.map(\.frame)
        #expect(frames.allSatisfy { $0 == Harness.content })
    }

    /// Owner test 2026-12-01 (ADR-0011): two Terminal windows with the same title and frame, in
    /// different groups, must come back in the right groups when only TandemTabs restarts.
    @Test func identicalWindowsRebindByWindowNumberAfterRestart() async throws {
        let frame = CGRect(x: 0, y: 25, width: 1440, height: 799)
        func terminal(_ token: UInt64, cg: UInt32) -> WindowDescriptor {
            WindowDescriptor(id: WindowIdentifier(pid: 84083, token: token, cgWindowID: cg),
                             bundleIdentifier: "com.apple.Terminal", appName: "Terminal",
                             title: "omarahmed — -zsh — 204×52", frame: frame)
        }
        let finder = WindowDescriptor(id: WindowIdentifier(pid: 300, token: 3, cgWindowID: 77),
                                      bundleIdentifier: "com.apple.finder", appName: "Finder",
                                      title: "Downloads", frame: frame)
        let first = Harness(windows: [terminal(1, cg: 5646), terminal(2, cg: 6357), finder])
        await first.start()
        try await first.userFocus(terminal(1, cg: 5646).id)
        let groupA = try #require(await first.coordinator.createGroupFromFrontWindow())
        try await first.userFocus(finder.id)
        let groupB = try #require(await first.coordinator.createGroupFromFrontWindow())
        _ = try #require(await first.coordinator.addWindow(terminal(2, cg: 6357).id, to: groupB))
        await first.coordinator.flush()
        first.coordinator.stop()

        // Restart TandemTabs only: same windows (same numbers), new tokens, listed in reverse.
        let second = Harness(windows: [finder, terminal(12, cg: 6357), terminal(11, cg: 5646)], directory: first.directory)
        defer { second.cleanUp() }
        await second.start()
        let tabA = try #require(second.coordinator.group(groupA)?.tabs.first?.id)
        let tabB = try #require(second.coordinator.group(groupB)?.tabs.last?.id)
        #expect(second.coordinator.boundWindow(of: tabA)?.cgWindowID == 5646)
        #expect(second.coordinator.boundWindow(of: tabB)?.cgWindowID == 6357)
    }

    /// Performance: window titles change constantly; they are saved with the next real save or on
    /// quit, never with a disk write of their own.
    @Test func titleChangesDoNotWriteStateOnTheirOwn() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        _ = try await h.startWithGroup(front: W.terminal)
        await h.coordinator.flush()
        let url = h.store.fileURL
        try await settle(.milliseconds(100))
        let before = try Data(contentsOf: url)
        try await settle(.milliseconds(100))
        #expect(try Data(contentsOf: url) == before, "quiet baseline")
        for index in 0..<20 { await h.engine.simulateTitleChange(W.terminal, to: "build \(index)") }
        try await eventually { h.coordinator.group(h.coordinator.workspace.groups[0].id)?.tabs.first?.reference.lastKnownTitle == "build 19" }
        try await settle(.milliseconds(100)) // > saveDelay (20 ms)
        #expect(try Data(contentsOf: url) == before)
        await h.coordinator.flush()
        #expect(try String(contentsOf: url, encoding: .utf8).contains("build 19"))
    }

    @Test func savesAreDebouncedAndFlushedOnQuit() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        _ = try await h.startWithGroup(front: W.terminal)
        try await eventually { FileManager.default.fileExists(atPath: h.store.fileURL.path) }
        h.coordinator.renameGroup(h.coordinator.workspace.groups[0].id, to: "Later")
        await h.coordinator.flush()
        #expect(try await h.store.load().workspaces.first?.groups.first?.name == "Later")
    }

    @Test func newerSchemaIsSurfacedAndNeverOverwritten() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        try FileManager.default.createDirectory(at: h.directory, withIntermediateDirectories: true)
        let newer = #"{"schemaVersion": 99, "workspaces": []}"#
        try newer.write(to: h.store.fileURL, atomically: true, encoding: .utf8)
        await h.start()
        #expect(h.coordinator.notices.first?.severity == .error)
        try await h.userFocus(W.terminal)
        _ = await h.coordinator.createGroupFromFrontWindow()
        await h.coordinator.flush()
        #expect(try String(contentsOf: h.store.fileURL, encoding: .utf8) == newer)
    }

    @Test func corruptStateIsReported() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        try FileManager.default.createDirectory(at: h.directory, withIntermediateDirectories: true)
        try "{ nope".write(to: h.store.fileURL, atomically: true, encoding: .utf8)
        await h.start()
        #expect(h.coordinator.notices.first?.severity == .warning)
        #expect(h.coordinator.workspace.groups.isEmpty)
    }
}
