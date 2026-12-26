import CoreGraphics
import Foundation
import TandemCore

/// Where a tab lives inside a workspace.
public struct TabLocation: Sendable, Equatable {
    public var groupIndex: Int
    public var tabIndex: Int
    public var groupID: WindowGroup.ID

    public init(groupIndex: Int, tabIndex: Int, groupID: WindowGroup.ID) {
        self.groupIndex = groupIndex
        self.tabIndex = tabIndex
        self.groupID = groupID
    }
}

/// What `removeTab` took out of the workspace, so the coordinator can restore
/// the window (for example to `tab.preGroupFrame`).
public struct TabRemoval: Sendable, Equatable {
    /// The removed tab, including its `preGroupFrame`.
    public var tab: GroupTab
    /// The group the tab was removed from.
    public var groupID: WindowGroup.ID
    /// True when the tab was the last one and the group was deleted with it.
    public var groupDeleted: Bool
    /// The group's active tab after the removal (nil when the group was deleted).
    public var newActiveTabID: GroupTab.ID?
    /// ADR-0016: the tab was one side of a split, which ended with it.
    public var endedSplit: Bool

    public init(tab: GroupTab, groupID: WindowGroup.ID, groupDeleted: Bool, newActiveTabID: GroupTab.ID?, endedSplit: Bool = false) {
        self.endedSplit = endedSplit
        self.tab = tab
        self.groupID = groupID
        self.groupDeleted = groupDeleted
        self.newActiveTabID = newActiveTabID
    }
}

// MARK: - Group operations
//
// Pure value-type operations. Invariants kept by every operation:
// - No group in `groups` is empty (an emptied group is deleted).
// - A non-empty group's `activeTabID` always names one of its tabs.
// - A `Tab.ID` appears at most once in the whole workspace.
// Operations that throw leave the workspace unchanged.
//
// "Detach" is modeled as `removeTab`: the coordinator moves the window back to
// `TabRemoval.tab.preGroupFrame`. Nothing here touches real windows.

extension Workspace {

    // MARK: Queries

    /// The location of a tab, or nil if no group contains it.
    public func location(of tabID: GroupTab.ID) -> TabLocation? {
        for (groupIndex, group) in groups.enumerated() {
            if let tabIndex = group.tabs.firstIndex(where: { $0.id == tabID }) {
                return TabLocation(groupIndex: groupIndex, tabIndex: tabIndex, groupID: group.id)
            }
        }
        return nil
    }

    /// The group that contains the tab, or nil.
    public func group(containing tabID: GroupTab.ID) -> WindowGroup? {
        location(of: tabID).map { groups[$0.groupIndex] }
    }

    /// The group with this ID, or nil.
    public func group(withID groupID: WindowGroup.ID) -> WindowGroup? {
        groups.first { $0.id == groupID }
    }

    /// All tabs of all groups, in group then display order.
    public var allTabs: [GroupTab] {
        groups.flatMap(\.tabs)
    }

    // MARK: Create / delete

    /// Creates a new group whose only (and active) tab is `tab`, appended after the existing groups.
    @discardableResult
    public mutating func createGroup(
        with tab: GroupTab,
        id: WindowGroup.ID = UUID(),
        name: String? = nil,
        contentFrame: CGRect? = nil,
        displayHint: DisplayHint? = nil
    ) throws(GroupStoreError) -> WindowGroup.ID {
        guard location(of: tab.id) == nil else { throw .duplicateTab(tab.id) }
        let group = WindowGroup(
            id: id,
            name: name,
            tabs: [tab],
            activeTabID: tab.id,
            contentFrame: contentFrame ?? tab.reference.lastKnownFrame,
            displayHint: displayHint
        )
        groups.append(group)
        return group.id
    }

    /// Removes a group and returns it, so the caller can restore each tab's `preGroupFrame`.
    @discardableResult
    public mutating func deleteGroup(_ groupID: WindowGroup.ID) throws(GroupStoreError) -> WindowGroup {
        guard let index = groups.firstIndex(where: { $0.id == groupID }) else {
            throw .groupNotFound(groupID)
        }
        return groups.remove(at: index)
    }

