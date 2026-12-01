import TandemCore
import TandemTesting
import Testing
@testable import Coordinator

private typealias W = FakeWindowEngine

/// M3: ⌃⌥B gives the focused group's bar keyboard focus.
@MainActor
@Suite struct KeyboardNavigationTests {
    @Test func hotkeyFocusesTheCurrentGroupsBar() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let groupID = try await h.startWithGroup(front: W.terminal)
        await h.coordinator.perform(.focusTabBar)
        #expect(h.bar(for: groupID)?.keyboardNavigationRequests == 1)
    }

    @Test func withoutAFocusedGroupItExplains() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let groupID = try await h.startWithGroup(front: W.terminal)
        try await h.userFocus(W.slack)
        await h.coordinator.perform(.focusTabBar)
        #expect(h.bar(for: groupID)?.keyboardNavigationRequests == 0)
        #expect(h.coordinator.notices.last?.message.contains("keyboard") == true)
    }
}
