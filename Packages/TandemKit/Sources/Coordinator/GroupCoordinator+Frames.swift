import CoreGraphics
import Foundation
import GroupManager
import TandemCore
import TandemUI

/// Frame sync, negotiation (ADR-0004), group move/resize and the tab bars (ADR-0005).
extension GroupCoordinator {
    struct FrameSyncResult: Equatable {
        /// The negotiated content frame.
        var contentFrame: CGRect
        /// Members whose `setFrame` failed outright (not a rejection). Already reported.
        var failed: Set<WindowIdentifier>
    }

    // MARK: Single window

    /// Sets a window's frame. Returns the frame the app actually applied (a `.rejected` frame is
    /// still an applied frame), or nil when the call failed, in which case a notice was posted.
    func applyFrame(_ frame: CGRect, to id: WindowIdentifier, action: String = "move or resize the window") async -> CGRect? {
        expectedFrames[id] = frame
        let actual: CGRect
        do throws(WindowEngineError) {
            actual = try await engine.setFrame(frame, for: id)
        } catch {
            if case let .rejected(_, _, rejectedActual) = error {
                actual = rejectedActual
            } else {
                expectedFrames[id] = nil
                report(error, window: id, action: action)
                return nil
            }
        }
        expectedFrames[id] = actual
        windows[id]?.frame = actual
        return actual
    }

    // MARK: Group negotiation (ADR-0004)

    /// Where a group's *content* may live: the visible screen frame minus a bar-height strip at the
    /// top, which is reserved for the tab bar.
    func contentBounds(for rect: CGRect) -> CGRect? {
        guard let screen = environment.screenFrame(rect), !screen.isNull, screen.height > barHeight else { return nil }
        return CGRect(x: screen.minX, y: screen.minY + barHeight,
                      width: screen.width, height: screen.height - barHeight)
    }

    /// Brings every frame-managed member of a group to `target` and negotiates the content frame:
    /// 1. Set each member that is not already there (actual frames are read back).
    /// 2. The content frame grows to the largest accepted size (clamped to the screen); members
    ///    that differ from it are set again.
    /// 3. A member still more than 2 pt off is centered behind the content; one that would peek
    ///    out by more than 8 pt gets the Minimize fallback while inactive.
    /// Stores the negotiated frame in the group and returns it. `incoming` is a window about to
    /// become active (it is never minimized by the fallback).
    @discardableResult
    func syncFrames(groupID: WindowGroup.ID, target requested: CGRect, incoming: WindowIdentifier? = nil) async -> FrameSyncResult {
        // The bar sits above the content, so the content may never start higher than the screen's
        // visible top + bar height (otherwise the bar ends up over the apps' own title bars).
        let target = FrameMath.negotiatedFrame(target: requested, accepted: [], screen: contentBounds(for: requested))
        let syncStarted = ContinuousClock.now
        defer { trace("sync.end", ["group": groupID.short, "requested": diag(requested), "content": diag(workspace.group(withID: groupID)?.contentFrame), "ms": diag(ContinuousClock.now - syncStarted)]) }
        guard let group = workspace.group(withID: groupID) else {
            return FrameSyncResult(contentFrame: target, failed: [])
        }
        let allMembers = frameManagedMembers(of: group)
        // ADR-0016: split panes take their own frames after the content frame is settled.
        let panes = allMembers.filter { group.split != nil && isSplitPane($0) }
        let members = allMembers.filter { !panes.contains($0) }
        var actual: [WindowIdentifier: CGRect] = [:]
        var failed: Set<WindowIdentifier> = []

        for id in members {
            if let current = windows[id]?.frame, FrameMath.approximatelyEqual(current, target) {
                actual[id] = current
            } else if let applied = await applyFrame(target, to: id) {
                actual[id] = applied
            } else {
                failed.insert(id)
            }
        }

        let negotiated = FrameMath.negotiatedFrame(
            target: target, accepted: Array(actual.values), screen: contentBounds(for: target)
        )
        if !FrameMath.approximatelyEqual(negotiated, target) {
            for id in members where !failed.contains(id) {
                guard let current = actual[id], !FrameMath.approximatelyEqual(current, negotiated) else { continue }
                if let applied = await applyFrame(negotiated, to: id) {
                    actual[id] = applied
                } else {
                    failed.insert(id)
                    actual[id] = nil
                }
            }
        }

        let activeWindow = workspace.group(withID: groupID)?.activeTabID.flatMap(boundWindow(of:))
        for id in members where !failed.contains(id) {
            guard let current = actual[id],
                  !FrameMath.approximatelyEqual(current, negotiated, tolerance: FrameMath.centerTolerance)
            else { continue }
            let centered = FrameMath.centered(current.size, in: negotiated)
            // Only overhang the user can see counts: a window hanging below the screen edge (or under
            // the Dock area) is invisible and must not be minimized (owner test 2026-12-01).
            let visibleCentered = environment.screenFrame(negotiated).map { centered.intersection($0) } ?? centered
            if !visibleCentered.isNull, FrameMath.peek(of: visibleCentered, outside: negotiated) > FrameMath.peekTolerance {
                if minimizeFallback.insert(id).inserted {
                    post(.warning, "\(subject(for: id)) cannot fit the group size, so it is minimized while its tab is not selected.")
                }
                if id != activeWindow, id != incoming { await minimizeForFallback(id) }
            } else if !FrameMath.approximatelyEqual(current, centered) {
                _ = await applyFrame(centered, to: id)
            }
        }

        if let index = workspace.groups.firstIndex(where: { $0.id == groupID }) {
            workspace.groups[index].contentFrame = negotiated
        }
        if let current = workspace.group(withID: groupID) {
            for id in panes {
                let frame = targetFrame(for: id, in: current, content: negotiated)
                if let existing = windows[id]?.frame, FrameMath.approximatelyEqual(existing, frame) { continue }
                if await applyFrame(frame, to: id) == nil { failed.insert(id) }
            }
        }
        lastContentBounds[groupID] = contentBounds(for: negotiated)
        return FrameSyncResult(contentFrame: negotiated, failed: failed)
    }

