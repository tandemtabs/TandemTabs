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

    public init(binding: BindingState, isUnresponsive: Bool = false) {
        switch binding {
        case .bound: self = isUnresponsive ? .unresponsive : .bound
        case .searching: self = .searching
        case .disconnected: self = .disconnected
        case let .ambiguous(candidates): self = .ambiguous(candidates: candidates.count)
        }
    }

    /// True when the tab should show a status badge.
    public var needsIndicator: Bool { self != .bound }

    /// True when the tab has no usable live window.
    public var isDetachedFromWindow: Bool {
        switch self {
        case .disconnected, .searching, .ambiguous: true
        case .bound, .unresponsive: false
        }
    }

    var symbolName: String? {
        switch self {
        case .bound: nil
        case .searching: "magnifyingglass"
        case .disconnected: "bolt.horizontal.circle"
        case .ambiguous: "questionmark.circle"
        case .unresponsive: "hourglass"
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
        }
    }
}

/// One tab as displayed in the tab strip. A view-only projection of `Tab`.
public struct TabItem: Identifiable, Sendable, Equatable {
    public let id: Tab.ID
    public var title: String
    public var appName: String
    public var bundleIdentifier: String?
    public var status: TabStatus

    public init(id: Tab.ID, title: String, appName: String, bundleIdentifier: String?, status: TabStatus = .bound) {
        self.id = id
        self.title = title
        self.appName = appName
        self.bundleIdentifier = bundleIdentifier
        self.status = status
    }

    public init(tab: Tab, status: TabStatus = .bound) {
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
