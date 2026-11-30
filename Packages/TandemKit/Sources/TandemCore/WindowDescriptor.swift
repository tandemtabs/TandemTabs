import CoreGraphics

/// The operations a specific window supports, as reported by the OS.
public struct WindowCapabilities: OptionSet, Sendable, Hashable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }

    public static let move = Self(rawValue: 1 << 0)
    public static let resize = Self(rawValue: 1 << 1)
    public static let minimize = Self(rawValue: 1 << 2)
    public static let raise = Self(rawValue: 1 << 3)
    public static let close = Self(rawValue: 1 << 4)

    public static let all: Self = [.move, .resize, .minimize, .raise, .close]
}

/// A point-in-time view of a live OS window.
public struct WindowDescriptor: Sendable, Equatable, Identifiable {
    public let id: WindowIdentifier
    public var bundleIdentifier: String?
    public var appName: String
    public var title: String
    /// Global coordinates with a top-left origin (the AX / CGWindowList convention).
    public var frame: CGRect
    public var role: String
    /// For example "AXStandardWindow" or "AXDialog".
    public var subrole: String?
    public var isMinimized: Bool
    public var isFullscreen: Bool
    public var capabilities: WindowCapabilities
    /// Index in the app's AX window list at discovery time (ADR-0006). Feeds `WindowReference.windowIndexHint`.
    public var windowIndex: Int?

    public init(
        id: WindowIdentifier,
        bundleIdentifier: String?,
        appName: String,
        title: String,
        frame: CGRect,
        role: String = "AXWindow",
        subrole: String? = "AXStandardWindow",
        isMinimized: Bool = false,
        isFullscreen: Bool = false,
        capabilities: WindowCapabilities = .all,
        windowIndex: Int? = nil
    ) {
        self.id = id
        self.bundleIdentifier = bundleIdentifier
        self.appName = appName
        self.title = title
        self.frame = frame
        self.role = role
        self.subrole = subrole
        self.isMinimized = isMinimized
        self.isFullscreen = isFullscreen
        self.capabilities = capabilities
        self.windowIndex = windowIndex
    }

    /// True for ordinary document/app windows, which are the only windows TandemTabs groups.
    public var isStandardWindow: Bool {
        role == "AXWindow" && subrole == "AXStandardWindow"
    }
}
