import ApplicationServices
import Foundation
import TandemCore

/// Session-wide monotonic token source shared by all `AppSession`s. Tokens are never reused.
public final class TokenAllocator: @unchecked Sendable {
    private let lock = NSLock()
    private var next: UInt64

    public init(startingAt first: UInt64 = 1) { next = first }

    public func allocate() -> UInt64 {
        lock.withLock {
            defer { next += 1 }
            return next
        }
    }
}

/// Maps live AX elements to stable session tokens (one app). Identity is element equality,
/// which for `AXElement` is `CFEqual` (so a fresh `AXUIElement` for the same window that
/// arrives in a notification maps to the same token). Generic so it is unit-testable.
public struct WindowRegistry<Element: Hashable>: Sendable where Element: Sendable {
    public private(set) var tokens: [Element: UInt64] = [:]
    public private(set) var elements: [UInt64: Element] = [:]

    public init() {}

    public func token(for element: Element) -> UInt64? { tokens[element] }
    public func element(for token: UInt64) -> Element? { elements[token] }
    public var count: Int { tokens.count }

    /// Returns the existing token, or registers the element with a new one.
    public mutating func register(_ element: Element, allocate: () -> UInt64) -> (token: UInt64, isNew: Bool) {
        if let existing = tokens[element] { return (existing, false) }
        let token = allocate()
        tokens[element] = token
        elements[token] = element
        return (token, true)
    }

    @discardableResult
    public mutating func remove(token: UInt64) -> Element? {
        guard let element = elements.removeValue(forKey: token) else { return nil }
        tokens[element] = nil
        return element
    }
}

/// Pure mapping from AX notifications and descriptor differences to `WindowChangeKind`s.
public enum WindowChangeMapper {
    /// AX notifications the engine registers on each tracked window.
    public static let windowNotifications: [String] = [
        kAXMovedNotification, kAXResizedNotification, kAXTitleChangedNotification,
        kAXWindowMiniaturizedNotification, kAXWindowDeminiaturizedNotification,
        kAXUIElementDestroyedNotification,
    ]

    /// AX notifications the engine registers on the application element.
    public static let appNotifications: [String] = [
        kAXWindowCreatedNotification, kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification,
        kAXApplicationHiddenNotification, kAXApplicationShownNotification,
    ]

    /// What a window-level notification means before the window is re-read.
    public enum Meaning: Sendable, Equatable {
        case change(WindowChangeKind)
        case destroyed
        case created
        case focusChanged
        case appVisibilityChanged
        case unknown
    }

    public static func meaning(of notification: String) -> Meaning {
        switch notification {
        case kAXMovedNotification: .change(.moved)
        case kAXResizedNotification: .change(.resized)
        case kAXTitleChangedNotification: .change(.titleChanged)
        case kAXWindowMiniaturizedNotification: .change(.minimized)
        case kAXWindowDeminiaturizedNotification: .change(.deminimized)
        case kAXUIElementDestroyedNotification: .destroyed
        case kAXWindowCreatedNotification: .created
        case kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification: .focusChanged
        case kAXApplicationHiddenNotification, kAXApplicationShownNotification: .appVisibilityChanged
        default: .unknown
        }
    }

    /// Changes between two descriptors of the same window, in a stable order. Used by
    /// reconciliation (missed notifications) and to confirm notification-driven changes.
    /// Frame comparisons use the ADR-0007 tolerance so sub-point noise is not reported.
    public static func changes(from old: WindowDescriptor, to new: WindowDescriptor) -> [WindowChangeKind] {
        var kinds: [WindowChangeKind] = []
        if !FrameMath.originsMatch(old.frame.origin, new.frame.origin, tolerance: 0.5) { kinds.append(.moved) }
        if !FrameMath.sizesMatch(old.frame.size, new.frame.size, tolerance: 0.5) { kinds.append(.resized) }
        if old.title != new.title { kinds.append(.titleChanged) }
        if old.isMinimized != new.isMinimized { kinds.append(new.isMinimized ? .minimized : .deminimized) }
        if old.isFullscreen != new.isFullscreen { kinds.append(.fullscreenChanged) }
        return kinds
    }
}