    func minimizeForFallback(_ id: WindowIdentifier) async {
        do throws(WindowEngineError) {
            try await engine.setVisibility(.hidden, for: id, strategy: .minimize)
            windows[id]?.isMinimized = true
        } catch {
            report(error, window: id, action: "minimize a background tab")
        }
    }

    /// De-minimizes a window. Returns false (with a notice) on failure.
    func restoreFromMinimized(_ id: WindowIdentifier) async -> Bool {
        do throws(WindowEngineError) {
            try await engine.setVisibility(.visible, for: id, strategy: .minimize)
            windows[id]?.isMinimized = false
            return true
        } catch {
            report(error, window: id, action: "restore the minimized window")
            return false
        }
    }

    // MARK: Move / resize the group

    /// Moves or resizes a whole group to a new content frame (bar drag, follow, API). Changes are
    /// coalesced per group: only the latest frame is applied once the previous sync finishes.
    public func setGroupContentFrame(_ groupID: WindowGroup.ID, to frame: CGRect) {
        guard let index = workspace.groups.firstIndex(where: { $0.id == groupID }) else { return }
        workspace.groups[index].contentFrame = frame
        pendingGroupFrames[groupID] = frame
        positionBar(for: groupID)
        guard frameSyncTasks[groupID] == nil else { return }
        frameSyncTasks[groupID] = Task { [weak self] in
            await self?.drainGroupFrames(groupID)
        }
    }

    private func drainGroupFrames(_ groupID: WindowGroup.ID) async {
        while let frame = pendingGroupFrames.removeValue(forKey: groupID) {
            await syncFrames(groupID: groupID, target: frame)
            if pendingGroupFrames[groupID] == nil { positionBar(for: groupID) }
        }
        frameSyncTasks[groupID] = nil
        persist()
        refreshBars()
    }

    /// Waits until coalesced group frame changes are applied (tests and quit).
    public func waitForFrameSync() async {
        while let task = frameSyncTasks.values.first { await task.value }
    }

    /// The bar drag intent: `translation` from the drag start, applied to the frame the group had
    /// when the drag began.
    public func moveGroup(_ groupID: WindowGroup.ID, by translation: CGSize, ended: Bool) {
        guard let group = workspace.group(withID: groupID) else { return }
        let origin = barDragOrigins[groupID] ?? group.contentFrame
        guard let origin else { return }
        if ended { barDragOrigins[groupID] = nil } else { barDragOrigins[groupID] = origin }
        fillRestoreFrames[groupID] = nil
        setGroupContentFrame(groupID, to: origin.offsetBy(dx: translation.width, dy: translation.height))
    }

