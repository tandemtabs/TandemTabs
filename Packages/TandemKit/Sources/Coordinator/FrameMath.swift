import CoreGraphics

/// Pure frame helpers for the group frame negotiation of ADR-0004 and the tolerances of ADR-0007.
/// All rects are global, top-left origin.
public enum FrameMath {
    /// ADR-0007: an actual frame within 1 pt of the request on every edge counts as applied.
    public static let appliedTolerance: CGFloat = 1
    /// ADR-0004: a member that differs from the content frame by more than this is centered behind it.
    public static let centerTolerance: CGFloat = 2
    /// ADR-0004: a member that would peek out by more than this gets the Minimize fallback.
    public static let peekTolerance: CGFloat = 8

    /// True when every edge of `a` is within `tolerance` of the same edge of `b`.
    public static func approximatelyEqual(_ a: CGRect, _ b: CGRect, tolerance: CGFloat = appliedTolerance) -> Bool {
        abs(a.minX - b.minX) <= tolerance && abs(a.minY - b.minY) <= tolerance
            && abs(a.maxX - b.maxX) <= tolerance && abs(a.maxY - b.maxY) <= tolerance
    }

    /// The largest frame every member accepts: the requested origin with the size grown to the
    /// largest accepted width and height (the union of the members' minimums), then clamped to
    /// `screen` (size first, then position) when known.
    public static func negotiatedFrame(target: CGRect, accepted: [CGRect], screen: CGRect?) -> CGRect {
        var result = target
        for frame in accepted {
            result.size.width = max(result.size.width, frame.width)
            result.size.height = max(result.size.height, frame.height)
        }
        guard let screen, !screen.isNull, screen.width > 0, screen.height > 0 else { return result }
        result.size.width = min(result.width, screen.width)
        result.size.height = min(result.height, screen.height)
        result.origin.x = min(max(result.minX, screen.minX), screen.maxX - result.width)
        result.origin.y = min(max(result.minY, screen.minY), screen.maxY - result.height)
        return result
    }

    /// A rect of `size` centered on `frame`.
    public static func centered(_ size: CGSize, in frame: CGRect) -> CGRect {
        CGRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2, width: size.width, height: size.height)
    }

    /// How far `member` extends past `content` on its worst side (0 when fully behind it).
    public static func peek(of member: CGRect, outside content: CGRect) -> CGFloat {
        max(0, content.minX - member.minX, member.maxX - content.maxX, content.minY - member.minY, member.maxY - content.maxY)
    }

    /// The content frame for a new group made from a window: the window frame keeps its outer
    /// bounds and the tab bar takes the top `barHeight` points, unless the window is too short.
    public static func contentFrame(forWindowFrame frame: CGRect, barHeight: CGFloat) -> CGRect {
        guard frame.height > barHeight * 3 else { return frame }
        return CGRect(x: frame.minX, y: frame.minY + barHeight, width: frame.width, height: frame.height - barHeight)
    }

    /// The frame a detached window moves to: its pre-group frame offset by 30 pt (§4), or, when the
    /// tab was dropped at `point`, the same size with its title bar under the pointer.
    public static func detachFrame(preGroupFrame: CGRect, droppedAt point: CGPoint?) -> CGRect {
        guard let point else { return preGroupFrame.offsetBy(dx: 30, dy: 30) }
        return CGRect(x: point.x - preGroupFrame.width / 2, y: point.y - 10, width: preGroupFrame.width, height: preGroupFrame.height)
    }
}
