import CoreGraphics

/// Pure layout math for the tab strip: tab widths, overflow and hit-testing.
///
/// Tabs shrink evenly from `maxTabWidth` down to `minTabWidth`. Below that the
/// strip overflows and scrolls horizontally.
public struct TabStripLayout: Equatable, Sendable {
    public static let defaultMinTabWidth: CGFloat = 110
    public static let defaultMaxTabWidth: CGFloat = 220
    public static let defaultSpacing: CGFloat = 2

    public let tabCount: Int
    public let availableWidth: CGFloat
    public let tabWidth: CGFloat
    public let spacing: CGFloat

    public init(
        tabCount: Int,
        availableWidth: CGFloat,
        minTabWidth: CGFloat = Self.defaultMinTabWidth,
        maxTabWidth: CGFloat = Self.defaultMaxTabWidth,
        spacing: CGFloat = Self.defaultSpacing
    ) {
        self.tabCount = max(0, tabCount)
        self.availableWidth = max(0, availableWidth)
        self.spacing = spacing
        if self.tabCount == 0 {
            tabWidth = maxTabWidth
        } else {
            let fitted = (self.availableWidth - spacing * CGFloat(self.tabCount - 1)) / CGFloat(self.tabCount)
            tabWidth = min(maxTabWidth, max(minTabWidth, fitted.rounded(.down)))
        }
    }

    /// Distance from one tab's leading edge to the next.
    public var stride: CGFloat { tabWidth + spacing }

    /// Total width of all tabs including spacing.
    public var contentWidth: CGFloat {
        tabCount == 0 ? 0 : tabWidth * CGFloat(tabCount) + spacing * CGFloat(tabCount - 1)
    }

    /// True when the tabs do not fit and the strip must scroll.
    public var isOverflowing: Bool { contentWidth > availableWidth + 0.5 }

    /// Leading x of the tab at `index`, in content coordinates.
    public func minX(ofTabAt index: Int) -> CGFloat {
        CGFloat(index) * stride
    }

    /// The slot index under content x-coordinate `x`, clamped to valid indices.
    public func index(atX x: CGFloat) -> Int {
        guard tabCount > 0 else { return 0 }
        let raw = Int((x / stride).rounded(.down))
        return min(max(raw, 0), tabCount - 1)
    }

    /// The index a tab dragged from `startIndex` by `translation` points should move to.
    /// Uses the dragged tab's center, so a tab swaps once it crosses half of its neighbor.
    public func targetIndex(draggingFrom startIndex: Int, translation: CGFloat) -> Int {
        index(atX: minX(ofTabAt: startIndex) + tabWidth / 2 + translation)
    }

    /// The scroll offset that reveals tab `index` with the smallest change from `currentOffset`.
    public func scrollOffset(revealing index: Int, currentOffset: CGFloat, viewportWidth: CGFloat) -> CGFloat {
        guard tabCount > 0, isOverflowing else { return 0 }
        let maxOffset = max(0, contentWidth - viewportWidth)
        let leading = minX(ofTabAt: min(max(index, 0), tabCount - 1))
        let trailing = leading + tabWidth
        var offset = currentOffset
        if leading < offset {
            offset = leading
        } else if trailing > offset + viewportWidth {
            offset = trailing - viewportWidth
        }
        return min(max(offset, 0), maxOffset)
    }
}

/// Converts between the group's content frame and the tab bar panel frame.
public enum TabBarGeometry {
    public static let barHeight: CGFloat = 34
    /// Transparent space between the bottom of the drawn bar and the window below it. The panel
    /// still sits directly on the content; the bar is drawn this much shorter, as a rounded pill.
    public static let windowGap: CGFloat = 1
    /// Corner radius of the drawn bar (all four corners): the macOS titled-window radius.
    public static let cornerRadius: CGFloat = 10

    /// The panel frame in AppKit screen coordinates (bottom-left origin) for a group whose
    /// content frame is given in global top-left coordinates (AX convention).
    /// The bar sits directly above the content.
    public static func panelFrame(
        forContentFrame content: CGRect,
        barHeight: CGFloat = barHeight,
        primaryScreenHeight: CGFloat
    ) -> CGRect {
        CGRect(
            x: content.minX,
            y: primaryScreenHeight - content.minY,
            width: content.width,
            height: barHeight
        )
    }

    /// Converts an AppKit screen point (bottom-left origin) to global top-left coordinates.
    public static func topLeftPoint(fromAppKit point: CGPoint, primaryScreenHeight: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: primaryScreenHeight - point.y)
    }
}