    /// The user moved or resized a member's own window (`.changed(.moved/.resized)`).
    /// Only the active member drives the group; echoes of our own `setFrame` are dropped.
    func handleUserFrameChange(_ descriptor: WindowDescriptor) {
        let id = descriptor.id
        if let expected = expectedFrames[id], FrameMath.approximatelyEqual(expected, descriptor.frame) {
            expectedFrames[id] = nil
            return
        }
        guard let tabID = tabID(boundTo: id), let group = workspace.group(containing: tabID),
              !descriptor.isMinimized, !descriptor.isFullscreen
        else { return }
        if group.split?.contains(tabID) == true {
            // ADR-0016: a pane moved (the group moves) or was resized (the divider follows).
            guard let change = splitLayoutChange(for: descriptor) else { return }
            fillRestoreFrames[group.id] = nil
            setSplitRatio(group.id, change.ratio)
            if environment.isMouseButtonDown() || liveDragWatchers[group.id] != nil {
                followLiveDrag(group.id, active: id, frame: change.content)
            } else {
                setGroupContentFrame(group.id, to: change.content)
            }
            return
        }
        guard group.activeTabID == tabID else { return }
        if let content = group.contentFrame, FrameMath.approximatelyEqual(content, descriptor.frame) { return }
        fillRestoreFrames[group.id] = nil
        if environment.isMouseButtonDown() || liveDragWatchers[group.id] != nil {
            followLiveDrag(group.id, active: id, frame: descriptor.frame)
            return
        }
        setGroupContentFrame(group.id, to: descriptor.frame)
    }

    // MARK: Fill Screen (ADR-0010)

    /// True when the group fills its screen: toggled on, or already sized to the whole screen.
    public func isFilled(_ groupID: WindowGroup.ID) -> Bool {
        if fillRestoreFrames[groupID] != nil { return true }
        guard let content = workspace.group(withID: groupID)?.contentFrame, let bounds = contentBounds(for: content)
        else { return false }
        return FrameMath.approximatelyEqual(content, bounds)
    }

    /// Makes the group fill its screen (below the bar strip), or restores the size it had before.
    /// A group that already fills the screen with no earlier size (made from a maximized window)
    /// shrinks to 80 % of the screen, centered, like the Zoom button does.
    /// Native fullscreen cannot hold windows from several apps in one Space, so this is the
    /// group's "full screen". `groupID` nil means the group of the focused window.
    public func toggleFillScreen(_ groupID: WindowGroup.ID? = nil) async {
        guard let groupID = groupID ?? currentGroupID ?? mostRecentGroupID,
              let content = workspace.group(withID: groupID)?.contentFrame
        else {
            post(.info, "Focus a window in a group to fill the screen with it.")
            return
        }
        if let restore = fillRestoreFrames.removeValue(forKey: groupID) {
            setGroupContentFrame(groupID, to: restore)
        } else if let bounds = contentBounds(for: content) {
            if FrameMath.approximatelyEqual(content, bounds) {
                let size = CGSize(width: (bounds.width * 0.8).rounded(), height: (bounds.height * 0.8).rounded())
                setGroupContentFrame(groupID, to: FrameMath.centered(size, in: bounds).integral)
            } else {
                fillRestoreFrames[groupID] = content
                setGroupContentFrame(groupID, to: bounds)
            }
        }
        await waitForFrameSync()
        refreshBars()
    }

    // MARK: Screen changes (M5: ENV-04 display connected, ENV-05 disconnected, ENV-06 resolution)

    /// Displays, resolution, Dock size or menu bar changed. Windows macOS moved already arrive as
    /// engine move events; this handles what macOS leaves alone: a group that filled its screen
    /// fills the new area, a group now partly off its screen or under the Dock is pulled back in,
    /// and every bar is re-placed (the primary display may have changed).
    public func screenParametersChanged() async {
        trace("screens.changed")
        for group in workspace.groups {
            guard let content = group.contentFrame, let bounds = contentBounds(for: content) else { continue }
            let wasFilling = fillRestoreFrames[group.id] != nil
                || lastContentBounds[group.id].map { FrameMath.approximatelyEqual(content, $0) } == true
            let target = wasFilling
                ? bounds
                : FrameMath.negotiatedFrame(target: content, accepted: [], screen: bounds)
            if !FrameMath.approximatelyEqual(target, content) {
                setGroupContentFrame(group.id, to: target)
            }
        }
        await waitForFrameSync()
        refreshBars()
    }

    // MARK: Keyboard navigation (M3)

