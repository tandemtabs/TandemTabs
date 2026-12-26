import CoreGraphics
import Foundation
import GroupManager
import TandemCore

/// Engine events, reconciliation and re-binding (PROJECT_PLAN §3.4, §5.4; ADR-0009).
extension GroupCoordinator {
    // MARK: Events

    /// Applies one engine event. Called only from the event loop (and tests).
    func handle(_ event: WindowEvent) async {
        traceEvent(event)
        switch event {
        case let .appeared(descriptor):
            windows[descriptor.id] = descriptor
            hiddenNativeTabs.remove(descriptor.id)
            unresponsivePIDs.remove(descriptor.id.pid)
            if tabID(boundTo: descriptor.id) != nil {
                updateReference(from: descriptor)
                refreshBars()
            } else {
                await resolveUnboundTabs(bundleIdentifier: descriptor.bundleIdentifier)
            }

        case let .disappeared(id):
            await handleDisappeared(id)

        case let .changed(descriptor, kind):
            await handleChanged(descriptor, kind: kind)

        case let .focused(id):
            await handleFocused(id)

        case let .appLaunched(pid, _):
            unresponsivePIDs.remove(pid)

        case let .appTerminated(pid):
            await handleAppTerminated(pid)

        case let .appUnresponsive(pid):
            guard !unresponsivePIDs.contains(pid) else { return }
            unresponsivePIDs.insert(pid)
            if let window = windows.values.first(where: { $0.id.pid == pid && tabID(boundTo: $0.id) != nil }) {
                post(.warning, "\(window.appName) is not responding. Its tabs are marked until it recovers.")
            }
            refreshBars()

        case let .permissionChanged(granted):
            isPermissionGranted = granted
            if granted {
                await reconcile()
                refreshBars()
            } else {
                post(.error, "Accessibility access was turned off. TandemTabs cannot move or switch windows until it is granted again.")
                focusedWindow = nil
                refreshBars()
            }
        }
    }

    private func handleChanged(_ descriptor: WindowDescriptor, kind: WindowChangeKind) async {
        let id = descriptor.id
        let previous = windows[id]
        windows[id] = descriptor
        unresponsivePIDs.remove(id.pid)
        hiddenNativeTabs.remove(id)
        guard tabID(boundTo: id) != nil else { return }
        updateReference(from: descriptor)

        switch kind {
        case .moved, .resized:
            handleUserFrameChange(descriptor)
        case .titleChanged:
            markDirty()
            refreshBars()
        case .minimized:
            refreshBars()
        case .fullscreenChanged where descriptor.isFullscreen && previous?.isFullscreen != true && fullscreenFillsGroup:
            if let tabID = tabID(boundTo: id), let group = workspace.group(containing: tabID) {
                convertFullscreenToFill(id, groupID: group.id)
            }
            refreshBars()
        case .fullscreenChanged where fullscreenConversions[id] != nil:
            refreshBars() // the conversion fills the group itself
        case .deminimized, .fullscreenChanged:
            // Back from the Dock or out of fullscreen: rejoin the group frame.
            if !descriptor.isMinimized, !descriptor.isFullscreen, previous?.isFullscreen == true || kind == .deminimized,
               let tabID = tabID(boundTo: id), let group = workspace.group(containing: tabID),
               let content = group.contentFrame, !FrameMath.approximatelyEqual(content, descriptor.frame),
               !(minimizesWhenInactive(id) && group.activeTabID != tabID) {
                await syncFrames(groupID: group.id, target: content)
            }
            refreshBars()
        }
    }

