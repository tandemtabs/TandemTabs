import CoreGraphics
import Foundation
import TandemCore
import TandemTesting
import TandemUI
import Testing
@testable import Coordinator

private typealias W = FakeWindowEngine

/// The "+" / menu bar window picker: candidate filtering, order and the add flow.
@MainActor
@Suite struct WindowPickerTests {
    static let ownPID = ProcessInfo.processInfo.processIdentifier
    static let dialog = WindowIdentifier(pid: 3000, token: 100)
    static let ownWindow = WindowIdentifier(pid: ownPID, token: 101)
    static let noBundle = WindowIdentifier(pid: 3001, token: 102)

    static var windowsWithExtras: [WindowDescriptor] {
        let frame = CGRect(x: 100, y: 100, width: 800, height: 600)
        return W.mockWindows + [
            WindowDescriptor(id: dialog, bundleIdentifier: "com.example.dialogs", appName: "Dialogs",
                             title: "Save?", frame: frame, subrole: "AXDialog"),
            WindowDescriptor(id: ownWindow, bundleIdentifier: "io.github.tandemtabs.TandemTabs", appName: "TandemTabs",
                             title: "Welcome", frame: frame),
            WindowDescriptor(id: noBundle, bundleIdentifier: nil, appName: "Helper", title: "Helper", frame: frame),
        ]
    }

    func ids(_ h: Harness) -> [WindowIdentifier] { h.coordinator.windowPickerItems().map(\.windowID) }

    @Test func candidatesExcludeGroupedFullscreenOwnAndNonStandardWindows() async throws {
        let h = Harness(windows: Self.windowsWithExtras)
        defer { h.cleanUp() }
        let groupID = try await h.startWithGroup(front: W.terminal)
        _ = try #require(await h.coordinator.addWindow(W.chromeDocs, to: groupID))
        await h.engine.simulateChange(W.vsCode, .fullscreenChanged) { $0.isFullscreen = true }
        await h.engine.simulateChange(W.finder, .minimized) { $0.isMinimized = true }
        try await eventually { h.coordinator.windows[W.finder]?.isMinimized == true }
        try await eventually { h.coordinator.windows[W.vsCode]?.isFullscreen == true }

        let items = h.coordinator.windowPickerItems()
        #expect(Set(items.map(\.windowID)) == [W.chromePR, W.finder, W.slack])
        let finder = try #require(items.first { $0.windowID == W.finder })
        #expect(finder.isMinimized)
        #expect(finder.appName == "Finder")
        #expect(finder.bundleIdentifier == "com.apple.finder")
        #expect(finder.title == "Downloads")
        #expect(items.first { $0.windowID == W.slack }?.isMinimized == false)
    }

    @Test func recentlyUsedAppsComeFirstThenByName() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        await h.start()
        try await h.userFocus(W.slack)
        try await h.userFocus(W.finder)
        h.coordinator.noteApplicationActivated(pid: W.MockPID.vsCode)

        let apps = h.coordinator.windowPickerItems().map(\.appName)
        #expect(apps == ["Code", "Finder", "Slack", "Google Chrome", "Google Chrome", "Terminal"])
    }

    @Test func emptyWhenEveryWindowIsGrouped() async throws {
        let h = Harness(windows: [W.mockWindows[2], W.mockWindows[4]])
        defer { h.cleanUp() }
        let groupID = try await h.startWithGroup(front: W.terminal)
        #expect(ids(h) == [W.finder])
        _ = try #require(await h.coordinator.addWindowFromPicker(W.finder, to: groupID))
        #expect(h.coordinator.windowPickerItems().isEmpty)
    }

    @Test func barPickerIntentAddsAndSelectsTheChosenWindow() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let groupID = try await h.startWithGroup(front: W.terminal)
        let bar = try #require(h.bar(for: groupID))

        let items = bar.intents.windowPickerItems()
        #expect(!items.contains { $0.windowID == W.terminal })
        let slack = try #require(items.first { $0.windowID == W.slack })
        await h.engine.resetCalls()
        bar.intents.addWindow(slack.windowID)

        try await eventually { h.coordinator.group(groupID)?.tabs.count == 2 }
        let group = try #require(h.coordinator.group(groupID))
        let tabID = try #require(h.coordinator.tabID(boundTo: W.slack))
        try await eventually { h.coordinator.group(groupID)?.activeTabID == tabID }
        #expect(group.tabs.last?.id == tabID)
        try await eventually { await h.engine.calls.contains(.focus(W.slack)) }
        #expect(!bar.intents.windowPickerItems().contains { $0.windowID == W.slack })
    }

    @Test func addingAMinimizedWindowRestoresItFirst() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let groupID = try await h.startWithGroup(front: W.terminal)
        await h.engine.simulateChange(W.finder, .minimized) { $0.isMinimized = true }
        try await eventually { h.coordinator.windows[W.finder]?.isMinimized == true }
        await h.engine.resetCalls()

        let tabID = try #require(await h.coordinator.addWindowFromPicker(W.finder, to: groupID))
        #expect(h.coordinator.group(groupID)?.activeTabID == tabID)
        #expect(h.coordinator.windows[W.finder]?.isMinimized == false)
        let calls = await h.engine.calls
        let restore = try #require(calls.firstIndex(of: .setVisibility(.visible, W.finder, .minimize)))
        let resize = try #require(calls.firstIndex(of: .setFrame(Harness.content, W.finder)))
        #expect(restore < resize)
    }

    @Test func failedRestorePostsNoticeAndAddsNothing() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let groupID = try await h.startWithGroup(front: W.terminal)
        await h.engine.simulateChange(W.finder, .minimized) { $0.isMinimized = true }
        try await eventually { h.coordinator.windows[W.finder]?.isMinimized == true }
        await h.engine.script(.error(.axFailure(code: -25200, operation: "setVisibility")), on: .setVisibility, window: W.finder)

        #expect(await h.coordinator.addWindowFromPicker(W.finder, to: groupID) == nil)
        #expect(h.coordinator.group(groupID)?.tabs.count == 1)
        #expect(h.coordinator.notices.last?.engineError == .axFailure(code: -25200, operation: "setVisibility"))
    }

    @Test func windowThatClosedBeforeChoosingPostsNotice() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let groupID = try await h.startWithGroup(front: W.terminal)
        await h.engine.simulateWindowClosed(W.slack)
        try await eventually { h.coordinator.windows[W.slack] == nil }

        #expect(await h.coordinator.addWindowFromPicker(W.slack, to: groupID) == nil)
        #expect(h.coordinator.group(groupID)?.tabs.count == 1)
        #expect(h.coordinator.notices.last?.message.contains("no longer open") == true)
    }

    @Test func recentGroupIsTheMenuBarPickerTarget() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        await h.start()
        #expect(h.coordinator.recentGroupID == nil)
        try await h.userFocus(W.terminal)
        let first = try #require(await h.coordinator.createGroupFromFrontWindow())
        try await h.userFocus(W.slack)
        let second = try #require(await h.coordinator.createGroupFromFrontWindow())
        #expect(h.coordinator.recentGroupID == second)
        let tab = try #require(h.coordinator.group(first)?.tabs.first?.id)
        await h.coordinator.selectTab(tab)
        #expect(h.coordinator.recentGroupID == first)
    }
}
