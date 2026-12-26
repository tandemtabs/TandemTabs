import CoreGraphics

/// Which part of the source window a picture-in-picture panel shows.
///
/// Zooming crops the capture itself (`SCStreamConfiguration.sourceRect`), so zoomed-in text is
/// captured at full detail instead of being an enlarged copy of a small frame. The visible part
/// keeps the window's aspect ratio, so the panel never changes shape.
/// Coordinates are fractions of the window (0...1), top-left origin.
struct MirrorZoom: Equatable {
    static let maximum: CGFloat = 4

    /// 1 shows the whole window; 2 shows a quarter of it (half the width and half the height).
    private(set) var scale: CGFloat = 1
    /// Top-left corner of the visible part, as a fraction of the window.
    private(set) var origin: CGPoint = .zero

    var isZoomed: Bool { scale > 1.001 }

    /// Size of the visible part as a fraction of the window.
    var visibleFraction: CGFloat { 1 / scale }

    /// Zooms by `factor` (above 1 zooms in) keeping the window point under `anchor` fixed.
    /// `anchor` is a fraction of the panel (0...1, top-left origin).
    mutating func zoom(by factor: CGFloat, at anchor: CGPoint) {
        guard factor > 0, factor.isFinite else { return }
        let anchor = CGPoint(x: min(max(anchor.x, 0), 1), y: min(max(anchor.y, 0), 1))
        let before = visibleFraction
        let pinned = CGPoint(x: origin.x + anchor.x * before, y: origin.y + anchor.y * before)
        scale = min(max(scale * factor, 1), Self.maximum)
        let after = visibleFraction
        origin = CGPoint(x: pinned.x - anchor.x * after, y: pinned.y - anchor.y * after)
        clamp()
    }

    /// Moves the visible part. `dx`/`dy` are scroll deltas in panel points: positive values reveal
    /// content to the left / above, like scrolling a document.
    mutating func pan(dx: CGFloat, dy: CGFloat, panelSize: CGSize) {
        guard isZoomed, panelSize.width > 0, panelSize.height > 0 else { return }
        origin.x -= dx / panelSize.width * visibleFraction
        origin.y -= dy / panelSize.height * visibleFraction
        clamp()
    }

    mutating func reset() { self = MirrorZoom() }

    /// The part of a window of `windowSize` points to capture, in the window's own coordinates.
    func sourceRect(windowSize: CGSize) -> CGRect {
        let fraction = visibleFraction
        return CGRect(x: (origin.x * windowSize.width).rounded(), y: (origin.y * windowSize.height).rounded(),
                      width: (windowSize.width * fraction).rounded(), height: (windowSize.height * fraction).rounded())
    }

    private mutating func clamp() {
        let limit = 1 - visibleFraction
        origin = CGPoint(x: min(max(origin.x, 0), limit), y: min(max(origin.y, 0), limit))
        if !isZoomed { scale = 1; origin = .zero }
    }
}

/// How many pixels to capture for a panel: twice its pixel size, so the downscaled picture stays
/// sharp, but never more than the captured part of the window really has.
enum MirrorCaptureSize {
    static func pixels(panelSize: CGSize, backingScale: CGFloat, source: CGRect, sourceScale: CGFloat) -> (width: Int, height: Int) {
        let oversample: CGFloat = 2
        let wanted = min(panelSize.width * backingScale * oversample, source.width * max(sourceScale, 1))
        let aspect = panelSize.width > 0 ? panelSize.height / panelSize.width : 0.625
        let width = max(Int(wanted.rounded()), 64)
        return (width, max(Int((CGFloat(width) * aspect).rounded()), 64))
    }
}
