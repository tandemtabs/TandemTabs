import CoreGraphics
import Foundation
import GroupManager
import TandemCore
import TandemUI

/// User-initiated flows (PROJECT_PLAN §4): create, add, select, reorder, remove, detach, close,
/// ungroup, rename and the hotkey actions.
extension GroupCoordinator {
    // MARK: Create / add

    /// ⌃⌥T / menu: a new group whose first tab is the focused window.
    @discardableResult
    public func createGroupFromFrontWindow() async -> WindowGroup.ID? {
        guard let front = focusedWindow else {
            post(.info, "There is no front window to group. Click a window first.")
            return nil
        }
        return await createGroup(with: front)
    }

    /// Creates a group from one window. The window keeps its outer frame: the tab bar takes its
    /// top strip and the window becomes the content (frame read back from the app).
    @discardableResult
    public func createGroup(with window: WindowIdentifier) async -> WindowGroup.ID? {
        guard let descriptor = await groupableDescriptor(window) else { return nil }
        let content = FrameMath.negotiatedFrame(
            target: FrameMath.contentFrame(forWindowFrame: descriptor.frame, barHeight: barHeight),
            accepted: [], screen: contentBounds(for: descriptor.frame)
        )
        guard let applied = await applyFrame(content, to: window, action: "make room for the tab bar") else { return nil }

        let tab = GroupTab(reference: reference(for: descriptor), preGroupFrame: descriptor.frame)
        let groupID: WindowGroup.ID
        do throws(GroupStoreError) {
            groupID = try workspace.createGroup(with: tab, contentFrame: applied)
        } catch {
            post(.error, "Could not create the group: \(error).")
            return nil
        }
        bindings[tab.id] = .bound(window)
        mostRecentGroupID = groupID
        persist()
        refreshBars()
        scheduleBarOrdering(for: groupID)
        return groupID
    }

    /// ⌃⌥A (MVP): adds the front window to the most recently used group.
    @discardableResult
    public func addFrontWindowToRecentGroup() async -> GroupTab.ID? {
        guard let groupID = recentGroupID else {
            post(.info, "There is no group yet. Press ⌃⌥T to make one from the front window.")
            return nil
        }
        return await addFrontWindow(to: groupID)
    }

    /// The "+" button and ⌃⌥A: adds the focused window to a group.
    @discardableResult
    public func addFrontWindow(to groupID: WindowGroup.ID) async -> GroupTab.ID? {
        guard let front = focusedWindow else {
            post(.info, "There is no front window to add. Click the window you want to add, then press ⌃⌥A.")
            return nil
        }
        return await addWindow(front, to: groupID)
    }

    /// Adds a window as a new tab at the end of a group: its frame is synced to the group, then
    /// it is selected. Nothing is added when the window cannot be resized.
    @discardableResult
    public func addWindow(_ window: WindowIdentifier, to groupID: WindowGroup.ID) async -> GroupTab.ID? {
        guard workspace.group(withID: groupID) != nil else {
            post(.warning, "That group no longer exists.")
            return nil
        }
        guard let descriptor = await groupableDescriptor(window) else { return nil }
        let tab = GroupTab(reference: reference(for: descriptor), preGroupFrame: descriptor.frame)
        do throws(GroupStoreError) {
            try workspace.addTab(tab, to: groupID, activate: false)
        } catch {
            post(.error, "Could not add the window: \(error).")
            return nil
        }
        bindings[tab.id] = .bound(window)
        mostRecentGroupID = groupID

        if let content = workspace.group(withID: groupID)?.contentFrame {
            let result = await syncFrames(groupID: groupID, target: content, incoming: window)
            if result.failed.contains(window) {
                // The app refused to be resized at all: undo, never pretend it joined.
                _ = try? workspace.removeTab(tab.id)
                bindings[tab.id] = nil
                persist()
                refreshBars()
                return nil
            }
        }
        persist()
        refreshBars()
        await selectTab(tab.id)
        return tab.id
    }

