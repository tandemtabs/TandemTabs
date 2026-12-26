import AppKit
import AVFoundation
import Coordinator
import CoreMedia
import ScreenCaptureKit
import TandemCore

/// Picture in picture of whole windows (ADR-0017): a live ScreenCaptureKit mirror of one window in
/// a small floating panel, on every Space and next to full screen apps. The only module that
/// imports ScreenCaptureKit. Frames go straight from the capture to an
/// `AVSampleBufferDisplayLayer` (IOSurface, no CPU copy); nothing is recorded or saved.
///
/// Spike numbers (2026-12-26): covered windows capture live and correctly (Chrome, VS Code
/// included); < 5 % CPU at 30 fps, ~10 MB; minimized windows produce no frames.
@MainActor
public final class MirrorController: PictureInPictureHosting {
    public var onActivate: @MainActor (WindowIdentifier) -> Void = { _ in }
    public var onClosed: @MainActor (WindowIdentifier) -> Void = { _ in }
    private var sessions: [WindowIdentifier: MirrorSession] = [:]

    public init() {}

    public func open(_ window: WindowIdentifier, sourceFrame: CGRect) async throws(PictureInPictureError) {
        if sessions[window] != nil { return }
        guard let number = window.cgWindowID else { throw .windowUnavailable }
        guard CGPreflightScreenCaptureAccess() else {
            _ = CGRequestScreenCaptureAccess() // the system prompt, shown once
            throw .permissionDenied
        }
        let scWindow: SCWindow
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            guard let match = content.windows.first(where: { $0.windowID == number }) else { throw PictureInPictureError.windowUnavailable }
            scWindow = match
        } catch let error as PictureInPictureError {
            throw error
        } catch {
            let code = (error as NSError).code
            throw code == SCStreamError.userDeclined.rawValue ? .permissionDenied : .failed(error.localizedDescription)
        }
        let session = MirrorSession(window: window, source: scWindow, sourceFrame: sourceFrame, stackIndex: sessions.count)
        session.onActivate = { [weak self] in self?.onActivate(window) }
        session.onClose = { [weak self, weak session] in
            guard let self, self.sessions.removeValue(forKey: window) != nil else { return }
            session?.tearDown()
            self.onClosed(window)
        }
        do {
            try await session.start()
        } catch {
            session.tearDown()
            throw .failed(error.localizedDescription)
        }
        sessions[window] = session
    }

    public func close(_ window: WindowIdentifier) {
        sessions.removeValue(forKey: window)?.tearDown()
    }

    public func setVisible(_ visible: Bool, for window: WindowIdentifier) {
        sessions[window]?.setVisible(visible)
    }
}

// MARK: - Session

@MainActor
final class MirrorSession: NSObject, NSWindowDelegate {
    static let baseFPS: Int32 = 5
    static let hoverFPS: Int32 = 15

    let window: WindowIdentifier
    var onActivate: () -> Void = {}
    var onClose: () -> Void = {}
    private let source: SCWindow
    private let panel: MirrorPanel
    private let view: MirrorView
    private let output: FrameOutput
    private var stream: SCStream?
    private var capturing = false
    private var visible = true
    private var fps = MirrorSession.baseFPS

    init(window: WindowIdentifier, source: SCWindow, sourceFrame: CGRect, stackIndex: Int) {
        self.window = window
        self.source = source
        let size = Self.initialSize(for: sourceFrame)
        panel = MirrorPanel(size: size)
        view = MirrorView(frame: NSRect(origin: .zero, size: size))
        output = FrameOutput(layer: view.display)
        super.init()
        panel.contentView = view
        panel.delegate = self
        panel.setAccessibilityLabel("Picture in picture: \(source.owningApplication?.applicationName ?? "window")")
        view.onClick = { [weak self] in self?.onActivate() }
        view.onCloseButton = { [weak self] in self?.onClose() }
        view.onHover = { [weak self] hovering in self?.setFPS(hovering ? Self.hoverFPS : Self.baseFPS) }
        output.onStop = { [weak self] in self?.onClose() }
        panel.setFrameOrigin(Self.initialOrigin(size: size, sourceFrame: sourceFrame, stackIndex: stackIndex))
    }

