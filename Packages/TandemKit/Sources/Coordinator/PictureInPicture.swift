import CoreGraphics
import Foundation
import TandemCore

/// Why a picture-in-picture panel could not open (ADR-0017).
public enum PictureInPictureError: Error, Equatable, Sendable {
    /// Screen Recording is not allowed for TandemTabs.
    case permissionDenied
    /// The window cannot be captured (gone, not on a display, or excluded by its app).
    case windowUnavailable
    case failed(String)
}

/// Shows live mirrors of windows in floating panels. The app provides a ScreenCaptureKit
/// implementation (`WindowMirror`); tests use a fake. Nothing here touches the real window.
@MainActor
public protocol PictureInPictureHosting: AnyObject {
    /// The user clicked a panel: bring the real window forward.
    var onActivate: @MainActor (WindowIdentifier) -> Void { get set }
    /// The panel closed on its own (close button, capture ended).
    var onClosed: @MainActor (WindowIdentifier) -> Void { get set }
    /// Opens a panel for the window, inside `container` (the group's content frame, top-left
    /// coordinates). `sourceFrame` gives the aspect ratio. The panel starts hidden.
    func open(_ window: WindowIdentifier, sourceFrame: CGRect, container: CGRect) async throws(PictureInPictureError)
    func close(_ window: WindowIdentifier)
    /// Keeps the panel inside the group's area when the group moves or resizes.
    func place(_ window: WindowIdentifier, in container: CGRect)
    /// Hidden panels stop capturing. A panel is visible only while its group is in use.
    func setVisible(_ visible: Bool, for window: WindowIdentifier)
}

extension GroupCoordinator {
    public func isInPictureInPicture(_ window: WindowIdentifier) -> Bool { pipWindows.contains(window) }
    public var pictureInPictureWindows: Set<WindowIdentifier> { pipWindows }

    /// The tab's window (or the focused window) in picture in picture, or its panel closed.
    public func togglePictureInPicture(_ tabID: GroupTab.ID? = nil) async {
        let window = tabID.flatMap(boundWindow(of:)) ?? (tabID == nil ? focusedWindow : nil)
        guard let window else {
            post(.info, tabID == nil ? "Focus a window to show it in picture in picture." : "The window must be open to show it in picture in picture.")
            return
        }
        _ = await setPictureInPicture(!pipWindows.contains(window), for: window)
    }

    /// Opens or closes the panel. Returns whether the window ends up in the requested state.
    @discardableResult
    public func setPictureInPicture(_ on: Bool, for window: WindowIdentifier) async -> Bool {
        guard on else {
            if pipWindows.remove(window) != nil { pictureInPicture?.close(window) }
            trace("pip.close", ["win": window.shortID])
            refreshBars()
            return true
        }
        if pipWindows.contains(window) { return true }
        guard let host = pictureInPicture else {
            post(.warning, "Picture in picture is not available in this build.")
            return false
        }
        // Picture in picture belongs to a group: it shows only while that group is in use.
        guard let tabID = tabID(boundTo: window), let group = workspace.group(containing: tabID), let container = group.contentFrame else {
            post(.info, "Add the window to a group to show it in picture in picture. The picture shows while you work in that group.")
            return false
        }
        guard let descriptor = windows[window] else {
            post(.warning, "The window is gone, so it can't be shown in picture in picture.")
            return false
        }
        if descriptor.isFullscreen {
            post(.info, "\(subject(for: window)) is in full screen, so it can't be shown in picture in picture.")
            return false
        }
        // A minimized or hidden window draws nothing, so the panel would stay empty (spike, 2026-12-26).
        let broughtBack = isOffScreen(window)
        if broughtBack {
            guard await bringBack(window) else { return false }
            autoMinimized.remove(window)
        }
        do throws(PictureInPictureError) {
            try await host.open(window, sourceFrame: descriptor.frame, container: container)
        } catch {
            switch error {
            case .permissionDenied:
                post(.warning, "Picture in picture needs Screen Recording. Allow TandemTabs in System Settings → Privacy & Security → Screen & System Audio Recording, then try again. Nothing is recorded or saved.")
            case .windowUnavailable:
                post(.warning, "\(subject(for: window)) can't be shown in picture in picture.")
            case let .failed(reason):
                post(.warning, "Picture in picture failed: \(reason)")
            }
            return false
        }
        pipWindows.insert(window)
        trace("pip.open", ["win": window.shortID])
        // Put the front window(s) back on top only now: once the window is in `pipWindows` it is
        // exempt from background hiding. Refocusing earlier let the tidy-up hide its app again,
        // and a hidden app's window draws nothing (black panel).
        if broughtBack { await restoreFrontAfterBringingBack(window) }
        refreshBars()
        return true
    }

    /// The focused window goes back in front of a window brought back for picture in picture. In
    /// side by side both panes do; raising only the focused one left the brought-back window
    /// covering the other pane (PiP of a third tab via MCP, 2026-12-26).
    private func restoreFrontAfterBringingBack(_ window: WindowIdentifier) async {
        guard let front = focusedWindow, front != window else { return }
        if let pane = splitPane(of: front) {
            let partner = pane.isLeading ? pane.split.trailing : pane.split.leading
            if let other = boundWindow(of: partner), other != window { try? await engine.focus(other) }
        }
        try? await engine.focus(front)
    }

    /// A panel shows only while its group is in use (the same rule as the group's bar), inside the
    /// group's area, and never while its own window is the one in front.
    func refreshPictureInPicture() {
        guard let host = pictureInPicture, !pipWindows.isEmpty else { return }
        for window in pipWindows {
            guard let tabID = tabID(boundTo: window), let group = workspace.group(containing: tabID) else {
                host.setVisible(false, for: window)
                continue
            }
            if let content = group.contentFrame { host.place(window, in: content) }
            let shown = shouldShowBar(for: group) && window != focusedWindow && !isSplitPane(window)
            host.setVisible(shown, for: window)
        }
    }

    func wirePictureInPicture() {
        pictureInPicture?.onActivate = { [weak self] window in
            Task { await self?.activateFromPictureInPicture(window) }
        }
        pictureInPicture?.onClosed = { [weak self] window in
            guard let self, self.pipWindows.remove(window) != nil else { return }
            self.trace("pip.closed", ["win": window.shortID])
            self.refreshBars()
        }
    }

    /// Clicking a panel brings the real window forward: its tab is selected when it is grouped.
    func activateFromPictureInPicture(_ window: WindowIdentifier) async {
        if let tabID = tabID(boundTo: window) {
            await selectTab(tabID)
            return
        }
        do throws(WindowEngineError) {
            try await engine.focus(window)
            focusedWindow = window
            refreshBars()
        } catch {
            report(error, window: window, action: "bring the window forward")
        }
    }

    func closeAllPictureInPicture() {
        for window in pipWindows { pictureInPicture?.close(window) }
        pipWindows.removeAll()
    }
}