    /// Validates that a window can join a group and returns its fresh descriptor.
    private func groupableDescriptor(_ window: WindowIdentifier) async -> WindowDescriptor? {
        var descriptor = windows[window]
        if descriptor == nil {
            do throws(WindowEngineError) {
                descriptor = try await engine.descriptor(for: window)
            } catch {
                report(error, window: window, action: "read the window")
                return nil
            }
            if let descriptor { windows[window] = descriptor }
        }
        guard let descriptor else {
            post(.warning, "That window is no longer open.")
            return nil
        }
        if let existing = tabID(boundTo: window), let group = workspace.group(containing: existing) {
            post(.info, "\(descriptor.appName) is already in \(group.name.map { "“\($0)”" } ?? "a group").")
            return nil
        }
        guard descriptor.isStandardWindow else {
            post(.info, "Only standard windows can be grouped (not dialogs or panels).")
            return nil
        }
        guard !descriptor.isFullscreen else {
            post(.warning, "\(descriptor.appName) is in full screen, which a group cannot contain. Exit full screen first.")
            return nil
        }
        guard !descriptor.isMinimized else {
            post(.info, "\(descriptor.appName) is minimized. Restore it first.")
            return nil
        }
        guard descriptor.bundleIdentifier != nil else {
            post(.warning, "\(descriptor.appName) has no bundle identifier, so TandemTabs could not find it again after a restart.")
            return nil
        }
        return descriptor
    }

    func reference(for descriptor: WindowDescriptor) -> WindowReference {
        WindowReference(
            bundleIdentifier: descriptor.bundleIdentifier ?? "",
            appDisplayName: descriptor.appName,
            lastKnownTitle: descriptor.title,
            lastKnownFrame: descriptor.frame,
            subrole: descriptor.subrole,
            windowIndexHint: descriptor.windowIndex,
            sessionWindowHint: sessionWindowHint(for: descriptor.id)
        )
    }

    /// ADR-0011: the window number tagged with the login session, when both are known.
    func sessionWindowHint(for id: WindowIdentifier) -> SessionWindowHint? {
        guard let number = id.cgWindowID, let session = environment.sessionID else { return nil }
        return SessionWindowHint(windowNumber: number, session: session)
    }

    // MARK: Select

    /// Selects a tab: de-minimize if needed → sync the incoming window's frame (before raising it,
    /// ADR-0004) → focus → record the selection → re-order the bar. On any failure the previous
    /// active tab stays selected and a notice explains why.
    public func selectTab(_ tabID: GroupTab.ID) async {
        let started = ContinuousClock.now
        defer { trace("select.end", ["tab": tabID.short, "ms": diag(ContinuousClock.now - started), "focused": focusedWindow?.shortID ?? "none"]) }
        guard let group = workspace.group(containing: tabID) else { return }
        let groupID = group.id
        mostRecentGroupID = groupID
        let previousActive = group.activeTabID.flatMap(boundWindow(of:))

        guard let window = boundWindow(of: tabID) else {
            let name = group.tabs.first { $0.id == tabID }?.reference.appDisplayName ?? "This tab"
            switch bindings[tabID] {
            case .ambiguous(let candidates):
                post(.warning, "\(name): \(candidates.count) windows could match this tab. Pick one to reconnect it.")
            default:
                post(.warning, "\(name): the window is not open. The tab reconnects when the window appears.")
            }
            refreshBars() // undo the bar's optimistic selection
            return
        }

        beginSwitch(groupID)
        if windows[window]?.isMinimized == true {
            guard await restoreFromMinimized(window) else { endSwitch(groupID); return }
        }
        // ADR-0016: picking a pane only moves the focus; picking another tab ends side by side.
        let inSplit = group.split?.contains(tabID) == true
        if group.split != nil, !inSplit, let index = workspace.groups.firstIndex(where: { $0.id == groupID }) {
            workspace.groups[index].split = nil
            trace("split.end", ["group": groupID.short, "reason": "select"])
        }
        let isFullscreen = windows[window]?.isFullscreen == true
        if inSplit {
            // Already in place.
        } else if isFullscreen {
            post(.info, "\(subject(for: window)) is in full screen, which a group cannot contain. It is shown but not resized.")
        } else if !hiddenNativeTabs.contains(window), let content = workspace.group(withID: groupID)?.contentFrame {
            await syncFrames(groupID: groupID, target: content, incoming: window)
        }

        do throws(WindowEngineError) {
            try await engine.focus(window)
        } catch {
            report(error, window: window, action: "show \(subject(for: window))")
            endSwitch(groupID)
            return
        }
        unresponsivePIDs.remove(window.pid)
        hiddenNativeTabs.remove(window)
        focusedWindow = window
        noteActiveTabChange(in: groupID, from: group.activeTabID, to: tabID)
        try? workspace.selectTab(tabID)
        if let previousActive, previousActive != window, minimizesWhenInactive(previousActive) {
            await minimizeForFallback(previousActive)
        }
        persist()
        refreshBars()
        scheduleBarOrdering(for: groupID)
    }

