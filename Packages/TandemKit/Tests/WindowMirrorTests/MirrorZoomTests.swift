import CoreGraphics
import Testing
@testable import WindowMirror

@Suite struct MirrorZoomTests {
    @Test func startsShowingTheWholeWindow() {
        let zoom = MirrorZoom()
        #expect(!zoom.isZoomed)
        #expect(zoom.sourceRect(windowSize: CGSize(width: 1000, height: 600)) == CGRect(x: 0, y: 0, width: 1000, height: 600))
    }

    @Test func zoomKeepsThePointUnderThePointerFixed() {
        var zoom = MirrorZoom()
        zoom.zoom(by: 2, at: CGPoint(x: 0, y: 0))
        #expect(zoom.sourceRect(windowSize: CGSize(width: 1000, height: 600)) == CGRect(x: 0, y: 0, width: 500, height: 300))
        var centered = MirrorZoom()
        centered.zoom(by: 2, at: CGPoint(x: 0.5, y: 0.5))
        #expect(centered.sourceRect(windowSize: CGSize(width: 1000, height: 600)) == CGRect(x: 250, y: 150, width: 500, height: 300))
        var corner = MirrorZoom()
        corner.zoom(by: 2, at: CGPoint(x: 1, y: 1))
        #expect(corner.sourceRect(windowSize: CGSize(width: 1000, height: 600)) == CGRect(x: 500, y: 300, width: 500, height: 300))
    }

    @Test func zoomIsLimitedAndZoomingOutResets() {
        var zoom = MirrorZoom()
        zoom.zoom(by: 100, at: CGPoint(x: 0.5, y: 0.5))
        #expect(zoom.scale == MirrorZoom.maximum)
        zoom.zoom(by: 0.01, at: CGPoint(x: 0.2, y: 0.9))
        #expect(zoom == MirrorZoom())
    }

    @Test func panStaysInsideTheWindow() {
        var zoom = MirrorZoom()
        zoom.pan(dx: 50, dy: 50, panelSize: CGSize(width: 400, height: 240))
        #expect(zoom == MirrorZoom()) // nothing to pan at 1×
        zoom.zoom(by: 2, at: CGPoint(x: 0.5, y: 0.5))
        zoom.pan(dx: -10_000, dy: -10_000, panelSize: CGSize(width: 400, height: 240))
        #expect(zoom.origin == CGPoint(x: 0.5, y: 0.5)) // scrolled to the bottom-right edge
        zoom.pan(dx: 200, dy: 0, panelSize: CGSize(width: 400, height: 240))
        #expect(abs(zoom.origin.x - 0.25) < 0.0001) // half a panel width = a quarter of the window at 2×
    }

    @Test func captureSizeOversamplesButNeverExceedsTheSource() {
        let big = MirrorCaptureSize.pixels(panelSize: CGSize(width: 400, height: 250), backingScale: 1,
                                          source: CGRect(x: 0, y: 0, width: 1920, height: 1200), sourceScale: 1)
        #expect(big.width == 800 && big.height == 500)
        let small = MirrorCaptureSize.pixels(panelSize: CGSize(width: 400, height: 250), backingScale: 2,
                                            source: CGRect(x: 0, y: 0, width: 480, height: 300), sourceScale: 2)
        #expect(small.width == 960 && small.height == 600)
    }
}