    /// ⌃⌥B: moves keyboard focus to the bar of the focused window's group. The bar must be shown
    /// (a member is focused); otherwise a notice explains what to do.
    public func focusTabBar() {
        guard let groupID = currentGroupID, let group = workspace.group(withID: groupID),
              shouldShowBar(for: group), let bar = bars[groupID]
        else {
            post(.info, "Focus a window in a group to use its tab bar from the keyboard.")
            return
        }
        bar.beginKeyboardNavigation()
    }

    // MARK: Tab bars

    /// Creates, updates, shows/hides and closes bars to match the workspace.
    func refreshBars() {
        refreshPictureInPicture()
        let liveGroups = Set(workspace.groups.map(\.id))
        for (id, bar) in bars where !liveGroups.contains(id) {
            bar.close()
            bars[id] = nil
            orderingTasks[id]?.cancel()
            orderingTasks[id] = nil
            fillRestoreFrames[id] = nil
            lastContentBounds[id] = nil
            barHideTasks.removeValue(forKey: id)?.cancel()
        }
        updateBackgroundTimers()
        for group in workspace.groups {
            let bar = bars[group.id] ?? makeBar(for: group)
            var shown = group
            shown.minimizesInactiveTabs = minimizesBackgroundTabs(group) // the bar's toggle shows the effective value
            bar.update(group: shown, statuses: statuses(for: group))
            bar.setFilled(isFilled(group.id))
            if shouldShowBar(for: group), let content = group.contentFrame {
                barHideTasks.removeValue(forKey: group.id)?.cancel()
                if !bar.isShown { trace("bar.show", ["group": group.id.short, "content": diag(content)]) }
                bar.show(aboveContentFrame: content)
            } else {
                if bar.isShown, barHideTasks[group.id] == nil {
                    trace("bar.hide", ["group": group.id.short, "focused": focusedWindow?.shortID ?? "none", "switching": switchingGroups.contains(group.id) ? "1" : "0"])
                }
                hideBar(bar, of: group.id)
            }
        }
        onChange()
    }

    /// ADR-0013: when the focus went to an ungrouped window (or nowhere), the bar waits
    /// `barHideDelay` before hiding, so a closing tab that hands over to the next one keeps it up.
    /// Full screen and other groups hide it at once.
    private func hideBar(_ bar: any TabBarHosting, of groupID: WindowGroup.ID) {
        let delay = environment.barHideDelay
        let focusIsElsewhereInTandem = focusedWindow.flatMap { tabID(boundTo: $0) } != nil
            || focusedWindow.map { windows[$0]?.isFullscreen == true } == true
        guard bar.isShown, delay > .zero, !focusIsElsewhereInTandem else {
            barHideTasks.removeValue(forKey: groupID)?.cancel()
            bar.hide()
            return
        }
        guard barHideTasks[groupID] == nil else { return }
        bar.lowerLevel()
        let sleep = environment.sleep
        barHideTasks[groupID] = Task { [weak self] in
            do { try await sleep(delay) } catch { return }
            guard let self, !Task.isCancelled else { return }
            self.barHideTasks[groupID] = nil
            guard let group = self.workspace.group(withID: groupID), !self.shouldShowBar(for: group) else { return }
            self.bars[groupID]?.hide()
        }
    }

    func positionBar(for groupID: WindowGroup.ID) {
        guard let group = workspace.group(withID: groupID), let bar = bars[groupID],
              shouldShowBar(for: group), let content = group.contentFrame else { return }
        bar.show(aboveContentFrame: content)
        refreshPictureInPicture() // panels follow the group (ADR-0017)
    }

    /// ADR-0005: shown only while a member of the group is the focused window, and never over a
    /// fullscreen active member.
    func shouldShowBar(for group: WindowGroup) -> Bool {
        if switchingGroups.contains(group.id) {
            // Mid-switch: keep the bar up unless the window being shown is full screen.
            let target = (focusedWindow.flatMap { tabID(boundTo: $0) }.flatMap { id in
                group.tabs.contains { $0.id == id } ? focusedWindow : nil
            }) ?? group.activeTabID.flatMap(boundWindow(of:))
            return target.map { windows[$0]?.isFullscreen != true } ?? true
        }
        guard let focused = focusedWindow, let tabID = tabID(boundTo: focused),
              group.tabs.contains(where: { $0.id == tabID })
        else { return false }
        return windows[focused]?.isFullscreen != true
    }