    /// ⌃⌥← / ⌃⌥→ in the current group (wraps around).
    public func selectAdjacentTab(offset: Int) async {
        guard let groupID = currentGroupID else { return }
        var copy = workspace
        guard let id = try? copy.selectAdjacentTab(in: groupID, offset: offset) else { return }
        await selectTab(id)
    }

    /// ⌃⌥1…9 in the current group: 1–8 pick that position, 9 the last tab.
    public func selectTab(number: Int) async {
        guard (1...9).contains(number), let groupID = currentGroupID,
              let group = workspace.group(withID: groupID), !group.tabs.isEmpty else { return }
        let index = number == 9 ? group.tabs.count - 1 : number - 1
        guard group.tabs.indices.contains(index) else { return }
        await selectTab(group.tabs[index].id)
    }

    // MARK: Reorder / rename

    /// Applies a full tab order from the bar. An order that does not match the group's tabs is
    /// ignored and the bar is reset.
    public func reorderTabs(in groupID: WindowGroup.ID, order: [GroupTab.ID]) {
        guard let group = workspace.group(withID: groupID),
              Set(order) == Set(group.tabs.map(\.id)), order.count == group.tabs.count
        else {
            refreshBars()
            return
        }
        for (index, id) in order.enumerated() {
            try? workspace.moveTab(id, toIndex: index)
        }
        persist()
        refreshBars()
    }

    // MARK: Background tabs (ADR-0012)

    /// True when this window is minimized while its tab is not selected: it cannot fit the group
    /// (ADR-0004 fallback) or its group minimizes background tabs (ADR-0012).
    func minimizesWhenInactive(_ id: WindowIdentifier) -> Bool {
        if isSplitPane(id) || pipWindows.contains(id) { return false } // on screen (ADR-0016/0017)
        if minimizeFallback.contains(id) { return true }
        guard let tabID = tabID(boundTo: id), let group = workspace.group(containing: tabID) else { return false }
        return minimizesBackgroundTabs(group)
    }

    /// The group's own choice, else the app-wide "one window per group in Mission Control" setting.
    func minimizesBackgroundTabs(_ group: WindowGroup) -> Bool {
        group.minimizesInactiveTabs ?? minimizesBackgroundTabsByDefault
    }

    /// Applies the app-wide setting to every group that has no choice of its own.
    func applyBackgroundTabDefault() async {
        for group in workspace.groups where group.minimizesInactiveTabs == nil {
            await applyBackgroundMinimizing(group.id)
        }
    }

