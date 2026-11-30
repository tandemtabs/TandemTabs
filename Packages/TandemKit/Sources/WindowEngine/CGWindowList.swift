import CoreGraphics
import Foundation

/// One entry from `CGWindowListCopyWindowInfo`. Titles are deliberately omitted:
/// `kCGWindowName` for other apps needs Screen Recording, which TandemTabs avoids.
public struct CGWindowEntry: Sendable, Equatable {
    public var windowID: CGWindowID
    public var ownerPID: pid_t
    public var ownerName: String?
    /// Global coordinates, top-left origin (same convention as AX).
    public var bounds: CGRect
    /// 0 for ordinary windows; menus, the Dock, overlays etc. use other layers.
    public var layer: Int
    public var isOnScreen: Bool
    public var alpha: Double
    /// Position in the list. With on-screen queries, 0 is the front-most window.
    public var order: Int

    public init(
        windowID: CGWindowID, ownerPID: pid_t, ownerName: String? = nil, bounds: CGRect,
        layer: Int = 0, isOnScreen: Bool = true, alpha: Double = 1, order: Int = 0
    ) {
        self.windowID = windowID
        self.ownerPID = ownerPID
        self.ownerName = ownerName
        self.bounds = bounds
        self.layer = layer
        self.isOnScreen = isOnScreen
        self.alpha = alpha
        self.order = order
    }
}

public enum CGWindowList {
    /// Live window list, front-to-back.
    /// - Parameter onScreenOnly: on-screen windows only (excludes minimized and other-Space
    ///   windows). The order is front-to-back in both modes, but only meaningful on-screen.
    public static func entries(onScreenOnly: Bool = true) -> [CGWindowEntry] {
        var options: CGWindowListOption = [.excludeDesktopElements]
        options.insert(onScreenOnly ? .optionOnScreenOnly : .optionAll)
        guard let info = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        return parse(info)
    }

    /// Parses raw `CGWindowListCopyWindowInfo` dictionaries. Entries missing an ID,
    /// owner PID or bounds are dropped. `order` is the index in the input.
    public static func parse(_ info: [[String: Any]]) -> [CGWindowEntry] {
        var result: [CGWindowEntry] = []
        result.reserveCapacity(info.count)
        for (index, dict) in info.enumerated() {
            guard let id = (dict[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let pid = (dict[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  let boundsDict = dict[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary)
            else { continue }
            result.append(CGWindowEntry(
                windowID: id,
                ownerPID: pid,
                ownerName: dict[kCGWindowOwnerName as String] as? String,
                bounds: bounds,
                layer: (dict[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0,
                isOnScreen: (dict[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue ?? false,
                alpha: (dict[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1,
                order: index
            ))
        }
        return result
    }

    /// True when `front` is above `back` in a front-to-back list. `nil` if either is absent.
    public static func isAbove(_ front: CGWindowID, _ back: CGWindowID, in entries: [CGWindowEntry]) -> Bool? {
        guard let f = entries.firstIndex(where: { $0.windowID == front }),
              let b = entries.firstIndex(where: { $0.windowID == back })
        else { return nil }
        return f < b
    }
}

/// Public fallback for AX → CGWindowID mapping (ADR-0002): match by owner pid and
/// frame, preferring the front-most candidate. Used when the PrivateBridge is off.
public enum CGWindowMatcher {
    public enum Match: Sendable, Equatable {
        case none
        case unique(CGWindowID)
        /// Several entries fit equally well; ordered front-to-back.
        case ambiguous([CGWindowID])

        public var windowID: CGWindowID? {
            if case .unique(let id) = self { return id }
            return nil
        }
    }

    /// Max per-edge difference (points) for a frame to count as equal.
    public static let defaultTolerance: CGFloat = 1

    public static func framesMatch(_ a: CGRect, _ b: CGRect, tolerance: CGFloat = defaultTolerance) -> Bool {
        abs(a.minX - b.minX) <= tolerance && abs(a.minY - b.minY) <= tolerance
            && abs(a.width - b.width) <= tolerance && abs(a.height - b.height) <= tolerance
    }

    /// Candidates for one AX window: same pid, layer 0, matching frame, not already claimed.
    public static func candidates(
        pid: pid_t, frame: CGRect, in entries: [CGWindowEntry],
        excluding claimed: Set<CGWindowID> = [], tolerance: CGFloat = defaultTolerance
    ) -> [CGWindowEntry] {
        entries
            .filter {
                $0.ownerPID == pid && $0.layer == 0 && !claimed.contains($0.windowID)
                    && framesMatch($0.bounds, frame, tolerance: tolerance)
            }
            .sorted { $0.order < $1.order }
    }

    public static func match(
        pid: pid_t, frame: CGRect, in entries: [CGWindowEntry],
        excluding claimed: Set<CGWindowID> = [], tolerance: CGFloat = defaultTolerance
    ) -> Match {
        let found = candidates(pid: pid, frame: frame, in: entries, excluding: claimed, tolerance: tolerance)
        switch found.count {
        case 0: return .none
        case 1: return .unique(found[0].windowID)
        default: return .ambiguous(found.map(\.windowID))
        }
    }

    /// Matches a list of AX windows (in AX order, which is front-to-back per app) so no
    /// two windows claim the same entry. When several AX windows of one app share a
    /// frame, they are assigned to candidates in z-order; such assignments are reported
    /// as `.ambiguous` because frame data alone cannot prove them.
    public static func matchAll(
        _ windows: [(pid: pid_t, frame: CGRect?)], in entries: [CGWindowEntry],
        tolerance: CGFloat = defaultTolerance
    ) -> [Match] {
        var claimed: Set<CGWindowID> = []
        var results: [Match] = []
        for (i, window) in windows.enumerated() {
            guard let frame = window.frame else { results.append(.none); continue }
            let found = candidates(pid: window.pid, frame: frame, in: entries, excluding: claimed, tolerance: tolerance)
            guard let first = found.first else { results.append(.none); continue }
            claimed.insert(first.windowID)
            let sameFrameSiblings = windows.enumerated().contains { j, other in
                j != i && other.pid == window.pid
                    && other.frame.map { framesMatch($0, frame, tolerance: tolerance) } == true
            }
            results.append(sameFrameSiblings || found.count > 1 ? .ambiguous(found.map(\.windowID)) : .unique(first.windowID))
        }
        return results
    }
}
