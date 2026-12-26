import TandemCore

/// How well a tab is connected to a live window, as shown in the tab strip.
///
/// Derived from `BindingState` plus the engine's `appUnresponsive` signal, which
/// `BindingState` does not model.
public enum TabStatus: Sendable, Equatable {
    case bound
    case searching
    case disconnected
    case ambiguous(candidates: Int)
    case unresponsive
    /// The window is minimized. Shown dimmed; selecting the tab de-minimizes it.
    case minimized
    /// The window is in native fullscreen, which a group cannot contain.
    case fullscreenUnsupported
    /// The window is a background tab of the app's own native tabs (ADR-0009). Shown dimmed;
    /// selecting the tab asks the app to show it.
    case hiddenNativeTab
    /// The window is shown in a picture-in-picture panel (ADR-0017).
    case pictureInPicture

    /// Combines the binding with live window facts. Priority: no window > unresponsive >
    /// fullscreen > minimized > bound.
    public init(binding: BindingState, isUnresponsive: Bool = false, window: WindowDescriptor? = nil) {
        switch binding {
        case .bound:
            if isUnresponsive {
                self = .unresponsive
            } else if window?.isFullscreen == true {
                self = .fullscreenUnsupported
            } else if window?.isMinimized == true {
                self = .minimized
            } else {
                self = .bound
            }
        case .searching: self = .searching
        case .disconnected: self = .disconnected
        case let .ambiguous(candidates): self = .ambiguous(candidates: candidates.count)
        }
    }

    /// True when the tab should show a status badge.
    public var needsIndicator: Bool { self != .bound }

    /// True when the tab is drawn dimmed (no usable live window, or the window is minimized).
    public var isDimmed: Bool {
        switch self {
        case .disconnected, .searching, .ambiguous, .minimized, .hiddenNativeTab: true
        case .bound, .unresponsive, .fullscreenUnsupported, .pictureInPicture: false
        }
    }

    var symbolName: String? {
        switch self {
        case .bound: nil
        case .searching: "magnifyingglass"
        case .disconnected: "bolt.horizontal.circle"
        case .ambiguous: "questionmark.circle"
        case .unresponsive: "hourglass"
        case .minimized: "arrow.down.right.and.arrow.up.left"
        case .fullscreenUnsupported: "arrow.up.left.and.arrow.down.right"
        case .hiddenNativeTab: "square.on.square"
        case .pictureInPicture: "pip"
        }
    }

    /// Spoken by VoiceOver and shown as a tooltip.
    public var localizedDescription: String? {
        switch self {
        case .bound: nil
        case .searching: "Looking for window"
        case .disconnected: "Disconnected: the window is not open"
        case let .ambiguous(count): "Ambiguous: \(count) windows match"
        case .unresponsive: "App not responding"
        case .minimized: "Minimized: select to restore"
        case .fullscreenUnsupported: "Full screen: not supported in a group"
        case .hiddenNativeTab: "Hidden behind another tab in its app: select to show"
        case .pictureInPicture: "In picture in picture"
        }
    }
}

/// One tab as displayed in the tab strip. A view-only projection of `Tab`.
public struct TabItem: Identifiable, Sendable, Equatable {
    public let id: GroupTab.ID
    public var title: String
    public var appName: String
    public var bundleIdentifier: String?
    public var status: TabStatus

    public init(id: GroupTab.ID, title: String, appName: String, bundleIdentifier: String?, status: TabStatus = .bound) {
        self.id = id
        self.title = title
        self.appName = appName
        self.bundleIdentifier = bundleIdentifier
        self.status = status
    }

    public init(tab: GroupTab, status: TabStatus = .bound) {
        self.init(
            id: tab.id,
            title: tab.reference.lastKnownTitle,
            appName: tab.reference.appDisplayName,
            bundleIdentifier: tab.reference.bundleIdentifier,
            status: status
        )
    }

    /// The title, or the app name when the window has no title.
    public var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? appName : trimmed
    }

    public var accessibilityLabel: String {
        displayTitle == appName ? appName : "\(appName), \(displayTitle)"
    }
}