    func start() async throws {
        let stream = SCStream(filter: SCContentFilter(desktopIndependentWindow: source), configuration: configuration(), delegate: output)
        try stream.addStreamOutput(output, type: .screen, sampleHandlerQueue: output.queue)
        try await stream.startCapture()
        self.stream = stream
        capturing = true
        panel.orderFrontRegardless()
    }

    func setVisible(_ visible: Bool) {
        guard visible != self.visible else { return }
        self.visible = visible
        if visible {
            panel.orderFrontRegardless()
            resumeCapture()
        } else {
            panel.orderOut(nil)
            pauseCapture()
        }
    }

    func tearDown() {
        let stream = self.stream
        self.stream = nil
        capturing = false
        if let stream { Task { try? await stream.stopCapture() } }
        panel.delegate = nil
        panel.close()
    }

    private func pauseCapture() {
        guard capturing, let stream else { return }
        capturing = false
        Task { try? await stream.stopCapture() }
    }

    private func resumeCapture() {
        guard !capturing, let stream else { return }
        capturing = true
        Task { [weak self] in
            do { try await stream.startCapture() } catch { self?.onClose() }
        }
    }

    private func setFPS(_ value: Int32) {
        guard value != fps else { return }
        fps = value
        updateConfiguration()
    }

    private func updateConfiguration() {
        guard let stream else { return }
        let config = configuration()
        Task { try? await stream.updateConfiguration(config) }
    }

    private func configuration() -> SCStreamConfiguration {
        let scale = panel.backingScaleFactor
        let config = SCStreamConfiguration()
        config.width = max(Int(panel.frame.width * scale), 64)
        config.height = max(Int(panel.frame.height * scale), 64)
        config.minimumFrameInterval = CMTime(value: 1, timescale: fps)
        config.queueDepth = 3
        config.showsCursor = false
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.ignoreShadowsSingleWindow = true
        return config
    }

    // NSWindowDelegate: the capture resolution follows the panel size.
    func windowDidEndLiveResize(_ notification: Notification) { updateConfiguration() }
    func windowDidChangeBackingProperties(_ notification: Notification) { updateConfiguration() }

    // MARK: Placement

    /// 28 % of the screen width (240–480 pt), with the source's aspect ratio.
    static func initialSize(for sourceFrame: CGRect) -> CGSize {
        let screenWidth = (screen(for: sourceFrame) ?? NSScreen.main)?.visibleFrame.width ?? 1440
        let width = min(max(screenWidth * 0.28, 240), 480).rounded()
        let aspect = sourceFrame.width > 0 ? sourceFrame.height / sourceFrame.width : 0.625
        return CGSize(width: width, height: max((width * min(max(aspect, 0.3), 2)).rounded(), 120))
    }

    /// Bottom-right of the source's screen, stacked upwards for more panels.
    static func initialOrigin(size: CGSize, sourceFrame: CGRect, stackIndex: Int) -> NSPoint {
        let visible = (screen(for: sourceFrame) ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 875)
        let inset: CGFloat = 20
        let y = visible.minY + inset + CGFloat(stackIndex) * (size.height + 12)
        return NSPoint(x: visible.maxX - size.width - inset, y: min(y, visible.maxY - size.height - inset))
    }

    /// The screen of a frame in top-left (AX) coordinates.
    static func screen(for frame: CGRect) -> NSScreen? {
        guard let primary = NSScreen.screens.first else { return nil }
        let flipped = CGRect(x: frame.minX, y: primary.frame.maxY - frame.maxY, width: frame.width, height: frame.height)
        return NSScreen.screens.max { a, b in
            a.frame.intersection(flipped).width * a.frame.intersection(flipped).height
                < b.frame.intersection(flipped).width * b.frame.intersection(flipped).height
        }
    }
}

// MARK: - Frames (capture queue)

