import Foundation
import GroupManager
import TandemCore
import TandemUI

/// The window picker behind the tab bar's "+" button and the menu bar's "Add Window to Group"
/// submenu: which windows can join a group, in what order, and adding the chosen one.
extension GroupCoordinator {
    /// The group ⌃⌥A and the menu bar picker add to: the most recently used group, else the last one.
    public var recentGroupID: WindowGroup.ID? {
        (mostRecentGroupID.flatMap { workspace.group(withID: $0) }?.id) ?? workspace.groups.last?.id
    }

    /// Windows that can be added to a group: standard windows with a bundle ID that are not in
    /// any group, not fullscreen and not TandemTabs' own. Minimized windows are included (adding
    /// one restores it).
    ///
    /// Order: apps by how recently they were focused or activated (unknown apps after, by name),
    /// then each app's windows by recency, then by the app's own window order, then by title.
    public func windowPickerItems() -> [WindowPickerItem] {
        let grouped = Set(bindings.values.compactMap { state -> WindowIdentifier? in
            if case let .bound(id) = state { return id }
            return nil
        })
        let candidates = windows.values.filter { descriptor in
            descriptor.isStandardWindow
                && !descriptor.isFullscreen
                && descriptor.bundleIdentifier != nil
                && descriptor.id.pid != environment.ownProcessID
                && !grouped.contains(descriptor.id)
                && !hiddenNativeTabs.contains(descriptor.id)
        }

        let appRank = Dictionary(recentPIDs.enumerated().map { ($1, $0) }, uniquingKeysWith: min)
        let focusedRank = { (id: WindowIdentifier) -> Int in id == self.focusedWindow ? 0 : 1 }
        let sorted = candidates.sorted { a, b in
            let rankA = appRank[a.id.pid] ?? .max, rankB = appRank[b.id.pid] ?? .max
            if rankA != rankB { return rankA < rankB }
            if a.id.pid != b.id.pid {
                let byName = a.appName.localizedStandardCompare(b.appName)
                if byName != .orderedSame { return byName == .orderedAscending }
                return a.id.pid < b.id.pid
            }
            if focusedRank(a.id) != focusedRank(b.id) { return focusedRank(a.id) < focusedRank(b.id) }
            if a.isMinimized != b.isMinimized { return !a.isMinimized }
            let indexA = a.windowIndex ?? .max, indexB = b.windowIndex ?? .max
            if indexA != indexB { return indexA < indexB }
            let byTitle = a.title.localizedStandardCompare(b.title)
            if byTitle != .orderedSame { return byTitle == .orderedAscending }
            return a.id.token < b.id.token
        }
        return sorted.map { descriptor in
            WindowPickerItem(
                windowID: descriptor.id,
                appName: descriptor.appName,
                bundleIdentifier: descriptor.bundleIdentifier,
                title: descriptor.title,
                isMinimized: descriptor.isMinimized
            )
        }
    }

    /// A window chosen in the picker: restores it if minimized, then adds it to the group and
    /// selects its tab (`addWindow(_:to:)`). Failures are posted as notices.
    @discardableResult
    public func addWindowFromPicker(_ window: WindowIdentifier, to groupID: WindowGroup.ID) async -> GroupTab.ID? {
        guard workspace.group(withID: groupID) != nil else {
            post(.warning, "That group no longer exists.")
            return nil
        }
        if windows[window]?.isMinimized == true, tabID(boundTo: window) == nil {
            guard await restoreFromMinimized(window) else { return nil }
        }
        return await addWindow(window, to: groupID)
    }

    /// Records that an app was just used (focus or activation), for the picker order.
    func noteRecentlyUsed(_ pid: pid_t) {
        if recentPIDs.first == pid { return }
        recentPIDs.removeAll { $0 == pid }
        recentPIDs.insert(pid, at: 0)
        if recentPIDs.count > 64 { recentPIDs.removeLast(recentPIDs.count - 64) }
    }
}
