import Foundation
import TandemCore

/// ADR-0012: background tabs left unselected for `backgroundMinimizeDelay` (5 min) are minimized,
/// so quick switching stays instant while old background windows leave the screen and Mission
/// Control. Event-driven: one sleeping task per background tab, no polling.
extension GroupCoordinator {
    /// Starts a timer for every background tab that needs one and cancels timers of tabs that
    /// became active or left their group. Idempotent; called from `refreshBars()`.
    func updateBackgroundTimers() {
        guard let delay = backgroundMinimizeDelay else {
            for task in backgroundTimers.values { task.cancel() }
            backgroundTimers.removeAll()
            return
        }
        var wanted: Set<WindowIdentifier> = []
        for group in workspace.groups where !minimizesBackgroundTabs(group) {
            let active = group.activeTabID.flatMap(boundWindow(of:))
            for tab in group.tabs {
                guard let id = boundWindow(of: tab.id), let window = windows[id] else { continue }
                if id == active || isSplitPane(id) || pipWindows.contains(id) {
                    autoMinimized.remove(id)
                    continue
                }
                guard !window.isMinimized, !window.isFullscreen, !hiddenNativeTabs.contains(id),
                      !minimizeFallback.contains(id) else { continue }
                wanted.insert(id)
            }
        }
        for (id, task) in backgroundTimers where !wanted.contains(id) {
            task.cancel()
            backgroundTimers[id] = nil
        }
        let sleep = environment.sleep
        for id in wanted where backgroundTimers[id] == nil {
            backgroundTimers[id] = Task { [weak self] in
                do { try await sleep(delay) } catch { return }
                guard !Task.isCancelled, let self else { return }
                await self.minimizeIfStillInBackground(id)
            }
        }
    }

    private func minimizeIfStillInBackground(_ id: WindowIdentifier) async {
        backgroundTimers[id] = nil
        guard let tabID = tabID(boundTo: id), let group = workspace.group(containing: tabID),
              backgroundMinimizeDelay != nil, group.activeTabID != tabID, !minimizesBackgroundTabs(group),
              let window = windows[id], !window.isMinimized, !window.isFullscreen, !isSplitPane(id), !pipWindows.contains(id)
        else { return }
        autoMinimized.insert(id)
        await minimizeForFallback(id) // the timer is an explicit "minimize after N minutes"
        refreshBars()
    }
}