    /// The user (or the system) focused a window. A member that is not the active tab becomes
    /// the active tab, because the user brought it forward.
    private func handleFocused(_ id: WindowIdentifier?) async {
        if let previous = focusedWindow, previous != id, tabID(boundTo: previous) != nil {
            focusLeft = (previous, ContinuousClock.now)
        }
        focusedWindow = id
        guard let id else { refreshBars(); return }
        hiddenApps.remove(id.pid) // a focused app is not hidden (⌘-Tab or the Dock unhid it)
        unresponsivePIDs.remove(id.pid)
        guard let tabID = tabID(boundTo: id), let group = workspace.group(containing: tabID) else {
            refreshBars()
            return
        }
        mostRecentGroupID = group.id
        if group.activeTabID != tabID {
            beginSwitch(group.id)
            let previous = group.activeTabID.flatMap(boundWindow(of:))
            noteActiveTabChange(in: group.id, from: group.activeTabID, to: tabID)
            try? workspace.selectTab(tabID)
            let inSplit = group.split?.contains(tabID) == true
            if group.split != nil, !inSplit, let index = workspace.groups.firstIndex(where: { $0.id == group.id }) {
                workspace.groups[index].split = nil // another tab came forward: side by side ends (ADR-0016)
                trace("split.end", ["group": group.id.short, "reason": "focus"])
            }
            if inSplit {
                // Focus moved between the panes; nothing moves.
            } else if let content = group.contentFrame, let frame = windows[id]?.frame,
               windows[id]?.isFullscreen != true, group.split != nil || !FrameMath.approximatelyEqual(content, frame) {
                await syncFrames(groupID: group.id, target: content)
            }
            if let previous, previous != id, minimizesWhenInactive(previous) {
                await putInBackground(previous)
            }
            await tidyBackgroundTabs()
            persist()
        }
        refreshBars()
        scheduleBarOrdering(for: group.id)
    }

    /// A window is gone: its tab is removed at once (ADR-0013). If it was the window the user
    /// was in, the group's next tab comes forward with the bar kept up.
    private func handleDisappeared(_ id: WindowIdentifier) async {
        let inUse = wasInUse(id)
        forgetWindow(id)
        guard let tabID = tabID(boundTo: id) else { refreshBars(); return }
        let reference = workspace.allTabs.first { $0.id == tabID }?.reference
        let name = reference.map { $0.lastKnownTitle.isEmpty ? $0.appDisplayName : "“\($0.lastKnownTitle)”" } ?? "A window"
        await removeGoneTabs([tabID], inUse: inUse ? [tabID] : [], notice: "\(name) was closed, so its tab was removed.")
    }

    /// The app quit: its tabs are removed (ADR-0013). Its windows usually disappeared one by one
    /// already; this catches any the engine did not report.
    private func handleAppTerminated(_ pid: pid_t) async {
        unresponsivePIDs.remove(pid)
        hiddenApps.remove(pid)
        var gone: [GroupTab.ID] = []
        var inUse: Set<GroupTab.ID> = []
        var appName: String?
        for (tabID, state) in bindings {
            guard case let .bound(id) = state, id.pid == pid else { continue }
            gone.append(tabID)
            if wasInUse(id) { inUse.insert(tabID) }
            appName = appName ?? windows[id]?.appName
        }
        for id in windows.keys where id.pid == pid { forgetWindow(id) }
        guard !gone.isEmpty else { refreshBars(); return }
        let name = appName ?? "An app"
        let count = gone.count == 1 ? "its tab was" : "its \(gone.count) tabs were"
        await removeGoneTabs(gone, inUse: inUse, notice: "\(name) quit, so \(count) removed.")
    }

    /// Whether `id` is the window the user was in: focused now, or focused until less than a
    /// second ago (macOS often moves the focus before the window or app is reported gone).
    private func wasInUse(_ id: WindowIdentifier) -> Bool {
        if focusedWindow == id { return true }
        guard let left = focusLeft, left.window == id else { return false }
        return ContinuousClock.now - left.at < .seconds(1)
    }

    /// Drops the runtime state of a window that no longer exists.
    private func forgetWindow(_ id: WindowIdentifier) {
        windows[id] = nil
        hiddenNativeTabs.remove(id)
        minimizeFallback.remove(id)
        autoMinimized.remove(id)
        expectedFrames[id] = nil
        if pipWindows.remove(id) != nil { pictureInPicture?.close(id) }
        if focusedWindow == id { focusedWindow = nil }
    }

