import CoreGraphics
import Foundation

// Persisted intent. None of these types may contain live OS handles or PIDs.

public struct Workspace: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public var name: String
    public var groups: [WindowGroup]

    public init(id: UUID = UUID(), name: String = "Default", groups: [WindowGroup] = []) {
        self.id = id
        self.name = name
        self.groups = groups
    }
}

public struct WindowGroup: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public var name: String?
    /// Array order is display order.
    public var tabs: [GroupTab]
    public var activeTabID: GroupTab.ID?
    /// Last known content rect (top-left global coordinates).
    public var contentFrame: CGRect?
    public var displayHint: DisplayHint?
    /// ADR-0012: true = background tabs are minimized (only the selected tab shows in Mission
    /// Control). nil/false = background tabs stay stacked behind the selected one (ADR-0004).
    public var minimizesInactiveTabs: Bool?
    /// ADR-0016: two tabs shown side by side in the group's frame. nil = one tab at a time.
    public var split: SplitLayout?

    public init(
        id: UUID = UUID(),
        name: String? = nil,
        tabs: [GroupTab] = [],
        activeTabID: GroupTab.ID? = nil,
        contentFrame: CGRect? = nil,
        displayHint: DisplayHint? = nil,
        minimizesInactiveTabs: Bool? = nil,
        split: SplitLayout? = nil
    ) {
        self.id = id
        self.name = name
        self.tabs = tabs
        self.activeTabID = activeTabID
        self.contentFrame = contentFrame
        self.displayHint = displayHint
        self.minimizesInactiveTabs = minimizesInactiveTabs
        self.split = split
    }
}

/// ADR-0016: side-by-side tabs. `leading` takes the left part of the content frame (`ratio` of
/// its width), `trailing` the rest.
public struct SplitLayout: Codable, Sendable, Equatable, Hashable {
    public var leading: GroupTab.ID
    public var trailing: GroupTab.ID
    /// Width of the leading pane as a fraction of the content width.
    public var ratio: Double

    public static let ratioRange: ClosedRange<Double> = 0.15...0.85

    public init(leading: GroupTab.ID, trailing: GroupTab.ID, ratio: Double = 0.5) {
        self.leading = leading
        self.trailing = trailing
        self.ratio = min(max(ratio, Self.ratioRange.lowerBound), Self.ratioRange.upperBound)
    }

    public var tabIDs: [GroupTab.ID] { [leading, trailing] }
    public func contains(_ tabID: GroupTab.ID) -> Bool { tabID == leading || tabID == trailing }

    /// The two pane frames inside `content` (top-left coordinates), whole points.
    public func paneFrames(in content: CGRect) -> (leading: CGRect, trailing: CGRect) {
        let leadingWidth = (content.width * ratio).rounded()
        let leading = CGRect(x: content.minX, y: content.minY, width: leadingWidth, height: content.height)
        let trailing = CGRect(x: content.minX + leadingWidth, y: content.minY, width: content.width - leadingWidth, height: content.height)
        return (leading, trailing)
    }
}

public struct GroupTab: Identifiable, Codable, Sendable, Equatable {
    /// Stable tab identity, independent of which window is currently bound to it.
    public let id: UUID
    public var reference: WindowReference
    /// Restored when the tab is detached or the group is ungrouped.
    public var preGroupFrame: CGRect?

    public init(id: UUID = UUID(), reference: WindowReference, preGroupFrame: CGRect? = nil) {
        self.id = id
        self.reference = reference
        self.preGroupFrame = preGroupFrame
    }
}

/// ADR-0011: the window server's number for the window at save time, tagged with the login
/// session it belongs to. It identifies the window exactly when TandemTabs restarts while the app
/// keeps running, and is ignored in any other session (window numbers restart after a logout or
/// reboot). It is a hint, never a handle: nothing is ever addressed through it.
public struct SessionWindowHint: Codable, Sendable, Equatable {
    public var windowNumber: UInt32
    public var session: String

    public init(windowNumber: UInt32, session: String) {
        self.windowNumber = windowNumber
        self.session = session
    }
}

/// Enough metadata to try to find the same window again after a restart or app relaunch.
public struct WindowReference: Codable, Sendable, Equatable {
    public var bundleIdentifier: String
    public var appDisplayName: String
    public var lastKnownTitle: String
    public var lastKnownFrame: CGRect?
    public var subrole: String?
    /// The window's index in the app's window list at save time.
    public var windowIndexHint: Int?
    /// ADR-0011. Optional: older state files decode with nil.
    public var sessionWindowHint: SessionWindowHint?

    public init(
        bundleIdentifier: String,
        appDisplayName: String,
        lastKnownTitle: String,
        lastKnownFrame: CGRect? = nil,
        subrole: String? = nil,
        windowIndexHint: Int? = nil,
        sessionWindowHint: SessionWindowHint? = nil
    ) {
        self.bundleIdentifier = bundleIdentifier
        self.appDisplayName = appDisplayName
        self.lastKnownTitle = lastKnownTitle
        self.lastKnownFrame = lastKnownFrame
        self.subrole = subrole
        self.windowIndexHint = windowIndexHint
        self.sessionWindowHint = sessionWindowHint
    }
}

public struct DisplayHint: Codable, Sendable, Equatable {
    public var localizedName: String
    public var frame: CGRect

    public init(localizedName: String, frame: CGRect) {
        self.localizedName = localizedName
        self.frame = frame
    }
}

/// Runtime-only link between a persisted `Tab` and a live window. Never persisted.
public enum BindingState: Sendable, Equatable {
    case bound(WindowIdentifier)
    case searching
    case disconnected
    case ambiguous([WindowIdentifier])
}
