import CoreGraphics

public enum WindowVisibility: Sendable, Equatable {
    case visible
    case hidden
}

/// How an inactive tab's window is kept out of sight. See PROJECT_PLAN §3.2 and ADR-0004.
public enum VisibilityStrategyKind: String, Sendable, Codable, CaseIterable {
    /// Same frame as the active window, which sits in front of it. This is the default.
    case occlusion
    /// Moved to a screen corner with only a sliver left visible.
    case park
    /// Minimized to the Dock.
    case minimize
    /// The whole app is hidden (⌘H). The caller must make sure that hides nothing in use
    /// (ADR-0012 amendment 2: only when every window of the app is a background tab).
    case hideApp
}

/// Interface for discovering and controlling external application windows.
///
/// Implementations must be safe to call from any task. AX calls must not block
/// the main actor.
public protocol WindowManaging: Sendable {
    /// Lifecycle and change events. It has a single consumer.
    var events: AsyncStream<WindowEvent> { get }

    func discoverWindows() async throws(WindowEngineError) -> [WindowDescriptor]

    func descriptor(for id: WindowIdentifier) async throws(WindowEngineError) -> WindowDescriptor?

    /// Returns the frame the app actually applied, which may differ from `frame`.
    @discardableResult
    func setFrame(_ frame: CGRect, for id: WindowIdentifier) async throws(WindowEngineError) -> CGRect

    /// Brings the window to the front and gives it keyboard focus.
    func focus(_ id: WindowIdentifier) async throws(WindowEngineError)

    func setVisibility(
        _ visibility: WindowVisibility,
        for id: WindowIdentifier,
        strategy: VisibilityStrategyKind
    ) async throws(WindowEngineError)

    /// Presses the window's close button. The app may show a save prompt.
    func close(_ id: WindowIdentifier) async throws(WindowEngineError)

    /// Enters or leaves native full screen (ADR-0014). Success means the request was delivered;
    /// the change itself arrives as `.changed(_, .fullscreenChanged)`.
    func setFullscreen(_ fullscreen: Bool, for id: WindowIdentifier) async throws(WindowEngineError)
}
