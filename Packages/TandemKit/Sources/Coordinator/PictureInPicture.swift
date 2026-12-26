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
    /// Opens a panel for the window. `sourceFrame` gives the aspect ratio and the screen.
    func open(_ window: WindowIdentifier, sourceFrame: CGRect) async throws(PictureInPictureError)
    func close(_ window: WindowIdentifier)
    /// Hidden panels stop capturing (the real window is in front, so the mirror is not needed).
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
        guard let descriptor = windows[window] else {
            post(.warning, "The window is gone, so it can't be shown in picture in picture.")
            return false
        }
        if descriptor.isFullscreen {
            post(.info, "\(subject(for: window)) is in full screen, so it can't be shown in picture in picture.")
            return false
        }
        // A minimized window draws nothing, so the panel would stay empty (spike, 2026-12-26).
        if descriptor.isMinimized {
            guard await restoreFromMinimized(window) else { return false }
            autoMinimized.remove(window)
            if let front = focusedWindow, front != window { try? await engine.focus(front) }
        }
        do throws(PictureInPictureError) {
            try await host.open(window, sourceFrame: descriptor.frame)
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
        refreshBars()
        return true
    }

    /// A panel is hidden while its real window is the focused one, and shown again after.
    func refreshPictureInPicture() {
        guard let host = pictureInPicture else { return }
        for window in pipWindows {
            host.setVisible(window != focusedWindow, for: window)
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
