import Foundation
import GroupManager
import TandemCore

/// Background tabs off screen without the minimize animation (ADR-0012 amendments 2–3): when every
/// window of an app is a background tab, the app is hidden (like ⌘H): instant, nothing in the
/// Dock, and not in Mission Control. Otherwise the window stays behind the selected tab
/// (occlusion), unless minimizing was asked for explicitly: the group's own "Minimize Background
/// Tabs" or the fit fallback. Hiding one window of an app in use is not possible publicly.
extension GroupCoordinator {
    /// Minimized, or its app is hidden.
    func isOffScreen(_ window: WindowIdentifier) -> Bool {
        windows[window]?.isMinimized == true || isAppHidden(window.pid)
    }

    func isAppHidden(_ pid: pid_t) -> Bool {
        hiddenApps.contains(pid) || environment.isAppHidden(pid)
    }

    /// Puts a background tab's window out of sight: hides its app when possible, else minimizes it
    /// when minimizing was asked for, else leaves it behind the selected tab.
    func putInBackground(_ window: WindowIdentifier) async {
        if canHideApp(of: window) {
            do throws(WindowEngineError) {
                try await engine.setVisibility(.hidden, for: window, strategy: .hideApp)
                hiddenApps.insert(window.pid)
                trace("background.hideApp", ["pid": "\(window.pid)"])
                return
            } catch {
                trace("background.hideAppFailed", ["pid": "\(window.pid)", "error": "\(error)"])
            }
        }
        guard minimizeAllowed(window) else { return } // owner: no minimize for the app-wide setting
        await minimizeForFallback(window)
    }

    /// Minimizing only where it was asked for: the fit fallback (ADR-0004) or the group's own
    /// "Minimize Background Tabs" (ADR-0012). The app-wide Mission Control setting never minimizes.
    func minimizeAllowed(_ window: WindowIdentifier) -> Bool {
        if minimizeFallback.contains(window) { return true }
        guard let tabID = tabID(boundTo: window), let group = workspace.group(containing: tabID) else { return false }
        return group.minimizesInactiveTabs == true
    }

    /// Shows a window again: unhides its app and de-minimizes it. False (with a notice) on failure.
    func bringBack(_ window: WindowIdentifier) async -> Bool {
        if isAppHidden(window.pid) {
            do throws(WindowEngineError) {
                try await engine.setVisibility(.visible, for: window, strategy: .hideApp)
                hiddenApps.remove(window.pid)
            } catch {
                report(error, window: window, action: "show \(subject(for: window))")
                return false
            }
        }
        if windows[window]?.isMinimized == true { return await restoreFromMinimized(window) }
        return true
    }

    /// True when hiding the app would hide only background tabs: every window TandemTabs sees for
    /// the app is grouped, not selected, not focused, and not a split pane or in picture in picture.
    func canHideApp(of window: WindowIdentifier) -> Bool {
        let pid = window.pid
        guard pid != environment.ownProcessID else { return false }
        let appWindows = windows.values.filter { $0.id.pid == pid }
        guard !appWindows.isEmpty else { return false }
        for descriptor in appWindows {
            let id = descriptor.id
            if id == focusedWindow || isSplitPane(id) || pipWindows.contains(id) { return false }
            guard let tabID = tabID(boundTo: id), let group = workspace.group(containing: tabID),
                  group.activeTabID != tabID else { return false }
        }
        return true
    }

    /// After a switch, background tabs that came back on screen go out of sight again (unhiding an
    /// app to show one of its windows shows all of them).
    func tidyBackgroundTabs() async {
        for group in workspace.groups where minimizesBackgroundTabs(group) {
            for tab in group.tabs where tab.id != group.activeTabID {
                guard let window = boundWindow(of: tab.id), let descriptor = windows[window],
                      !descriptor.isMinimized, !descriptor.isFullscreen, !isAppHidden(window.pid),
                      window != focusedWindow, !isSplitPane(window), !pipWindows.contains(window),
                      !hiddenNativeTabs.contains(window)
                else { continue }
                await putInBackground(window)
            }
        }
    }
}
