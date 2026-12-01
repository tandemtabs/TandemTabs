import Foundation
import TandemCore
import TandemTesting
import Testing
@testable import Coordinator

private typealias W = FakeWindowEngine

/// ADR-0012: per-group "Minimize Background Tabs".
@MainActor
@Suite struct BackgroundTabsTests {
    func makeGroup(_ h: Harness) async throws -> (WindowGroup.ID, terminalTab: GroupTab.ID, chromeTab: GroupTab.ID) {
        let groupID = try await h.startWithGroup(front: W.terminal)
        let chromeTab = try #require(await h.coordinator.addWindow(W.chromeDocs, to: groupID))
        let terminalTab = try #require(h.coordinator.group(groupID)?.tabs.first?.id)
        return (groupID, terminalTab, chromeTab)
    }

    @Test func offByDefaultBackgroundTabsStayStacked() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let (groupID, terminalTab, _) = try await makeGroup(h)
        await h.coordinator.selectTab(terminalTab)
        #expect(h.coordinator.group(groupID)?.minimizesInactiveTabs == nil)
        #expect(await h.engine.visibility[W.chromeDocs] != .hidden)
    }

    @Test func enablingMinimizesBackgroundTabsAndSwitchingSwapsThem() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let (groupID, terminalTab, chromeTab) = try await makeGroup(h)
        // Chrome is active (just added); Terminal is in the background.
        await h.coordinator.setMinimizesInactiveTabs(groupID, true)
        #expect(await h.engine.visibility[W.terminal] == .hidden)
        #expect(await h.engine.visibility[W.chromeDocs] != .hidden)
        // A deliberately minimized background tab is not flagged as a problem.
        #expect(h.bar(for: groupID)?.lastStatuses[terminalTab] == nil)

        await h.coordinator.selectTab(terminalTab)
        #expect(await h.engine.visibility[W.terminal] == .visible)
        #expect(await h.engine.visibility[W.chromeDocs] == .hidden)
        #expect(h.coordinator.group(groupID)?.activeTabID == terminalTab)
        _ = chromeTab
    }

    @Test func disablingRestoresBackgroundTabsAndKeepsTheSelectedOneInFront() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let (groupID, _, _) = try await makeGroup(h)
        await h.coordinator.setMinimizesInactiveTabs(groupID, true)
        await h.engine.resetCalls()
        await h.coordinator.setMinimizesInactiveTabs(groupID, false)
        #expect(h.coordinator.group(groupID)?.minimizesInactiveTabs == nil)
        #expect(await h.engine.visibility[W.terminal] == .visible)
        #expect(await h.engine.calls(of: .focus).last == .focus(W.chromeDocs))
    }

    @Test func removingABackgroundTabShowsItsWindowAgain() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let (groupID, terminalTab, _) = try await makeGroup(h)
        await h.coordinator.setMinimizesInactiveTabs(groupID, true)
        await h.coordinator.removeTab(terminalTab)
        #expect(await h.engine.visibility[W.terminal] == .visible)
    }

    @Test func settingSurvivesSaveAndOlderStateDecodes() async throws {
        let group = WindowGroup(minimizesInactiveTabs: true)
        let data = try JSONEncoder().encode(group)
        #expect(try JSONDecoder().decode(WindowGroup.self, from: data).minimizesInactiveTabs == true)
        let old = #"{"id":"\#(UUID().uuidString)","tabs":[]}"#
        #expect(try JSONDecoder().decode(WindowGroup.self, from: Data(old.utf8)).minimizesInactiveTabs == nil)
    }
}

/// ADR-0012: background tabs are minimized after 5 minutes unselected.
@MainActor
@Suite struct BackgroundAutoMinimizeTests {
    @Test func defaultDelayIsFiveMinutes() {
        #expect(CoordinatorEnvironment().backgroundMinimizeDelay == .seconds(300))
    }

    @Test func backgroundTabIsMinimizedAfterTheDelayAndRestoredWhenSelected() async throws {
        let h = Harness(backgroundMinimizeDelay: .milliseconds(500)) // 10 ms real
        defer { h.cleanUp() }
        let groupID = try await h.startWithGroup(front: W.terminal)
        _ = try #require(await h.coordinator.addWindow(W.chromeDocs, to: groupID))
        let terminalTab = try #require(h.coordinator.group(groupID)?.tabs.first?.id)

        try await eventually { await h.engine.visibility[W.terminal] == .hidden }
        #expect(h.coordinator.autoMinimized.contains(W.terminal))
        #expect(await h.engine.visibility[W.chromeDocs] != .hidden)   // the selected tab stays
        #expect(h.bar(for: groupID)?.lastStatuses[terminalTab] == nil) // not shown as a problem
        #expect(await h.sleeps.requests.contains(.milliseconds(500)))

        await h.coordinator.selectTab(terminalTab)
        #expect(await h.engine.visibility[W.terminal] == .visible)
        #expect(!h.coordinator.autoMinimized.contains(W.terminal))
    }

    @Test func switchingBackBeforeTheDelayCancelsTheTimer() async throws {
        let h = Harness(backgroundMinimizeDelay: .seconds(15)) // 300 ms real
        defer { h.cleanUp() }
        let groupID = try await h.startWithGroup(front: W.terminal)
        _ = try #require(await h.coordinator.addWindow(W.chromeDocs, to: groupID))
        let terminalTab = try #require(h.coordinator.group(groupID)?.tabs.first?.id)
        #expect(h.coordinator.backgroundTimers[W.terminal] != nil)

        await h.coordinator.selectTab(terminalTab)
        #expect(h.coordinator.backgroundTimers[W.terminal] == nil)
        try await settle(.milliseconds(400))
        #expect(await h.engine.visibility[W.terminal] != .hidden)
    }

    @Test func noTimersWhenTheGroupAlreadyMinimizesBackgroundTabs() async throws {
        let h = Harness(backgroundMinimizeDelay: .seconds(15))
        defer { h.cleanUp() }
        let groupID = try await h.startWithGroup(front: W.terminal)
        _ = try #require(await h.coordinator.addWindow(W.chromeDocs, to: groupID))
        await h.coordinator.setMinimizesInactiveTabs(groupID, true)
        #expect(h.coordinator.backgroundTimers.isEmpty)
    }

    @Test func turningItOffCancelsTimersAndNothingIsMinimized() async throws {
        let h = Harness(backgroundMinimizeDelay: .seconds(15)) // 300 ms real
        defer { h.cleanUp() }
        let groupID = try await h.startWithGroup(front: W.terminal)
        _ = try #require(await h.coordinator.addWindow(W.chromeDocs, to: groupID))
        #expect(!h.coordinator.backgroundTimers.isEmpty)

        h.coordinator.backgroundMinimizeDelay = nil
        #expect(h.coordinator.backgroundTimers.isEmpty)
        try await settle(.milliseconds(400))
        #expect(await h.engine.visibility[W.terminal] != .hidden)
    }

    @Test func turningItOnLaterStartsTimersWithTheNewDelay() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let groupID = try await h.startWithGroup(front: W.terminal)
        _ = try #require(await h.coordinator.addWindow(W.chromeDocs, to: groupID))
        #expect(h.coordinator.backgroundTimers.isEmpty)

        h.coordinator.backgroundMinimizeDelay = .milliseconds(500)
        try await eventually { await h.engine.visibility[W.terminal] == .hidden }
        #expect(await h.sleeps.requests.contains(.milliseconds(500)))
    }
}