    /// Dissolves a group ("Ungroup All") and returns its tabs in display order.
    /// The caller restores every window to its `preGroupFrame`.
    @discardableResult
    public mutating func ungroup(_ groupID: WindowGroup.ID) throws(GroupStoreError) -> [GroupTab] {
        try deleteGroup(groupID).tabs
    }

    // MARK: Add / remove

    /// Inserts `tab` into a group at `index` (default: the end).
    /// - Parameter activate: make the new tab the active tab.
    public mutating func addTab(
        _ tab: GroupTab,
        to groupID: WindowGroup.ID,
        at index: Int? = nil,
        activate: Bool = true
    ) throws(GroupStoreError) {
        guard location(of: tab.id) == nil else { throw .duplicateTab(tab.id) }
        guard let groupIndex = groups.firstIndex(where: { $0.id == groupID }) else {
            throw .groupNotFound(groupID)
        }
        let count = groups[groupIndex].tabs.count
        let insertAt = index ?? count
        guard (0...count).contains(insertAt) else {
            throw .indexOutOfRange(insertAt, validRange: 0...count)
        }
        groups[groupIndex].tabs.insert(tab, at: insertAt)
        if activate || groups[groupIndex].activeTabID == nil {
            groups[groupIndex].activeTabID = tab.id
        }
    }

    /// Removes a tab from its group (this is also "detach").
    ///
    /// If the tab was active, the tab that takes its place (the right neighbor)
    /// becomes active, or the left neighbor when it was the last tab.
    /// If the group becomes empty it is deleted.
    @discardableResult
    public mutating func removeTab(_ tabID: GroupTab.ID) throws(GroupStoreError) -> TabRemoval {
        guard let loc = location(of: tabID) else { throw .tabNotFound(tabID) }
        var group = groups[loc.groupIndex]
        let tab = group.tabs.remove(at: loc.tabIndex)

        if group.tabs.isEmpty {
            groups.remove(at: loc.groupIndex)
            return TabRemoval(tab: tab, groupID: group.id, groupDeleted: true, newActiveTabID: nil)
        }
        if group.activeTabID == tabID || !group.tabs.contains(where: { $0.id == group.activeTabID }) {
            // The other side of a split stays in front when one side leaves.
            let partner = group.split.flatMap { $0.contains(tabID) ? ($0.leading == tabID ? $0.trailing : $0.leading) : nil }
            group.activeTabID = partner ?? group.tabs[min(loc.tabIndex, group.tabs.count - 1)].id
        }
        let endedSplit = group.split?.contains(tabID) == true
        if endedSplit { group.split = nil }
        groups[loc.groupIndex] = group
        return TabRemoval(tab: tab, groupID: group.id, groupDeleted: false, newActiveTabID: group.activeTabID, endedSplit: endedSplit)
    }

    // MARK: Move

    /// Reorders a tab within its group. `index` is the tab's final position.
    /// The active tab does not change.
    public mutating func moveTab(_ tabID: GroupTab.ID, toIndex index: Int) throws(GroupStoreError) {
        guard let loc = location(of: tabID) else { throw .tabNotFound(tabID) }
        let count = groups[loc.groupIndex].tabs.count
        guard (0..<count).contains(index) else {
            throw .indexOutOfRange(index, validRange: 0...(count - 1))
        }
        let tab = groups[loc.groupIndex].tabs.remove(at: loc.tabIndex)
        groups[loc.groupIndex].tabs.insert(tab, at: index)
    }

