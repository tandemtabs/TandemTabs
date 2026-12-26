import CoreGraphics
import Foundation
import GroupManager
import TandemCore

/// Smooth window drags and full screen as Fill Screen (ADR-0014).
extension GroupCoordinator {
    // MARK: Live drag

    /// The user is dragging (or resizing) the active window with the mouse. The bar and the other
    /// members follow every step without clamping, and the dragged window is never touched, so
    /// nothing fights the drag (before, each step was clamped to one screen and the window was
    /// pushed back, most visibly across displays). When the button is released, the group is
    /// synced once, with the usual clamping and negotiation.
    func followLiveDrag(_ groupID: WindowGroup.ID, active: WindowIdentifier, frame: CGRect) {
        guard let index = workspace.groups.firstIndex(where: { $0.id == groupID }) else { return }
        workspace.groups[index].contentFrame = frame
        positionBar(for: groupID)
        liveFollowFrames[groupID] = frame
        if liveFollowTasks[groupID] == nil {
            liveFollowTasks[groupID] = Task { [weak self] in await self?.drainLiveFollow(groupID, active: active) }
        }
        guard liveDragWatchers[groupID] == nil else { return }
        trace("drag.start", ["group": groupID.short, "win": active.shortID, "frame": diag(frame)])
        let sleep = environment.sleep
        let isMouseDown = environment.isMouseButtonDown
        liveDragWatchers[groupID] = Task { [weak self] in
            // Only while a drag lasts: wait for the button to come up.
            while isMouseDown() {
                do { try await sleep(.milliseconds(40)) } catch { return }
            }
            await self?.finishLiveDrag(groupID, active: active)
        }
    }

    private func drainLiveFollow(_ groupID: WindowGroup.ID, active: WindowIdentifier) async {
        while let frame = liveFollowFrames.removeValue(forKey: groupID) {
            guard let group = workspace.group(withID: groupID) else { break }
            for id in frameManagedMembers(of: group) where id != active {
                let target = targetFrame(for: id, in: group, content: frame)
                if let current = windows[id]?.frame, FrameMath.approximatelyEqual(current, target) { continue }
                _ = await applyFrame(target, to: id, action: "move a grouped window with the group")
            }
        }
        liveFollowTasks[groupID] = nil
    }

    private func finishLiveDrag(_ groupID: WindowGroup.ID, active: WindowIdentifier) async {
        if let task = liveFollowTasks[groupID] { await task.value }
        liveDragWatchers[groupID] = nil
        trace("drag.end", ["group": groupID.short, "frame": diag(windows[active]?.frame)])
        // A split group's content frame spans both panes; otherwise the dragged window is the frame.
        let group = workspace.group(withID: groupID)
        let dragged = group?.split == nil ? windows[active]?.frame : nil
        guard let frame = dragged ?? group?.contentFrame else { return }
        setGroupContentFrame(groupID, to: frame)
        await waitForFrameSync()
    }

    // MARK: Full screen → Fill Screen

    /// A grouped window entered native full screen. Native full screen puts the window on a Space
    /// of its own, away from its group and its bar, so (unless turned off) it is taken out of full
    /// screen and the whole group fills the screen instead. Apps ignore the request while they
    /// are still animating in, so it is retried until the window is back.
    func convertFullscreenToFill(_ id: WindowIdentifier, groupID: WindowGroup.ID) {
        guard fullscreenConversions[id] == nil else { return }
        trace("fullscreen.convert", ["win": id.shortID, "group": groupID.short])
        let sleep = environment.sleep
        fullscreenConversions[id] = Task { [weak self] in
            for attempt in 0..<6 {
                // The enter animation takes ~0.7 s; the first request waits for it.
                do { try await sleep(attempt == 0 ? .milliseconds(800) : .milliseconds(400)) } catch { return }
                guard let self, !Task.isCancelled else { return }
                guard self.windows[id]?.isFullscreen == true else { break }
                self.trace("fullscreen.exitRequest", ["win": id.shortID, "attempt": "\(attempt + 1)"])
                do throws(WindowEngineError) {
                    try await self.engine.setFullscreen(false, for: id)
                } catch {
                    self.report(error, window: id, action: "take the window out of full screen")
                    self.fullscreenConversions[id] = nil
                    return
                }
                if let fresh = try? await self.engine.descriptor(for: id), !fresh.isFullscreen {
                    self.windows[id] = fresh
                    break
                }
            }
            guard let self else { return }
            self.fullscreenConversions[id] = nil
            guard self.windows[id]?.isFullscreen == false, self.workspace.group(withID: groupID) != nil else { return }
            // The exit animation ends before the frame settles; give it a moment.
            do { try await sleep(.milliseconds(300)) } catch { return }
            self.trace("fullscreen.fill", ["win": id.shortID, "group": groupID.short])
            await self.fillScreen(groupID)
            if let tabID = self.tabID(boundTo: id) { await self.selectTab(tabID) }
        }
    }

    /// Makes the group fill its screen (no toggle). The earlier size is kept for "Restore Size".
    func fillScreen(_ groupID: WindowGroup.ID) async {
        guard let content = workspace.group(withID: groupID)?.contentFrame, let bounds = contentBounds(for: content) else { return }
        if !FrameMath.approximatelyEqual(content, bounds) {
            if fillRestoreFrames[groupID] == nil { fillRestoreFrames[groupID] = content }
            setGroupContentFrame(groupID, to: bounds)
        } else {
            // Already filled: still re-sync, so the window that left full screen rejoins.
            setGroupContentFrame(groupID, to: bounds)
        }
        await waitForFrameSync()
        refreshBars()
    }
}
