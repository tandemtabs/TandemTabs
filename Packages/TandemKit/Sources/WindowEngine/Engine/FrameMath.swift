import CoreGraphics
import Dispatch

/// Monotonic clock in nanoseconds (uptime, does not advance during sleep). Used for
/// echo-suppression deadlines and latency measurements.
@inline(__always)
func monotonicNanos() -> UInt64 { DispatchTime.now().uptimeNanoseconds }

/// Frame comparison and planning rules shared by `setFrame`, echo suppression and park.
/// Pure functions, unit tested.
public enum FrameMath {
    /// ADR-0007: an applied frame counts as the requested one when every edge is within 1 pt.
    public static let tolerance: CGFloat = 1

    /// True when every edge (min/max X and Y) of `a` is within `tolerance` of `b`.
    public static func edgesMatch(_ a: CGRect, _ b: CGRect, tolerance: CGFloat = tolerance) -> Bool {
        abs(a.minX - b.minX) <= tolerance && abs(a.minY - b.minY) <= tolerance
            && abs(a.maxX - b.maxX) <= tolerance && abs(a.maxY - b.maxY) <= tolerance
    }

    public static func originsMatch(_ a: CGPoint, _ b: CGPoint, tolerance: CGFloat = tolerance) -> Bool {
        abs(a.x - b.x) <= tolerance && abs(a.y - b.y) <= tolerance
    }

    public static func sizesMatch(_ a: CGSize, _ b: CGSize, tolerance: CGFloat = tolerance) -> Bool {
        abs(a.width - b.width) <= tolerance && abs(a.height - b.height) <= tolerance
    }

    /// Outcome of comparing the frame an app applied with the one requested.
    public enum Verdict: Sendable, Equatable {
        case accepted(CGRect)
        case rejected(actual: CGRect)
    }

    public static func verdict(requested: CGRect, actual: CGRect, tolerance: CGFloat = tolerance) -> Verdict {
        edgesMatch(requested, actual, tolerance: tolerance) ? .accepted(actual) : .rejected(actual: actual)
    }

    /// One AX write in a frame change.
    public enum Step: Sendable, Equatable {
        case size(CGSize)
        case position(CGPoint)
    }

    /// The writes needed to go from `current` to `target`.
    ///
    /// - Unchanged parts are skipped (each write is IPC and produces a notification).
    /// - Moving to another display: size → position → size. The first resize lets the
    ///   window fit where it lands; the second fixes a size the move clamped (e.g. a window
    ///   larger than the source display's visible frame).
    /// - Same display: position → size, so a grow never gets clamped by the screen edge at
    ///   the old position.
    public static func plan(current: CGRect?, target: CGRect, crossesDisplays: Bool) -> [Step] {
        guard let current else { return [.size(target.size), .position(target.origin), .size(target.size)] }
        let moveNeeded = !originsMatch(current.origin, target.origin, tolerance: 0.5)
        let resizeNeeded = !sizesMatch(current.size, target.size, tolerance: 0.5)
        switch (moveNeeded, resizeNeeded) {
        case (false, false): return []
        case (false, true): return [.size(target.size)]
        case (true, false): return crossesDisplays ? [.size(target.size), .position(target.origin), .size(target.size)]
                                                   : [.position(target.origin)]
        // Move + resize: always size → position → size. Moving first can leave a large window hanging
        // off the screen edge (e.g. a full-height window moved down to make room for the tab bar),
        // and apps such as Chrome and TextEdit then ignore the following shrink (owner test,
        // 2026-12-01). The extra write costs ~2 ms.
        case (true, true): return [.size(target.size), .position(target.origin), .size(target.size)]
        }
    }

    /// Index of the display containing most of `rect` (or its center), `nil` when none.
    public static func displayIndex(for rect: CGRect, in displays: [CGRect]) -> Int? {
        var best: (index: Int, area: CGFloat)?
        for (i, display) in displays.enumerated() {
            let overlap = display.intersection(rect)
            let area = overlap.isNull ? 0 : overlap.width * overlap.height
            if area > 0, area > (best?.area ?? 0) { best = (i, area) }
        }
        if let best { return best.index }
        let center = CGPoint(x: rect.midX, y: rect.midY)
        return displays.firstIndex { $0.contains(center) }
    }

    /// True when `current` and `target` sit on different displays.
    public static func crossesDisplays(current: CGRect?, target: CGRect, displays: [CGRect]) -> Bool {
        guard let current, displays.count > 1 else { return false }
        return displayIndex(for: current, in: displays) != displayIndex(for: target, in: displays)
    }

    /// Visible sliver (points) a parked window keeps on screen.
    public static let parkSliver: CGFloat = 1

    /// Park target: the window keeps its size and moves to the bottom-right corner of its
    /// display, leaving `parkSliver` points visible. macOS may clamp it further on screen;
    /// `isParked` decides whether the result is acceptable.
    public static func parkFrame(for frame: CGRect, on display: CGRect) -> CGRect {
        CGRect(x: display.maxX - parkSliver, y: display.maxY - parkSliver, width: frame.width, height: frame.height)
    }

    /// Area of `frame` still visible on any of `displays`.
    public static func visibleArea(of frame: CGRect, displays: [CGRect]) -> CGFloat {
        displays.reduce(0) { sum, display in
            let overlap = display.intersection(frame)
            return sum + (overlap.isNull ? 0 : overlap.width * overlap.height)
        }
    }

    /// A window counts as parked when at most 5% of it (and at most 64×64 pt) stays visible.
    public static func isParked(_ frame: CGRect, displays: [CGRect]) -> Bool {
        let visible = visibleArea(of: frame, displays: displays)
        let total = max(frame.width * frame.height, 1)
        return visible <= min(total * 0.05, 64 * 64)
    }

    /// Active display bounds in global top-left coordinates (the AX convention).
    /// CoreGraphics only; safe off the main thread.
    public static func activeDisplayBounds() -> [CGRect] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return [] }
        return ids.prefix(Int(count)).map { CGDisplayBounds($0) }
    }
}