    private func makeBar(for group: WindowGroup) -> any TabBarHosting {
        let bar = environment.makeTabBar(group)
        let groupID = group.id
        var intents = TabBarIntents()
        intents.select = { [weak self] id in Task { await self?.selectTab(id) } }
        intents.reorder = { [weak self] order in self?.reorderTabs(in: groupID, order: order) }
        intents.remove = { [weak self] id in Task { await self?.removeTab(id) } }
        intents.detach = { [weak self] id, point in Task { await self?.detachTab(id, at: point) } }
        intents.closeWindow = { [weak self] id in Task { await self?.closeWindow(of: id) } }
        intents.ungroupAll = { [weak self] in Task { await self?.ungroup(groupID) } }
        intents.rename = { [weak self] name in self?.renameGroup(groupID, to: name) }
        intents.windowPickerItems = { [weak self] in self?.windowPickerItems() ?? [] }
        intents.addWindow = { [weak self] window in Task { await self?.addWindowFromPicker(window, to: groupID) } }
        intents.endKeyboardNavigation = { [weak self] in
            guard let self, let active = self.workspace.group(withID: groupID)?.activeTabID else { return }
            Task { await self.selectTab(active) }
        }
        intents.moveGroup = { [weak self] translation, ended in self?.moveGroup(groupID, by: translation, ended: ended) }
        intents.toggleFillScreen = { [weak self] in Task { await self?.toggleFillScreen(groupID) } }
        intents.showSideBySide = { [weak self] tabID in Task { await self?.showSideBySide(tabID) } }
        intents.endSideBySide = { [weak self] in Task { await self?.endSideBySide(groupID) } }
        intents.togglePictureInPicture = { [weak self] tabID in Task { await self?.togglePictureInPicture(tabID) } }
        intents.setMinimizesInactiveTabs = { [weak self] enabled in
            Task { await self?.setMinimizesInactiveTabs(groupID, enabled) }
        }
        bar.intents = intents
        bars[groupID] = bar
        return bar
    }

    /// Re-orders the group's bar above its active window now and at the ADR-0005 retry offsets.
    /// Triggers: our own focus confirmation, app activation, AX focus changes and mouse-up.
    public func scheduleBarOrdering(for groupID: WindowGroup.ID) {
        orderingTasks[groupID]?.cancel()
        let schedule = environment.orderingSchedule
        let sleep = environment.sleep
        orderingTasks[groupID] = Task { [weak self] in
            var elapsed = Duration.zero
            for offset in schedule {
                if offset > elapsed {
                    do { try await sleep(offset - elapsed) } catch { return }
                    elapsed = offset
                }
                guard !Task.isCancelled, let self else { return }
                self.orderBarNow(groupID)
            }
            guard !Task.isCancelled, let self else { return }
            self.endSwitch(groupID)
        }
    }

    /// Starts a tab switch: the bar floats (stays above the incoming window while it is raised)
    /// and is not hidden by transient focus changes until `endSwitch`.
    func beginSwitch(_ groupID: WindowGroup.ID) {
        switchingGroups.insert(groupID)
        bars[groupID]?.setFloating(true)
    }

    func endSwitch(_ groupID: WindowGroup.ID) {
        guard switchingGroups.remove(groupID) != nil else { return }
        if let bar = bars[groupID] {
            bar.setFloating(false)
            if let active = workspace.group(withID: groupID)?.activeTabID.flatMap(boundWindow(of:)), bar.isShown {
                environment.ordering.orderBar(bar, above: active)
            }
        }
        refreshBars()
    }

    private func orderBarNow(_ groupID: WindowGroup.ID) {
        guard let group = workspace.group(withID: groupID), let bar = bars[groupID], bar.isShown,
              let active = group.activeTabID.flatMap(boundWindow(of:))
        else { return }
        environment.ordering.orderBar(bar, above: active)
    }

    /// `NSWorkspace.didActivateApplicationNotification`: re-order the bar of the group whose
    /// active member belongs to that app.
    public func noteApplicationActivated(pid: pid_t) {
        noteRecentlyUsed(pid)
        for group in workspace.groups {
            if let active = group.activeTabID.flatMap(boundWindow(of:)), active.pid == pid {
                scheduleBarOrdering(for: group.id)
            }
        }
    }

    /// Global mouse-up: a click may have raised a member above the bar.
    public func noteMouseUp() {
        guard let groupID = currentGroupID, let group = workspace.group(withID: groupID),
              shouldShowBar(for: group) else { return }
        scheduleBarOrdering(for: groupID)
    }
}