    /// Removes tabs whose window or app is gone (ADR-0013). For tabs in `inUse` whose group
    /// survives, the group's new active tab is shown — unless the user has already moved to
    /// another group — and the bar is held up meanwhile so it does not blink.
    func removeGoneTabs(_ tabIDs: [GroupTab.ID], inUse: Set<GroupTab.ID>, notice: String) async {
        var handOver: [WindowGroup.ID: GroupTab.ID] = [:]
        var endedSplits: Set<WindowGroup.ID> = []
        for tabID in tabIDs {
            guard let groupID = workspace.group(containing: tabID)?.id else { continue }
            if inUse.contains(tabID) { beginSwitch(groupID) }
            guard let removal = try? workspace.removeTab(tabID) else { continue }
            forgetTab(tabID)
            if removal.endedSplit, !removal.groupDeleted { endedSplits.insert(groupID) }
            if removal.groupDeleted {
                endedSplits.remove(groupID)
                handOver[groupID] = nil
                switchingGroups.remove(groupID)
            } else if inUse.contains(tabID) || handOver[groupID] != nil, let next = removal.newActiveTabID {
                handOver[groupID] = next
            }
        }
        post(.info, notice)
        persist()
        refreshBars()
        // The pane left behind takes the whole group frame again (ADR-0016).
        for groupID in endedSplits {
            if let content = workspace.group(withID: groupID)?.contentFrame { setGroupContentFrame(groupID, to: content) }
        }
        let focusIsGrouped = focusedWindow.flatMap { tabID(boundTo: $0) } != nil
        for (groupID, next) in handOver {
            if !focusIsGrouped, boundWindow(of: next) != nil {
                await selectTab(next)
            } else {
                endSwitch(groupID)
            }
        }
    }

    /// Keeps the persisted reference in step with the live window (title, frame, subrole, index).
    private func updateReference(from descriptor: WindowDescriptor) {
        guard let tabID = tabID(boundTo: descriptor.id), let loc = workspace.location(of: tabID) else { return }
        var reference = workspace.groups[loc.groupIndex].tabs[loc.tabIndex].reference
        reference.lastKnownTitle = descriptor.title
        reference.appDisplayName = descriptor.appName
        if !descriptor.isMinimized, !descriptor.isFullscreen { reference.lastKnownFrame = descriptor.frame }
        reference.subrole = descriptor.subrole ?? reference.subrole
        reference.windowIndexHint = descriptor.windowIndex ?? reference.windowIndexHint
        reference.sessionWindowHint = sessionWindowHint(for: descriptor.id) ?? reference.sessionWindowHint
        workspace.groups[loc.groupIndex].tabs[loc.tabIndex].reference = reference
    }

    // MARK: Launch sweep (ADR-0013)

    /// Once, `launchGracePeriod` after launch: tabs that are still not bound and whose app is not
    /// running are removed. Apps that restore their windows at login have time to do so.
    func scheduleLaunchSweep() {
        guard launchSweepTask == nil else { return }
        let grace = environment.launchGracePeriod
        let sleep = environment.sleep
        launchSweepTask = Task { [weak self] in
            do { try await sleep(grace) } catch { return }
            guard let self, !Task.isCancelled else { return }
            await self.removeTabsOfAppsNotRunning()
        }
    }

    func removeTabsOfAppsNotRunning() async {
        let gone = workspace.allTabs.filter {
            boundWindow(of: $0.id) == nil && !environment.isAppRunning($0.reference.bundleIdentifier)
        }
        guard !gone.isEmpty else { return }
        let names = Set(gone.map(\.reference.appDisplayName)).sorted().joined(separator: ", ")
        let count = gone.count == 1 ? "its tab was" : "\(gone.count) tabs were"
        await removeGoneTabs(gone.map(\.id), inUse: [], notice: "\(names) did not reopen, so \(count) removed.")
    }