    /// Moves a tab into another group (merge one tab). If the source group is
    /// emptied it is deleted; otherwise its active tab is repaired as in `removeTab`.
    /// - Returns: the removal from the source group.
    @discardableResult
    public mutating func moveTab(
        _ tabID: GroupTab.ID,
        toGroup destinationID: WindowGroup.ID,
        at index: Int? = nil,
        activate: Bool = true
    ) throws(GroupStoreError) -> TabRemoval {
        guard let loc = location(of: tabID) else { throw .tabNotFound(tabID) }
        guard loc.groupID != destinationID else { throw .sameGroup(destinationID) }
        guard let destination = group(withID: destinationID) else { throw .groupNotFound(destinationID) }
        let count = destination.tabs.count
        let insertAt = index ?? count
        guard (0...count).contains(insertAt) else {
            throw .indexOutOfRange(insertAt, validRange: 0...count)
        }
        // All validation is done; the following cannot fail.
        let removal = try removeTab(tabID)
        try addTab(removal.tab, to: destinationID, at: insertAt, activate: activate)
        return removal
    }

    /// Moves every tab of `sourceID` to the end of `destinationID` (keeping order)
    /// and deletes the source group. The destination's active tab is kept unless
    /// `activateMovedTab` is true, in which case the source's active tab becomes active.
    public mutating func mergeGroup(
        _ sourceID: WindowGroup.ID,
        into destinationID: WindowGroup.ID,
        activateMovedTab: Bool = false
    ) throws(GroupStoreError) {
        guard sourceID != destinationID else { throw .sameGroup(sourceID) }
        guard let source = group(withID: sourceID) else { throw .groupNotFound(sourceID) }
        guard let destIndex = groups.firstIndex(where: { $0.id == destinationID }) else {
            throw .groupNotFound(destinationID)
        }
        groups[destIndex].tabs.append(contentsOf: source.tabs)
        if activateMovedTab, let active = source.activeTabID {
            groups[destIndex].activeTabID = active
        }
        try deleteGroup(sourceID)
    }

    // MARK: Naming

    /// Renames a group. Empty or whitespace-only names clear the name (nil).
    public mutating func renameGroup(_ groupID: WindowGroup.ID, to name: String?) throws(GroupStoreError) {
        guard let groupIndex = groups.firstIndex(where: { $0.id == groupID }) else {
            throw .groupNotFound(groupID)
        }
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        groups[groupIndex].name = (trimmed?.isEmpty ?? true) ? nil : trimmed
    }

    // MARK: Selection

    /// Makes a tab the active tab of its group.
    public mutating func selectTab(_ tabID: GroupTab.ID) throws(GroupStoreError) {
        guard let loc = location(of: tabID) else { throw .tabNotFound(tabID) }
        groups[loc.groupIndex].activeTabID = tabID
    }

    /// Selects the tab `offset` positions away from the active one, wrapping around
    /// (⌃⌥← / ⌃⌥→). Returns the newly active tab ID.
    @discardableResult
    public mutating func selectAdjacentTab(
        in groupID: WindowGroup.ID,
        offset: Int
    ) throws(GroupStoreError) -> GroupTab.ID {
        guard let groupIndex = groups.firstIndex(where: { $0.id == groupID }) else {
            throw .groupNotFound(groupID)
        }
        let tabs = groups[groupIndex].tabs
        guard !tabs.isEmpty else { throw .emptyGroup(groupID) }
        let current = tabs.firstIndex { $0.id == groups[groupIndex].activeTabID } ?? 0
        let count = tabs.count
        let next = ((current + offset) % count + count) % count
        groups[groupIndex].activeTabID = tabs[next].id
        return tabs[next].id
    }

    /// Selects the tab at a display position (⌃⌥1…9, zero-based here).
    @discardableResult
    public mutating func selectTab(
        at index: Int,
        in groupID: WindowGroup.ID
    ) throws(GroupStoreError) -> GroupTab.ID {
        guard let groupIndex = groups.firstIndex(where: { $0.id == groupID }) else {
            throw .groupNotFound(groupID)
        }
        let tabs = groups[groupIndex].tabs
        guard !tabs.isEmpty else { throw .emptyGroup(groupID) }
        guard tabs.indices.contains(index) else {
            throw .indexOutOfRange(index, validRange: 0...(tabs.count - 1))
        }
        groups[groupIndex].activeTabID = tabs[index].id
        return tabs[index].id
    }
}
