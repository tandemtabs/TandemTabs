import AppKit
import ApplicationServices
import PrivateBridge
import TandemCore

/// Identity of a running app, captured without holding on to `NSRunningApplication`.
public struct AppInfo: Sendable, Equatable {
    public var pid: pid_t
    public var name: String
    public var bundleIdentifier: String?

    public init(pid: pid_t, name: String, bundleIdentifier: String?) {
        self.pid = pid
        self.name = name
        self.bundleIdentifier = bundleIdentifier
    }
}

/// Point-in-time AX view of one window. Fields are optional where the app may not
/// answer; `errors` lists every attribute read that failed (never silently dropped).
public struct AXWindowSnapshot: Sendable {
    public var element: AXElement
    public var app: AppInfo
    /// Index in the app's `AXWindows` array (front-to-back within the app).
    public var index: Int
    public var title: String?
    public var frame: CGRect?
    public var role: String?
    public var subrole: String?
    public var isMinimized: Bool
    public var isFullscreen: Bool
    public var isMain: Bool
    public var isFocused: Bool
    public var capabilities: WindowCapabilities
    /// From the PrivateBridge; `nil` when it is disabled or failed.
    public var cgWindowID: CGWindowID?
    public var errors: [AXFailure]

    public var isStandardWindow: Bool { role == kAXWindowRole && subrole == kAXStandardWindowSubrole }

    /// Converts to the shared contract. The caller supplies the engine token.
    public func descriptor(token: UInt64) -> WindowDescriptor {
        WindowDescriptor(
            id: WindowIdentifier(pid: app.pid, token: token, cgWindowID: cgWindowID),
            bundleIdentifier: app.bundleIdentifier,
            appName: app.name,
            title: title ?? "",
            frame: frame ?? .zero,
            role: role ?? "",
            subrole: subrole,
            isMinimized: isMinimized,
            isFullscreen: isFullscreen,
            capabilities: capabilities,
            windowIndex: index
        )
    }
}

public struct AXAppSnapshot: Sendable {
    public var app: AppInfo
    public var windows: [AXWindowSnapshot]
    /// Set when the window list itself could not be read.
    public var error: AXFailure?
}

/// Spike-grade, synchronous window discovery. The M2 engine wraps this per app in actors.
public enum AXWindowInspector {
    /// Default per-app AX messaging timeout (PROJECT_PLAN §3.4).
    public static let defaultTimeout: Float = 0.25

    /// Running apps with `.regular` activation policy (Dock apps), excluding this process.
    public static func regularApps() -> [AppInfo] {
        let me = ProcessInfo.processInfo.processIdentifier
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.processIdentifier != me && !$0.isTerminated }
            .map {
                AppInfo(pid: $0.processIdentifier, name: $0.localizedName ?? "pid \($0.processIdentifier)",
                        bundleIdentifier: $0.bundleIdentifier)
            }
    }

    public static func snapshotAll(timeout: Float = defaultTimeout) -> [AXAppSnapshot] {
        regularApps().map { snapshot(app: $0, timeout: timeout) }
    }

    public static func snapshot(app: AppInfo, timeout: Float = defaultTimeout) -> AXAppSnapshot {
        let appElement = AXElement.application(pid: app.pid)
        try? appElement.setMessagingTimeout(timeout)
        let windows: [AXElement]
        do {
            windows = try appElement.elements(kAXWindowsAttribute)
        } catch {
            return AXAppSnapshot(app: app, windows: [], error: error)
        }
        let snapshots = windows.enumerated().map { index, window in
            try? window.setMessagingTimeout(timeout)
            return snapshot(window: window, app: app, index: index)
        }
        return AXAppSnapshot(app: app, windows: snapshots, error: nil)
    }

    public static func snapshot(window: AXElement, app: AppInfo, index: Int) -> AXWindowSnapshot {
        var errors: [AXFailure] = []
        func read<T>(_ body: () throws(AXFailure) -> T?) -> T? {
            do { return try body() } catch { errors.append(error); return nil }
        }

        let title = read { () throws(AXFailure) in try window.string(kAXTitleAttribute) }
        let frame = read { () throws(AXFailure) in try window.frame() }
        let role = read { () throws(AXFailure) in try window.string(kAXRoleAttribute) }
        let subrole = read { () throws(AXFailure) in try window.string(kAXSubroleAttribute) }
        let minimized = read { () throws(AXFailure) in try window.bool(kAXMinimizedAttribute) } ?? false
        let fullscreen = read { () throws(AXFailure) in try window.bool(AXAttributeName.fullScreen) } ?? false
        let main = read { () throws(AXFailure) in try window.bool(kAXMainAttribute) } ?? false
        let focused = read { () throws(AXFailure) in try window.bool(kAXFocusedAttribute) } ?? false
        let actions = read { () throws(AXFailure) in try window.actionNames() } ?? []
        let closeButton = read { () throws(AXFailure) in try window.element(kAXCloseButtonAttribute) }

        // Unsupported attributes are normal (e.g. AXFullScreen on panels); keep only real failures.
        errors.removeAll { $0.isUnsupported }

        return AXWindowSnapshot(
            element: window,
            app: app,
            index: index,
            title: title,
            frame: frame,
            role: role,
            subrole: subrole,
            isMinimized: minimized,
            isFullscreen: fullscreen,
            isMain: main,
            isFocused: focused,
            capabilities: capabilities(
                positionSettable: window.isSettable(kAXPositionAttribute),
                sizeSettable: window.isSettable(kAXSizeAttribute),
                minimizedSettable: window.isSettable(kAXMinimizedAttribute),
                actions: actions,
                hasCloseButton: closeButton != nil
            ),
            cgWindowID: PrivateBridge.windowID(for: window.raw),
            errors: errors
        )
    }

    /// Pure capability derivation, separated for unit tests.
    public static func capabilities(
        positionSettable: Bool, sizeSettable: Bool, minimizedSettable: Bool,
        actions: [String], hasCloseButton: Bool
    ) -> WindowCapabilities {
        var caps: WindowCapabilities = []
        if positionSettable { caps.insert(.move) }
        if sizeSettable { caps.insert(.resize) }
        if minimizedSettable { caps.insert(.minimize) }
        if actions.contains(kAXRaiseAction) { caps.insert(.raise) }
        if hasCloseButton { caps.insert(.close) }
        return caps
    }

    /// The system-wide focused app pid and its focused window, as AX reports them.
    public static func focusedWindow(timeout: Float = defaultTimeout) -> (pid: pid_t, window: AXElement?)? {
        let system = AXElement.systemWide
        try? system.setMessagingTimeout(timeout)
        guard let app = try? system.element(kAXFocusedApplicationAttribute),
              let pid = try? app.pid()
        else { return nil }
        try? app.setMessagingTimeout(timeout)
        return (pid, try? app.element(kAXFocusedWindowAttribute))
    }
}
