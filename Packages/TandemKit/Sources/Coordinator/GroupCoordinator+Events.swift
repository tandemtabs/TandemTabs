import CoreGraphics
import Foundation
import GroupManager
import TandemCore

/// Engine events, reconciliation and re-binding (PROJECT_PLAN §3.4, §5.4; ADR-0009).
extension GroupCoordinator {
    // MARK: Events

    /// Applies one engine event. Called only from the event loop (and tests).
    func handle(_ event: WindowEvent) async {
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
            handleDisappeared(id)

        case let .changed(descriptor, kind):
            await handleChanged(descriptor, kind: kind)

        case let .focused(id):
            await handleFocused(id)

        case let .appLaunched(pid, _):
            unresponsivePIDs.remove(pid)

        case let .appTerminated(pid):
            handleAppTerminated(pid)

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
        focusedWindow = id
        guard let id else { refreshBars(); return }
        unresponsivePIDs.remove(id.pid)
        guard let tabID = tabID(boundTo: id), let group = workspace.group(containing: tabID) else {
            refreshBars()
            return
        }
        mostRecentGroupID = group.id
        if group.activeTabID != tabID {
            beginSwitch(group.id)
            let previous = group.activeTabID.flatMap(boundWindow(of:))
            try? workspace.selectTab(tabID)
            if let content = group.contentFrame, let frame = windows[id]?.frame,
               windows[id]?.isFullscreen != true, !FrameMath.approximatelyEqual(content, frame) {
                await syncFrames(groupID: group.id, target: content)
            }
            if let previous, previous != id, minimizesWhenInactive(previous) {
                await minimizeForFallback(previous)
            }
            persist()
        }
        refreshBars()
        scheduleBarOrdering(for: group.id)
    }

    /// A window is gone. Closed windows lose their tab (after a grace period that lets an
    /// `appTerminated` turn it into "disconnected" instead); windows we closed go immediately.
    private func handleDisappeared(_ id: WindowIdentifier) {
        windows[id] = nil
        hiddenNativeTabs.remove(id)
        minimizeFallback.remove(id)
        autoMinimized.remove(id)
        expectedFrames[id] = nil
        let wasFocused = focusedWindow == id
        if wasFocused { focusedWindow = nil }
        guard let tabID = tabID(boundTo: id) else { return }
        let title = workspace.allTabs.first { $0.id == tabID }?.reference.lastKnownTitle ?? ""

        if closeRequested.contains(tabID) {
            removeClosedTab(tabID, title: title, wasFocused: wasFocused)
            return
        }
        bindings[tabID] = .disconnected
        let grace = environment.closeGracePeriod
        let sleep = environment.sleep
        let task = Task { [weak self] in
            do { try await sleep(grace) } catch { return }
            guard let self, !Task.isCancelled, self.pendingRemovals[tabID] != nil else { return }
            self.pendingRemovals[tabID] = nil
            guard self.bindings[tabID] == .disconnected else { return }
            self.removeClosedTab(tabID, title: title, wasFocused: wasFocused)
        }
        pendingRemovals[tabID] = (id.pid, task)
        refreshBars()
    }

    /// Removes a closed window's tab. When that window had the focus and nothing else took it,
    /// the group's next tab is shown so the group stays usable.
    private func removeClosedTab(_ tabID: GroupTab.ID, title: String, wasFocused: Bool) {
        guard let removal = try? workspace.removeTab(tabID) else { return }
        forgetTab(tabID)
        let name = title.isEmpty ? removal.tab.reference.appDisplayName : "“\(title)”"
        post(.info, "\(name) was closed, so its tab was removed.")
        persist()
        refreshBars()
        if wasFocused, !removal.groupDeleted, focusedWindow == nil, let next = removal.newActiveTabID {
            Task { await selectTab(next) }
        }
    }

    /// The app quit: its tabs stay, as "disconnected", and rebind when it relaunches (§4).
    private func handleAppTerminated(_ pid: pid_t) {
        unresponsivePIDs.remove(pid)
        var affected = 0
        for (tabID, entry) in pendingRemovals where entry.pid == pid {
            entry.task.cancel()
            pendingRemovals[tabID] = nil
            affected += 1
        }
        for (tabID, state) in bindings {
            if case let .bound(id) = state, id.pid == pid {
                bindings[tabID] = .disconnected
                affected += 1
            }
        }
        for id in windows.keys where id.pid == pid {
            windows[id] = nil
            hiddenNativeTabs.remove(id)
            minimizeFallback.remove(id)
            autoMinimized.remove(id)
            if focusedWindow == id { focusedWindow = nil }
        }
        closeRequested = closeRequested.filter { bindings[$0] != .disconnected }
        if affected > 0 {
            post(.info, "An app with grouped windows quit. Its tabs reconnect when it opens those windows again.")
        }
        refreshBars()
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
    /// app or (nil) all apps. Tabs waiting to be removed as closed are skipped. Newly bound windows
    /// are synced to their group frame; newly ambiguous tabs are surfaced, never guessed.
    func resolveUnboundTabs(bundleIdentifier: String?) async {
        let candidatesTabs = workspace.allTabs.filter { tab in
            guard pendingRemovals[tab.id] == nil, boundWindow(of: tab.id) == nil else { return false }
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