    // MARK: Reconcile / resolve

    /// Re-reads every window: bound windows that vanished become hidden native tabs (element still
    /// valid, ADR-0009) or disconnected, and every unbound tab is resolved (§5.4).
    public func reconcile() async {
        let discovered: [WindowDescriptor]
        do throws(WindowEngineError) {
            discovered = try await engine.discoverWindows()
        } catch {
            report(error, window: nil, action: "list windows")
            for (tabID, state) in bindings where state == .searching { bindings[tabID] = .disconnected }
            return
        }
        isPermissionGranted = true
        let listed = Set(discovered.map(\.id))
        var fresh: [WindowIdentifier: WindowDescriptor] = [:]
        for descriptor in discovered { fresh[descriptor.id] = descriptor }

        for (tabID, state) in bindings {
            guard case let .bound(id) = state, !listed.contains(id) else { continue }
            do throws(WindowEngineError) {
                if let descriptor = try await engine.descriptor(for: id) {
                    fresh[id] = descriptor
                    hiddenNativeTabs.insert(id)
                } else {
                    bindings[tabID] = .disconnected
                }
            } catch {
                if case .windowGone = error {} else { report(error, window: id, action: "check a grouped window") }
                bindings[tabID] = .disconnected
            }
        }
        windows = fresh
        hiddenNativeTabs = hiddenNativeTabs.filter { fresh[$0] != nil && !listed.contains($0) }
        await resolveUnboundTabs(bundleIdentifier: nil)
    }

    /// Resolves unbound tabs (searching, disconnected, ambiguous) against the live windows, for one
    /// app or (nil) all apps. Newly bound windows
    /// are synced to their group frame; newly ambiguous tabs are surfaced, never guessed.
    func resolveUnboundTabs(bundleIdentifier: String?) async {
        let candidatesTabs = workspace.allTabs.filter { tab in
            guard boundWindow(of: tab.id) == nil else { return false }
            return bundleIdentifier == nil || tab.reference.bundleIdentifier == bundleIdentifier
        }
        guard !candidatesTabs.isEmpty else { refreshBars(); return }

        let bound = Set(bindings.values.compactMap { state -> WindowIdentifier? in
            if case let .bound(id) = state { return id }
            return nil
        })
        let candidates = windows.values
            .filter { bundleIdentifier == nil || $0.bundleIdentifier == bundleIdentifier }
            .sorted { ($0.id.pid, $0.windowIndex ?? Int.max, $0.id.token) < ($1.id.pid, $1.windowIndex ?? Int.max, $1.id.token) }
            .compactMap { WindowCandidate($0, index: $0.windowIndex) }
        let outcomes = resolver.resolve(candidatesTabs.map(ResolutionRequest.init), candidates: candidates, excluding: bound)

        var groupsToSync: Set<WindowGroup.ID> = []
        for tab in candidatesTabs {
            guard let outcome = outcomes[tab.id] else { continue }
            let previous = bindings[tab.id]
            let next = outcome.bindingState
            bindings[tab.id] = next
            switch next {
            case .bound(let id):
                if let group = workspace.group(containing: tab.id) { groupsToSync.insert(group.id) }
                if let descriptor = windows[id] { updateReference(from: descriptor) }
            case .ambiguous(let ids):
                if case .ambiguous = previous {} else {
                    post(.warning, "\(tab.reference.appDisplayName): \(ids.count) windows could match the tab "
                        + "“\(tab.reference.lastKnownTitle)”. Select the tab to pick one.")
                }
            case .searching, .disconnected:
                break
            }
        }
        for groupID in groupsToSync {
            if let content = workspace.group(withID: groupID)?.contentFrame {
                await syncFrames(groupID: groupID, target: content)
            }
        }
        if !groupsToSync.isEmpty { persist() }
        refreshBars()
    }
}