    /// Turns "minimize background tabs" on or off for a group and applies it right away.
    public func setMinimizesInactiveTabs(_ groupID: WindowGroup.ID, _ enabled: Bool) async {
        guard let index = workspace.groups.firstIndex(where: { $0.id == groupID }) else { return }
        // Stored only when it differs from the app-wide setting.
        workspace.groups[index].minimizesInactiveTabs = enabled == minimizesBackgroundTabsByDefault ? nil : enabled
        await applyBackgroundMinimizing(groupID)
    }

    private func applyBackgroundMinimizing(_ groupID: WindowGroup.ID) async {
        guard let group = workspace.group(withID: groupID) else { return }
        let enabled = minimizesBackgroundTabs(group)
        let active = group.activeTabID.flatMap(boundWindow(of:))
        var restored = false
        for tab in group.tabs {
            guard let window = boundWindow(of: tab.id), window != active, windows[window] != nil, !isSplitPane(window), !pipWindows.contains(window) else { continue }
            if enabled {
                if windows[window]?.isMinimized != true { await minimizeForFallback(window) }
            } else if !minimizeFallback.contains(window), windows[window]?.isMinimized == true {
                if await restoreFromMinimized(window) { restored = true }
            }
        }
        // Restored windows come forward; put the selected tab back on top.
        if restored, let active, focusedWindow == active {
            do throws(WindowEngineError) { try await engine.focus(active) } catch {
                report(error, window: active, action: "show \(subject(for: active))")
            }
            scheduleBarOrdering(for: groupID)
        }
        persist()
        refreshBars()
    }

    public func renameGroup(_ groupID: WindowGroup.ID, to name: String?) {
        try? workspace.renameGroup(groupID, to: name)
        persist()
        refreshBars()
    }

    // MARK: Remove / detach / close

    /// ✕ on a tab: removes it from the group and moves the window back to its pre-group frame.
    /// Never closes the window.
    public func removeTab(_ tabID: GroupTab.ID) async {
        await takeTabOut(tabID, frame: { $0 }, focusDetached: false)
    }

    /// Detach: like remove, but the window lands offset by 30 pt (or where the tab was dropped)
    /// and is brought to the front.
    public func detachTab(_ tabID: GroupTab.ID, at point: CGPoint?) async {
        await takeTabOut(tabID, frame: { FrameMath.detachFrame(preGroupFrame: $0, droppedAt: point) }, focusDetached: true)
    }

    private func takeTabOut(_ tabID: GroupTab.ID, frame: (CGRect) -> CGRect, focusDetached: Bool) async {
        let window = boundWindow(of: tabID)
        let wasFocused = window != nil && window == focusedWindow
        let removal: TabRemoval
        do throws(GroupStoreError) {
            removal = try workspace.removeTab(tabID)
        } catch {
            refreshBars()
            return
        }
        forgetTab(tabID)
        persist()
        refreshBars()
        if removal.endedSplit, !removal.groupDeleted, let content = workspace.group(withID: removal.groupID)?.contentFrame {
            setGroupContentFrame(removal.groupID, to: content) // the other pane fills the group (ADR-0016)
        }

        if let window {
            await releaseWindow(window, to: removal.tab.preGroupFrame.map(frame) ?? removal.tab.reference.lastKnownFrame.map(frame))
            if focusDetached {
                do throws(WindowEngineError) {
                    try await engine.focus(window)
                } catch {
                    report(error, window: window, action: "bring the detached window to the front")
                }
            }
        }
        if !focusDetached, wasFocused, !removal.groupDeleted, let next = removal.newActiveTabID {
            await selectTab(next)
        }
    }

    /// Undoes group-specific window state and moves the window to `frame`.
    private func releaseWindow(_ window: WindowIdentifier, to frame: CGRect?) async {
        // A window leaving a group is shown again, whether the fallback or the group's
        // "minimize background tabs" setting (ADR-0012) minimized it.
        minimizeFallback.remove(window)
        if windows[window]?.isMinimized == true {
            _ = await restoreFromMinimized(window)
        }
        guard let frame, windows[window]?.isFullscreen != true, windows[window] != nil else { return }
        _ = await applyFrame(frame, to: window, action: "restore the window's original frame")
    }

