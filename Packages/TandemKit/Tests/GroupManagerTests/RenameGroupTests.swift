import Foundation
import Testing
import TandemCore
@testable import GroupManager

@Suite struct RenameGroupTests {
    private func workspace() -> Workspace {
        let tab = GroupTab(reference: WindowReference(bundleIdentifier: "com.apple.Terminal",
                                                      appDisplayName: "Terminal", lastKnownTitle: "zsh"))
        return Workspace(groups: [WindowGroup(tabs: [tab], activeTabID: tab.id)])
    }

    @Test func renamesAndTrims() throws {
        var ws = workspace()
        try ws.renameGroup(ws.groups[0].id, to: "  Work  ")
        #expect(ws.groups[0].name == "Work")
    }

    @Test func blankNameClears() throws {
        var ws = workspace()
        try ws.renameGroup(ws.groups[0].id, to: "Work")
        try ws.renameGroup(ws.groups[0].id, to: "   ")
        #expect(ws.groups[0].name == nil)
    }

    @Test func unknownGroupThrowsAndLeavesStateUnchanged() {
        var ws = workspace()
        let before = ws
        #expect(throws: GroupStoreError.self) { try ws.renameGroup(UUID(), to: "X") }
        #expect(ws == before)
    }
}
