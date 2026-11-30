import CoreGraphics
import Foundation
import TandemCore
import Testing
@testable import GroupManager

func makeTab(_ title: String, bundle: String = "com.example.app", frame: CGRect? = nil) -> GroupTab {
    GroupTab(
        reference: WindowReference(
            bundleIdentifier: bundle,
            appDisplayName: "Example",
            lastKnownTitle: title,
            lastKnownFrame: frame
        ),
        preGroupFrame: frame
    )
}

/// A workspace with one group holding tabs a, b, c (a active).
func threeTabWorkspace() throws -> (Workspace, WindowGroup.ID, [GroupTab]) {
    let tabs = [makeTab("a"), makeTab("b"), makeTab("c")]
    var ws = Workspace()
    let gid = try ws.createGroup(with: tabs[0])
    try ws.addTab(tabs[1], to: gid, activate: false)
    try ws.addTab(tabs[2], to: gid, activate: false)
    return (ws, gid, tabs)
}

/// Checks the invariants every operation must keep.
func expectInvariants(_ ws: Workspace, sourceLocation: SourceLocation = #_sourceLocation) {
    var seen = Set<GroupTab.ID>()
    for group in ws.groups {
        #expect(!group.tabs.isEmpty, "empty group \(group.id)", sourceLocation: sourceLocation)
        #expect(group.tabs.contains { $0.id == group.activeTabID }, "active tab not in group", sourceLocation: sourceLocation)
        for tab in group.tabs {
            #expect(seen.insert(tab.id).inserted, "duplicate tab \(tab.id)", sourceLocation: sourceLocation)
        }
    }
}

@Suite("Group operations")
struct GroupOperationsTests {

    // MARK: create / delete / ungroup

    @Test func createGroupMakesTabActiveAndUsesItsFrame() throws {
        var ws = Workspace()
        let frame = CGRect(x: 10, y: 20, width: 800, height: 600)
        let tab = makeTab("a", frame: frame)
        let gid = try ws.createGroup(with: tab, name: "Work")
        let group = try #require(ws.group(withID: gid))
        #expect(group.tabs == [tab])
        #expect(group.activeTabID == tab.id)
        #expect(group.name == "Work")
        #expect(group.contentFrame == frame)
        expectInvariants(ws)
    }

    @Test func createGroupExplicitFrameWins() throws {
        var ws = Workspace()
        let explicit = CGRect(x: 0, y: 0, width: 100, height: 100)
        let gid = try ws.createGroup(with: makeTab("a", frame: .init(x: 1, y: 1, width: 2, height: 2)), contentFrame: explicit)
        #expect(ws.group(withID: gid)?.contentFrame == explicit)
    }

    @Test func createGroupAppendsInOrder() throws {
        var ws = Workspace()
        let g1 = try ws.createGroup(with: makeTab("a"))
        let g2 = try ws.createGroup(with: makeTab("b"))
        #expect(ws.groups.map(\.id) == [g1, g2])
    }

    @Test func createGroupRejectsTabAlreadyGrouped() throws {
        var (ws, _, tabs) = try threeTabWorkspace()
        let before = ws
        #expect(throws: GroupStoreError.duplicateTab(tabs[1].id)) { try ws.createGroup(with: tabs[1]) }
        #expect(ws == before)
    }

    @Test func deleteGroupReturnsIt() throws {
        var (ws, gid, tabs) = try threeTabWorkspace()
        let removed = try ws.deleteGroup(gid)
        #expect(removed.tabs == tabs)
        #expect(ws.groups.isEmpty)
    }

    @Test func deleteUnknownGroupThrows() {
        var ws = Workspace()
        let id = UUID()
        #expect(throws: GroupStoreError.groupNotFound(id)) { try ws.deleteGroup(id) }
    }

    @Test func ungroupReturnsTabsWithPreGroupFrames() throws {
        var ws = Workspace()
        let f1 = CGRect(x: 1, y: 2, width: 300, height: 200)
        let f2 = CGRect(x: 50, y: 60, width: 400, height: 500)
        let gid = try ws.createGroup(with: makeTab("a", frame: f1))
        try ws.addTab(makeTab("b", frame: f2), to: gid)
        let other = try ws.createGroup(with: makeTab("c"))
        let tabs = try ws.ungroup(gid)
        #expect(tabs.map(\.preGroupFrame) == [f1, f2])
        #expect(ws.groups.map(\.id) == [other])
    }

    @Test func ungroupUnknownThrows() {
        var ws = Workspace()
        let id = UUID()
        #expect(throws: GroupStoreError.groupNotFound(id)) { try ws.ungroup(id) }
    }

    // MARK: add