    /// Drops all runtime state for a tab that left the workspace.
    func forgetTab(_ tabID: GroupTab.ID) {
        // A tab leaving its group takes its picture-in-picture panel with it (ADR-0017).
        if let window = boundWindow(of: tabID), pipWindows.remove(window) != nil { pictureInPicture?.close(window) }
        bindings[tabID] = nil
        closeRequested.remove(tabID)
    }

    /// "Close Window…" (already confirmed by the user): asks the app to close the real window.
    /// The tab stays until the engine reports the window gone (the app may show a save prompt).
    public func closeWindow(of tabID: GroupTab.ID) async {
        guard let window = boundWindow(of: tabID) else {
            post(.info, "That tab has no open window to close.")
            return
        }
        closeRequested.insert(tabID)
        do throws(WindowEngineError) {
            try await engine.close(window)
        } catch {
            closeRequested.remove(tabID)
            report(error, window: window, action: "close the window")
        }
    }

    // MARK: Ungroup

    /// "Ungroup All" on a bar: dissolves the group and restores every window's pre-group frame.
    public func ungroup(_ groupID: WindowGroup.ID) async {
        let tabs: [GroupTab]
        do throws(GroupStoreError) {
            tabs = try workspace.ungroup(groupID)
        } catch {
            return
        }
        let windowsToRestore = tabs.map { (boundWindow(of: $0.id), $0.preGroupFrame) }
        for tab in tabs { forgetTab(tab.id) }
        if mostRecentGroupID == groupID { mostRecentGroupID = nil }
        persist()
        refreshBars()
        for case let (window?, frame) in windowsToRestore {
            await releaseWindow(window, to: frame)
        }
    }

    /// Menu "Ungroup All": dissolves every group.
    public func ungroupAll() async {
        for group in workspace.groups { await ungroup(group.id) }
    }

    // MARK: Ambiguous tabs

    /// The user picked the window for an ambiguous (or disconnected) tab.
    public func bind(_ tabID: GroupTab.ID, to window: WindowIdentifier) async {
        guard let group = workspace.group(containing: tabID), windows[window] != nil else { return }
        if let other = self.tabID(boundTo: window), other != tabID {
            post(.info, "That window already belongs to another tab.")
            return
        }
        bindings[tabID] = .bound(window)
        if let content = group.contentFrame { await syncFrames(groupID: group.id, target: content) }
        persist()
        refreshBars()
    }

    // MARK: Hotkeys

    public func perform(_ action: HotkeyAction) async {
        switch action {
        case .newGroupFromFrontWindow: await createGroupFromFrontWindow()
        case .addFrontWindowToGroup: await addFrontWindowToRecentGroup()
        case .previousTab: await selectAdjacentTab(offset: -1)
        case .nextTab: await selectAdjacentTab(offset: 1)
        case let .selectTab(number): await selectTab(number: number)
        case .toggleFillScreen: await toggleFillScreen()
        case .toggleSideBySide: await toggleSideBySide()
        case .togglePictureInPicture: await togglePictureInPicture()
        case .focusTabBar: focusTabBar()
        }
    }

    /// Registers the default hotkeys. Combinations another app owns are reported as a notice.
    public func installHotkeys(using registrar: any HotkeyRegistering, bindings: [HotkeyBinding] = HotkeyBinding.defaults) {
        let failed = registrar.register(bindings) { [weak self] action in
            Task { await self?.perform(action) }
        }
        if !failed.isEmpty {
            post(.warning, "These shortcuts are used by another app and are unavailable: "
                + failed.map(\.displayName).joined(separator: ", ") + ".")
        }
    }
}
