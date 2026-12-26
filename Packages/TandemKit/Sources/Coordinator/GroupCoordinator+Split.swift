import CoreGraphics
import Foundation
import GroupManager
import TandemCore

/// ADR-0016: two tabs side by side in one group.
extension GroupCoordinator {
    // MARK: Queries

    /// The split of the group holding this window, when the window is one of its panes.
    func splitPane(of window: WindowIdentifier) -> (group: WindowGroup, split: SplitLayout, isLeading: Bool)? {
        guard let tabID = tabID(boundTo: window), let group = workspace.group(containing: tabID),
              let split = group.split, split.contains(tabID) else { return nil }
        return (group, split, split.leading == tabID)
    }

    /// Whether the window is shown in a split pane (never minimized as a background tab).
    func isSplitPane(_ window: WindowIdentifier) -> Bool { splitPane(of: window) != nil }

    /// The frame a member should have: its pane in a split group, else the content frame.
    func targetFrame(for window: WindowIdentifier, in group: WindowGroup, content: CGRect) -> CGRect {
        guard let split = group.split, let tabID = tabID(boundTo: window), split.contains(tabID) else { return content }
        let panes = split.paneFrames(in: content)
        return split.leading == tabID ? panes.leading : panes.trailing
    }

    public func isSplit(_ groupID: WindowGroup.ID) -> Bool { workspace.group(withID: groupID)?.split != nil }

    // MARK: Flows

    /// Shows `tabID` side by side with the group's active tab (or `partner`): the active tab keeps
    /// the left, the other takes the right. Both windows must be open. `tabID` gets the focus.
    public func showSideBySide(_ tabID: GroupTab.ID, with partner: GroupTab.ID? = nil) async {
        guard let group = workspace.group(containing: tabID) else { return }
        let other = partner ?? (group.activeTabID != tabID ? group.activeTabID : previousTab(in: group, besides: tabID))
        guard let other, other != tabID, group.tabs.contains(where: { $0.id == other }) else {
            post(.info, "Add another tab to the group to show two side by side.")
            return
        }
        for id in [other, tabID] {
            guard let window = boundWindow(of: id) else {
                post(.warning, "Both windows must be open to show them side by side.")
                return
            }
            if windows[window]?.isFullscreen == true {
                post(.info, "\(subject(for: window)) is in full screen, so it can't be shown side by side.")
                return
            }
            if windows[window]?.isMinimized == true, !(await restoreFromMinimized(window)) { return }
        }
        guard let index = workspace.groups.firstIndex(where: { $0.id == group.id }) else { return }
        workspace.groups[index].split = SplitLayout(leading: other, trailing: tabID)
        trace("split.start", ["group": group.id.short])
        if let content = workspace.groups[index].contentFrame {
            await syncFrames(groupID: group.id, target: content)
        }
        persist()
        await selectTab(tabID)
        // The other pane comes up too, right behind the focused one.
        if let otherWindow = boundWindow(of: other), let focused = boundWindow(of: tabID) {
            try? await engine.focus(otherWindow)
            try? await engine.focus(focused)
            focusedWindow = focused
        }
        refreshBars()
    }

    /// Ends side by side: both windows return to the group's full frame; the active tab stays in front.
    public func endSideBySide(_ groupID: WindowGroup.ID) async {
        guard let index = workspace.groups.firstIndex(where: { $0.id == groupID }), workspace.groups[index].split != nil else { return }
        workspace.groups[index].split = nil
        trace("split.end", ["group": groupID.short])
        if let content = workspace.groups[index].contentFrame {
            await syncFrames(groupID: groupID, target: content)
        }
        if let active = workspace.groups[index].activeTabID, let window = boundWindow(of: active) {
            try? await engine.focus(window)
        }
        persist()
        refreshBars()
    }

    /// ⌃⌥S: the current tab on the right, the previous one on the left; or back to one tab.
    public func toggleSideBySide() async {
        guard let groupID = currentGroupID ?? mostRecentGroupID, let group = workspace.group(withID: groupID) else {
            post(.info, "Focus a window in a group to show two tabs side by side.")
            return
        }
        if group.split != nil {
            await endSideBySide(groupID)
        } else if let active = group.activeTabID, let previous = previousTab(in: group, besides: active) {
            await showSideBySide(active, with: previous) // previous on the left; focus stays
        } else {
            post(.info, "Add another tab to the group to show two side by side.")
        }
    }

    /// The tab used before `tabID` (most recent focus), else its neighbor.
    func previousTab(in group: WindowGroup, besides tabID: GroupTab.ID) -> GroupTab.ID? {
        if let previous = previousActiveTabs[group.id], previous != tabID, group.tabs.contains(where: { $0.id == previous }) {
            return previous
        }
        guard let index = group.tabs.firstIndex(where: { $0.id == tabID }) else { return nil }
        let neighbor = index + 1 < group.tabs.count ? index + 1 : index - 1
        return group.tabs.indices.contains(neighbor) ? group.tabs[neighbor].id : nil
    }

    /// Remembers the active tab that is being replaced (for ⌃⌥S).
    func noteActiveTabChange(in groupID: WindowGroup.ID, from previous: GroupTab.ID?, to next: GroupTab.ID) {
        if let previous, previous != next { previousActiveTabs[groupID] = previous }
    }

    // MARK: User resizes a pane

    /// The user moved or resized one pane (`handleUserFrameChange`). Same size → the group moves.
    /// Otherwise the shared edge (or the outer edges) follow, and the ratio is updated. Returns
    /// the new content frame, or nil when the change is not a pane change.
    func splitLayoutChange(for descriptor: WindowDescriptor) -> (groupID: WindowGroup.ID, content: CGRect, ratio: Double)? {
        guard let pane = splitPane(of: descriptor.id), let content = pane.group.contentFrame else { return nil }
        let panes = pane.split.paneFrames(in: content)
        let before = pane.isLeading ? panes.leading : panes.trailing
        let now = descriptor.frame
        if FrameMath.approximatelyEqual(before.size.asRect, now.size.asRect) {
            let moved = content.offsetBy(dx: now.minX - before.minX, dy: now.minY - before.minY)
            return (pane.group.id, moved, pane.split.ratio)
        }
        let minX = pane.isLeading ? now.minX : content.minX
        let maxX = pane.isLeading ? content.maxX : now.maxX
        let divider = pane.isLeading ? now.maxX : now.minX
        let width = max(maxX - minX, 200)
        let updated = CGRect(x: minX, y: now.minY, width: width, height: now.height)
        let ratio = min(max(Double((divider - minX) / width), SplitLayout.ratioRange.lowerBound), SplitLayout.ratioRange.upperBound)
        return (pane.group.id, updated, ratio)
    }

    public func setSplitRatio(_ groupID: WindowGroup.ID, _ ratio: Double) {
        guard let index = workspace.groups.firstIndex(where: { $0.id == groupID }), let split = workspace.groups[index].split else { return }
        workspace.groups[index].split = SplitLayout(leading: split.leading, trailing: split.trailing, ratio: ratio)
    }
}

private extension CGSize {
    var asRect: CGRect { CGRect(origin: .zero, size: self) }
}