/// Receives frames on the capture queue and hands them to the display layer's renderer.
final class FrameOutput: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    let queue = DispatchQueue(label: "io.github.tandemtabs.mirror", qos: .userInteractive)
    private let renderer: AVSampleBufferVideoRenderer
    var onStop: @MainActor () -> Void = {}

    init(layer: AVSampleBufferDisplayLayer) {
        renderer = layer.sampleBufferRenderer
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sample.isValid else { return }
        let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first
        guard let raw = info?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete else { return }
        if renderer.status == .failed { renderer.flush() }
        renderer.enqueue(sample)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        // The window closed or capture was revoked: the panel goes away.
        Task { @MainActor [onStop] in onStop() }
    }
}

// MARK: - Panel and view

final class MirrorPanel: NSPanel {
    init(size: CGSize) {
        super.init(contentRect: NSRect(origin: .zero, size: size), styleMask: [.nonactivatingPanel, .borderless, .resizable],
                   backing: .buffered, defer: false)
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        hasShadow = true
        backgroundColor = .clear
        isOpaque = false
        contentAspectRatio = size
        minSize = NSSize(width: 160, height: 90)
        animationBehavior = .utilityWindow
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class MirrorView: NSView {
    let display = AVSampleBufferDisplayLayer()
    var onClick: () -> Void = {}
    var onCloseButton: () -> Void = {}
    var onHover: (Bool) -> Void = { _ in }
    private let closeButton = NSButton()
    private var dragStart: NSPoint?
    private var originAtDragStart: NSPoint = .zero
    private var dragged = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.borderColor = NSColor.white.withAlphaComponent(0.15).cgColor
        layer?.borderWidth = 1
        display.videoGravity = .resizeAspect
        display.frame = bounds
        display.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        layer?.addSublayer(display)

        closeButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Close Picture in Picture")
        closeButton.symbolConfiguration = .init(pointSize: 16, weight: .semibold).applying(.init(hierarchicalColor: .white))
        closeButton.isBordered = false
        closeButton.target = self
        closeButton.action = #selector(closeTapped)
        closeButton.frame = NSRect(x: 8, y: frame.height - 30, width: 22, height: 22)
        closeButton.autoresizingMask = [.maxXMargin, .minYMargin]
        closeButton.alphaValue = 0
        closeButton.toolTip = "Close Picture in Picture"
        addSubview(closeButton)
        toolTip = "Click to show the window"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { setHover(true) }
    override func mouseExited(with event: NSEvent) { setHover(false) }

    private func setHover(_ hovering: Bool) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            closeButton.animator().alphaValue = hovering ? 1 : 0
        }
        onHover(hovering)
    }

    @objc private func closeTapped() { onCloseButton() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        dragStart = NSEvent.mouseLocation
        originAtDragStart = window?.frame.origin ?? .zero
        dragged = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = dragStart, let window else { return }
        let now = NSEvent.mouseLocation
        if hypot(now.x - start.x, now.y - start.y) > 3 { dragged = true }
        guard dragged else { return }
        window.setFrameOrigin(NSPoint(x: originAtDragStart.x + now.x - start.x, y: originAtDragStart.y + now.y - start.y))
    }

    override func mouseUp(with event: NSEvent) {
        defer { dragStart = nil }
        if dragged { snapToEdges() } else { onClick() }
    }

    /// Released near a screen edge: snaps to a 20 pt inset, like system picture in picture.
    private func snapToEdges() {
        guard let window, let visible = (window.screen ?? NSScreen.main)?.visibleFrame else { return }
        let inset: CGFloat = 20, reach: CGFloat = 60
        var frame = window.frame
        if frame.minX - visible.minX < reach { frame.origin.x = visible.minX + inset }
        if visible.maxX - frame.maxX < reach { frame.origin.x = visible.maxX - frame.width - inset }
        if frame.minY - visible.minY < reach { frame.origin.y = visible.minY + inset }
        if visible.maxY - frame.maxY < reach { frame.origin.y = visible.maxY - frame.height - inset }
        frame.origin.x = min(max(frame.minX, visible.minX), visible.maxX - frame.width)
        frame.origin.y = min(max(frame.minY, visible.minY), visible.maxY - frame.height)
        window.setFrame(frame, display: true, animate: true)
    }
}