    @Test func addTabAppendsAndActivatesByDefault() throws {
        var (ws, gid, tabs) = try threeTabWorkspace()
        let d = makeTab("d")
        try ws.addTab(d, to: gid)
        let group = try #require(ws.group(withID: gid))
        #expect(group.tabs.map(\.id) == tabs.map(\.id) + [d.id])
        #expect(group.activeTabID == d.id)
        expectInvariants(ws)
    }

    @Test func addTabAtIndexWithoutActivating() throws {
        var (ws, gid, tabs) = try threeTabWorkspace()
        let d = makeTab("d")
        try ws.addTab(d, to: gid, at: 0, activate: false)
        let group = try #require(ws.group(withID: gid))
        #expect(group.tabs.map(\.id) == [d.id] + tabs.map(\.id))
        #expect(group.activeTabID == tabs[0].id)
    }

    @Test func addTabAtEndIndexIsAllowed() throws {
        var (ws, gid, _) = try threeTabWorkspace()
        let d = makeTab("d")
        try ws.addTab(d, to: gid, at: 3)
        #expect(ws.group(withID: gid)?.tabs.last == d)
    }

    @Test(arguments: [-1, 4, 100])
    func addTabOutOfRangeThrows(index: Int) throws {
        var (ws, gid, _) = try threeTabWorkspace()
        let before = ws
        #expect(throws: GroupStoreError.indexOutOfRange(index, validRange: 0...3)) {
            try ws.addTab(makeTab("d"), to: gid, at: index)
        }
        #expect(ws == before)
    }

    @Test func addTabToUnknownGroupThrows() throws {
        var (ws, _, _) = try threeTabWorkspace()
        let id = UUID()
        #expect(throws: GroupStoreError.groupNotFound(id)) { try ws.addTab(makeTab("d"), to: id) }
    }

    @Test func addDuplicateTabThrowsEvenAcrossGroups() throws {
        var (ws, _, tabs) = try threeTabWorkspace()
        let other = try ws.createGroup(with: makeTab("x"))
        let before = ws
        #expect(throws: GroupStoreError.duplicateTab(tabs[0].id)) { try ws.addTab(tabs[0], to: other) }
        #expect(ws == before)
    }

    // MARK: remove

    @Test func removeInactiveTabKeepsActive() throws {
        var (ws, gid, tabs) = try threeTabWorkspace()
        let removal = try ws.removeTab(tabs[1].id)
        #expect(removal == TabRemoval(tab: tabs[1], groupID: gid, groupDeleted: false, newActiveTabID: tabs[0].id))
        #expect(ws.group(withID: gid)?.tabs.map(\.id) == [tabs[0].id, tabs[2].id])
        expectInvariants(ws)
    }

    @Test func removeActiveMiddleTabSelectsRightNeighbor() throws {
        var (ws, gid, tabs) = try threeTabWorkspace()
        try ws.selectTab(tabs[1].id)
        let removal = try ws.removeTab(tabs[1].id)
        #expect(removal.newActiveTabID == tabs[2].id)
        #expect(ws.group(withID: gid)?.activeTabID == tabs[2].id)
        expectInvariants(ws)
    }

    @Test func removeActiveFirstTabSelectsNext() throws {
        var (ws, gid, tabs) = try threeTabWorkspace()
        try ws.removeTab(tabs[0].id)
        #expect(ws.group(withID: gid)?.activeTabID == tabs[1].id)
    }

    @Test func removeActiveLastTabSelectsLeftNeighbor() throws {
        var (ws, gid, tabs) = try threeTabWorkspace()
        try ws.selectTab(tabs[2].id)
        try ws.removeTab(tabs[2].id)
        #expect(ws.group(withID: gid)?.activeTabID == tabs[1].id)
        expectInvariants(ws)
    }

    @Test func removingLastTabDeletesGroup() throws {
        var ws = Workspace()
        let tab = makeTab("solo", frame: CGRect(x: 5, y: 5, width: 50, height: 50))
        let gid = try ws.createGroup(with: tab)
        let keep = try ws.createGroup(with: makeTab("other"))
        let removal = try ws.removeTab(tab.id)
        #expect(removal == TabRemoval(tab: tab, groupID: gid, groupDeleted: true, newActiveTabID: nil))
        #expect(removal.tab.preGroupFrame == CGRect(x: 5, y: 5, width: 50, height: 50))
        #expect(ws.groups.map(\.id) == [keep])
    }

    @Test func removeRepairsDanglingActiveID() throws {
        var (ws, gid, tabs) = try threeTabWorkspace()
        ws.groups[0].activeTabID = UUID() // externally corrupted state
        try ws.removeTab(tabs[0].id)
        #expect(ws.group(withID: gid)?.activeTabID == tabs[1].id)
        expectInvariants(ws)
    }

    @Test func removeUnknownTabThrows() throws {
        var (ws, _, _) = try threeTabWorkspace()
        let id = UUID()
        #expect(throws: GroupStoreError.tabNotFound(id)) { try ws.removeTab(id) }
    }

    // MARK: move within group

    @Test func moveTabForwardAndBackward() throws {
        var (ws, gid, tabs) = try threeTabWorkspace()
        try ws.moveTab(tabs[0].id, toIndex: 2)
        #expect(ws.group(withID: gid)?.tabs.map(\.id) == [tabs[1].id, tabs[2].id, tabs[0].id])
        try ws.moveTab(tabs[2].id, toIndex: 0)
        #expect(ws.group(withID: gid)?.tabs.map(\.id) == [tabs[2].id, tabs[1].id, tabs[0].id])
        #expect(ws.group(withID: gid)?.activeTabID == tabs[0].id, "reorder keeps the active tab")
        expectInvariants(ws)
    }

    @Test func moveTabToSameIndexIsNoOp() throws {
        var (ws, _, tabs) = try threeTabWorkspace()
        let before = ws
        try ws.moveTab(tabs[1].id, toIndex: 1)
        #expect(ws == before)
    }

    @Test(arguments: [-1, 3])
    func moveTabOutOfRangeThrows(index: Int) throws {
        var (ws, _, tabs) = try threeTabWorkspace()
        let before = ws
        #expect(throws: GroupStoreError.indexOutOfRange(index, validRange: 0...2)) {
            try ws.moveTab(tabs[0].id, toIndex: index)
        }
        #expect(ws == before)
    }

    @Test func moveUnknownTabThrows() throws {
        var (ws, _, _) = try threeTabWorkspace()
        let id = UUID()
        #expect(throws: GroupStoreError.tabNotFound(id)) { try ws.moveTab(id, toIndex: 0) }
    }

    // MARK: move across groups

    @Test func moveTabToOtherGroup() throws {
        var (ws, source, tabs) = try threeTabWorkspace()
        let x = makeTab("x")
        let dest = try ws.createGroup(with: x)
        let removal = try ws.moveTab(tabs[0].id, toGroup: dest, at: 0)
        #expect(removal.groupID == source)
        #expect(!removal.groupDeleted)
        #expect(ws.group(withID: dest)?.tabs.map(\.id) == [tabs[0].id, x.id])
        #expect(ws.group(withID: dest)?.activeTabID == tabs[0].id)
        #expect(ws.group(withID: source)?.activeTabID == tabs[1].id)
        expectInvariants(ws)
    }

    @Test func moveTabToOtherGroupWithoutActivating() throws {
        var (ws, _, tabs) = try threeTabWorkspace()
        let x = makeTab("x")
        let dest = try ws.createGroup(with: x)
        try ws.moveTab(tabs[2].id, toGroup: dest, activate: false)
        #expect(ws.group(withID: dest)?.tabs.map(\.id) == [x.id, tabs[2].id])
        #expect(ws.group(withID: dest)?.activeTabID == x.id)
    }

    @Test func moveLastTabDeletesSourceGroup() throws {
        var ws = Workspace()
        let a = makeTab("a")
        let source = try ws.createGroup(with: a)
        let dest = try ws.createGroup(with: makeTab("b"))
        let removal = try ws.moveTab(a.id, toGroup: dest)
        #expect(removal.groupDeleted)
        #expect(ws.group(withID: source) == nil)
        #expect(ws.groups.count == 1)
        #expect(ws.group(containing: a.id)?.id == dest)
        expectInvariants(ws)
    }

    @Test func moveTabToSameGroupThrows() throws {
        var (ws, gid, tabs) = try threeTabWorkspace()
        #expect(throws: GroupStoreError.sameGroup(gid)) { try ws.moveTab(tabs[0].id, toGroup: gid) }
    }

    @Test func moveTabToUnknownGroupLeavesStateUnchanged() throws {
        var (ws, _, tabs) = try threeTabWorkspace()
        let before = ws
        let id = UUID()
        #expect(throws: GroupStoreError.groupNotFound(id)) { try ws.moveTab(tabs[0].id, toGroup: id) }
        #expect(ws == before)
    }

    @Test func moveTabToOtherGroupBadIndexLeavesStateUnchanged() throws {
        var (ws, _, tabs) = try threeTabWorkspace()
        let dest = try ws.createGroup(with: makeTab("x"))
        let before = ws
        #expect(throws: GroupStoreError.indexOutOfRange(5, validRange: 0...1)) {
            try ws.moveTab(tabs[0].id, toGroup: dest, at: 5)
        }
        #expect(ws == before)
    }

    @Test func moveUnknownTabToGroupThrows() throws {
        var (ws, gid, _) = try threeTabWorkspace()
        let id = UUID()
        #expect(throws: GroupStoreError.tabNotFound(id)) { try ws.moveTab(id, toGroup: gid) }
    }

    // MARK: merge groups

    @Test func mergeGroupAppendsAndDeletesSource() throws {
        var (ws, dest, tabs) = try threeTabWorkspace()
        let x = makeTab("x"), y = makeTab("y")
        let source = try ws.createGroup(with: x)
        try ws.addTab(y, to: source)
        try ws.mergeGroup(source, into: dest)
        #expect(ws.groups.map(\.id) == [dest])
        #expect(ws.group(withID: dest)?.tabs.map(\.id) == tabs.map(\.id) + [x.id, y.id])
        #expect(ws.group(withID: dest)?.activeTabID == tabs[0].id)
        expectInvariants(ws)
    }

    @Test func mergeGroupCanActivateMovedTab() throws {
        var (ws, dest, _) = try threeTabWorkspace()
        let x = makeTab("x")
        let source = try ws.createGroup(with: x)
        try ws.mergeGroup(source, into: dest, activateMovedTab: true)
        #expect(ws.group(withID: dest)?.activeTabID == x.id)
    }

    @Test func mergeGroupErrors() throws {
        var (ws, gid, _) = try threeTabWorkspace()
        let missing = UUID()
        #expect(throws: GroupStoreError.sameGroup(gid)) { try ws.mergeGroup(gid, into: gid) }
        #expect(throws: GroupStoreError.groupNotFound(missing)) { try ws.mergeGroup(missing, into: gid) }
        #expect(throws: GroupStoreError.groupNotFound(missing)) { try ws.mergeGroup(gid, into: missing) }
        #expect(ws.groups.count == 1)
    }

    // MARK: select

    @Test func selectTab() throws {
        var (ws, gid, tabs) = try threeTabWorkspace()
        try ws.selectTab(tabs[2].id)
        #expect(ws.group(withID: gid)?.activeTabID == tabs[2].id)
        let id = UUID()
        #expect(throws: GroupStoreError.tabNotFound(id)) { try ws.selectTab(id) }
    }

    @Test func selectAdjacentWraps() throws {
        var (ws, gid, tabs) = try threeTabWorkspace()
        #expect(try ws.selectAdjacentTab(in: gid, offset: 1) == tabs[1].id)
        #expect(try ws.selectAdjacentTab(in: gid, offset: 1) == tabs[2].id)
        #expect(try ws.selectAdjacentTab(in: gid, offset: 1) == tabs[0].id)
        #expect(try ws.selectAdjacentTab(in: gid, offset: -1) == tabs[2].id)
        #expect(try ws.selectAdjacentTab(in: gid, offset: -7) == tabs[1].id)
        #expect(ws.group(withID: gid)?.activeTabID == tabs[1].id)
    }

    @Test func selectAdjacentEmptyGroupThrows() throws {
        var ws = Workspace(groups: [WindowGroup()])
        let gid = ws.groups[0].id
        #expect(throws: GroupStoreError.emptyGroup(gid)) { try ws.selectAdjacentTab(in: gid, offset: 1) }
        #expect(throws: GroupStoreError.emptyGroup(gid)) { try ws.selectTab(at: 0, in: gid) }
    }

    @Test func selectByIndex() throws {
        var (ws, gid, tabs) = try threeTabWorkspace()
        #expect(try ws.selectTab(at: 2, in: gid) == tabs[2].id)
        #expect(throws: GroupStoreError.indexOutOfRange(3, validRange: 0...2)) { try ws.selectTab(at: 3, in: gid) }
        let id = UUID()
        #expect(throws: GroupStoreError.groupNotFound(id)) { try ws.selectTab(at: 0, in: id) }
    }

    // MARK: queries

    @Test func groupContaining() throws {
        var (ws, gid, tabs) = try threeTabWorkspace()
        let other = makeTab("x")
        let g2 = try ws.createGroup(with: other)
        #expect(ws.group(containing: tabs[1].id)?.id == gid)
        #expect(ws.group(containing: other.id)?.id == g2)
        #expect(ws.group(containing: UUID()) == nil)
        #expect(ws.location(of: other.id) == TabLocation(groupIndex: 1, tabIndex: 0, groupID: g2))
        #expect(ws.allTabs.count == 4)
    }

    @Test func detachThenReAddRoundTrip() throws {
        var (ws, gid, tabs) = try threeTabWorkspace()
        let removal = try ws.removeTab(tabs[1].id)
        try ws.addTab(removal.tab, to: gid, at: 1, activate: false)
        let (fresh, _, _) = try threeTabWorkspace()
        #expect(ws.groups[0].tabs.map(\.id) == tabs.map(\.id))
        #expect(ws.groups[0].tabs.count == fresh.groups[0].tabs.count)
        expectInvariants(ws)
    }
}
