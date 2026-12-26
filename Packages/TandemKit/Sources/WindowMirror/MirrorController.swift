import AppKit
import AVFoundation
import Coordinator
import CoreMedia
import ScreenCaptureKit
import TandemCore

/// Picture in picture of whole windows (ADR-0017): a live ScreenCaptureKit mirror of one window in
/// a small panel inside its group's area, shown only while the group is in use. The only module that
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
    private var opening: Set<WindowIdentifier> = []

    public init() {}

    public func open(_ window: WindowIdentifier, sourceFrame: CGRect, container: CGRect) async throws(PictureInPictureError) {
        // A second open while the first is still starting would leave an orphaned panel.
        if sessions[window] != nil || opening.contains(window) { return }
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
        let session = MirrorSession(window: window, source: scWindow, sourceFrame: sourceFrame,
                                    container: MirrorSession.appKitRect(container), stackIndex: sessions.count)
        session.onActivate = { [weak self] in self?.onActivate(window) }
        session.onClose = { [weak self] in
            // Tear down the session taken out of the table, never a weak copy: removing it drops
            // the last strong reference, and a weak copy is then nil, which left the panel on
            // screen and the capture running (the PiP close button "did nothing").
            guard let self, let closing = self.sessions.removeValue(forKey: window) else { return }
            closing.tearDown()
            self.onClosed(window)
        }
        opening.insert(window)
        defer { opening.remove(window) }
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

    public func place(_ window: WindowIdentifier, in container: CGRect) {
        sessions[window]?.place(in: MirrorSession.appKitRect(container))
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
    /// Whether the capture should run (the panel is shown).
    private var capturing = false
    /// Whether the stream is running now; changes only when a queued start/stop finishes.
    private var streamRunning = false
    private var captureChange: Task<Void, Never>?
    private var fps = MirrorSession.baseFPS
    /// The group's content area (AppKit coordinates). The panel always stays inside it.
    private var container: NSRect
    /// Distance of the panel from the container's right and bottom edges; kept when the group moves.
    private var anchor: CGPoint
    /// Which part of the window the panel shows (pinch or ⌥-scroll to zoom, scroll to pan).
    private var zoom = MirrorZoom()
    private var configurationUpdatePending = false
    static let inset: CGFloat = 16

    init(window: WindowIdentifier, source: SCWindow, sourceFrame: CGRect, container: NSRect, stackIndex: Int) {
        self.window = window
        self.source = source
        self.container = container
        let size = Self.initialSize(for: sourceFrame, container: container)
        anchor = CGPoint(x: Self.inset, y: Self.inset + CGFloat(stackIndex) * (size.height + 10))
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
        view.onDragEnded = { [weak self] in self?.snapInsideContainer() }
        view.onResizeEnded = { [weak self] in self?.resizeEnded() }
        view.onZoom = { [weak self] factor, anchor in self?.changeZoom { $0.zoom(by: factor, at: anchor) } }
        view.onPan = { [weak self] dx, dy in
            guard let self else { return }
            let size = self.panel.frame.size
            self.changeZoom { $0.pan(dx: dx, dy: dy, panelSize: size) }
        }
        view.maximumSize = { [weak self] in
            guard let self else { return CGSize(width: 10_000, height: 10_000) }
            return CGSize(width: self.container.width * 0.9, height: self.container.height * 0.9)
        }
        output.onStop = { [weak self] in self?.onClose() }
        place(in: container)
    }

    func start() async throws {
        let stream = SCStream(filter: SCContentFilter(desktopIndependentWindow: source), configuration: configuration(), delegate: output)
        try stream.addStreamOutput(output, type: .screen, sampleHandlerQueue: output.queue)
        try await stream.startCapture()
        self.stream = stream
        capturing = true // the coordinator shows or hides it right after
        streamRunning = true
    }

    func setVisible(_ visible: Bool) {
        if visible {
            if !panel.isVisible { panel.orderFrontRegardless() }
            resumeCapture()
        } else {
            if panel.isVisible { panel.orderOut(nil) }
            pauseCapture()
        }
    }

    /// Re-places the panel at its anchor inside the (moved or resized) group area.
    func place(in container: NSRect) {
        self.container = container
        var frame = panel.frame
        // Never larger than 90 % of the group area (keeps the aspect ratio).
        let maxWidth = container.width * 0.9, maxHeight = container.height * 0.9
        let shrink = min(1, maxWidth / max(frame.width, 1), maxHeight / max(frame.height, 1))
        if shrink < 1 { frame.size = CGSize(width: (frame.width * shrink).rounded(), height: (frame.height * shrink).rounded()) }
        frame.origin = NSPoint(x: container.maxX - frame.width - anchor.x, y: container.minY + anchor.y)
        frame = clamped(frame)
        if frame != panel.frame { panel.setFrame(frame, display: true) }
    }

    /// After a drag: snaps to the group's edges when near one, stays inside, remembers the spot.
    private func snapInsideContainer() {
        let reach: CGFloat = 60, inset = Self.inset
        var frame = panel.frame
        if frame.minX - container.minX < reach { frame.origin.x = container.minX + inset }
        if container.maxX - frame.maxX < reach { frame.origin.x = container.maxX - frame.width - inset }
        if frame.minY - container.minY < reach { frame.origin.y = container.minY + inset }
        if container.maxY - frame.maxY < reach { frame.origin.y = container.maxY - frame.height - inset }
        frame = clamped(frame)
        panel.setFrame(frame, display: true, animate: true)
        rememberAnchor()
    }

    private func rememberAnchor() {
        anchor = CGPoint(x: container.maxX - panel.frame.maxX, y: panel.frame.minY - container.minY)
    }

    private func clamped(_ frame: NSRect) -> NSRect {
        var frame = frame
        frame.origin.x = min(max(frame.minX, container.minX), container.maxX - frame.width)
        frame.origin.y = min(max(frame.minY, container.minY), container.maxY - frame.height)
        return frame
    }

    func tearDown() {
        let stream = self.stream
        self.stream = nil
        capturing = false
        let previous = captureChange
        captureChange = nil
        if let stream { Task { await previous?.value; try? await stream.stopCapture() } }
        panel.delegate = nil
        panel.close()
    }

    private func pauseCapture() { setCapturing(false) }
    private func resumeCapture() { setCapturing(true) }

    /// Starts and stops run one after another. A start issued while a stop was still in flight
    /// failed, and the panel closed itself seconds after opening (hide/show while switching tabs).
    private func setCapturing(_ on: Bool) {
        guard stream != nil else { return }
        capturing = on
        let previous = captureChange
        captureChange = Task { [weak self] in
            await previous?.value
            await self?.applyCapture()
        }
    }

    private func applyCapture() async {
        guard let stream, capturing != streamRunning else { return }
        let start = capturing
        do {
            if start { try await stream.startCapture() } else { try await stream.stopCapture() }
            streamRunning = start
        } catch {
            if start {
                NSLog("TandemTabs PiP: capture could not restart: %@", error.localizedDescription)
                onClose()
            } else {
                streamRunning = false // a stream that won't stop has stopped
            }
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

    /// Applies a zoom or pan. Gesture events arrive faster than the stream can be reconfigured,
    /// so updates are coalesced to one per run-loop turn.
    private func changeZoom(_ change: (inout MirrorZoom) -> Void) {
        var next = zoom
        change(&next)
        guard next != zoom else { return }
        zoom = next
        guard !configurationUpdatePending else { return }
        configurationUpdatePending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.configurationUpdatePending = false
            self.updateConfiguration()
        }
    }

    /// The window fills its group's content area, so the container's size is the window's size.
    private var sourceSize: CGSize { container.size }

    private func configuration() -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        let visible = zoom.sourceRect(windowSize: sourceSize)
        if zoom.isZoomed { config.sourceRect = visible }
        let sourceScale = NSScreen.screens.first { $0.frame.intersects(container) }?.backingScaleFactor ?? panel.backingScaleFactor
        let pixels = MirrorCaptureSize.pixels(panelSize: panel.frame.size, backingScale: panel.backingScaleFactor,
                                              source: visible, sourceScale: sourceScale)
        config.width = pixels.width
        config.height = pixels.height
        config.minimumFrameInterval = CMTime(value: 1, timescale: fps)
        config.queueDepth = 3
        config.showsCursor = false
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.ignoreShadowsSingleWindow = true
        return config
    }

    // NSWindowDelegate: the capture resolution follows the panel size.
    func windowDidEndLiveResize(_ notification: Notification) { resizeEnded() }

    private func resizeEnded() {
        panel.setFrame(clamped(panel.frame), display: true)
        rememberAnchor()
        updateConfiguration() // capture at the new pixel size
    }
    func windowDidChangeBackingProperties(_ notification: Notification) { updateConfiguration() }

    // MARK: Placement

    /// 36 % of the group's width (240–640 pt), with the source's aspect ratio. Big enough to read;
    /// pinch to zoom in further.
    static func initialSize(for sourceFrame: CGRect, container: NSRect) -> CGSize {
        let width = min(max(container.width * 0.36, 240), 640).rounded()
        let aspect = sourceFrame.width > 0 ? sourceFrame.height / sourceFrame.width : 0.625
        return CGSize(width: width, height: max((width * min(max(aspect, 0.3), 2)).rounded(), 112))
    }

    /// Top-left (AX) coordinates → AppKit coordinates (origin at the primary screen's bottom-left).
    static func appKitRect(_ rect: CGRect) -> NSRect {
        let primaryHeight = NSScreen.screens.first?.frame.maxY ?? 0
        return NSRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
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
        NSLog("TandemTabs PiP: capture stopped: %@", error.localizedDescription)
        Task { @MainActor [onStop] in onStop() }
    }
}

// MARK: - Panel and view

final class MirrorPanel: NSPanel {
    init(size: CGSize) {
        super.init(contentRect: NSRect(origin: .zero, size: size), styleMask: [.nonactivatingPanel, .borderless, .resizable],
                   backing: .buffered, defer: false)
        level = .floating
        // Lives with its group: shown only while the group is in use, so it never joins other Spaces.
        collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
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
    var onDragEnded: () -> Void = {}
    var onResizeEnded: () -> Void = {}
    /// Zoom by a factor around a point given as a fraction of the panel (top-left origin).
    var onZoom: (CGFloat, CGPoint) -> Void = { _, _ in }
    /// Pan by scroll deltas in points (positive reveals content to the left / above).
    var onPan: (CGFloat, CGFloat) -> Void = { _, _ in }
    var maximumSize: () -> CGSize = { CGSize(width: 10_000, height: 10_000) }
    static let minimumWidth: CGFloat = 160
    /// How close to an edge (pt) a press resizes instead of moving.
    static let edgeReach: CGFloat = 10
    private let closeButton = FirstClickButton()
    private var dragStart: NSPoint?
    private var originAtDragStart: NSPoint = .zero
    private var frameAtDragStart: NSRect = .zero
    private var resizeEdges: Edges = []
    private var dragged = false

    struct Edges: OptionSet {
        let rawValue: Int
        static let left = Edges(rawValue: 1), right = Edges(rawValue: 2), top = Edges(rawValue: 4), bottom = Edges(rawValue: 8)
    }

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
        toolTip = "Click to show the window. Pinch or ⌥-scroll to zoom, scroll to move around."
    }

    /// The pointer position as a fraction of the panel, top-left origin.
    private func anchor(for event: NSEvent) -> CGPoint {
        let point = convert(event.locationInWindow, from: nil)
        return CGPoint(x: point.x / max(bounds.width, 1), y: 1 - point.y / max(bounds.height, 1))
    }

    override func magnify(with event: NSEvent) {
        onZoom(1 + event.magnification, anchor(for: event))
    }

    override func scrollWheel(with event: NSEvent) {
        let dy = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 10
        let dx = event.hasPreciseScrollingDeltas ? event.scrollingDeltaX : event.scrollingDeltaX * 10
        if event.modifierFlags.contains(.option) {
            // ⌥-scroll zooms, for mice without a pinch gesture: scrolling up zooms in.
            onZoom(pow(1.01, dy), anchor(for: event))
        } else {
            onPan(dx, dy)
        }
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

    private func edges(at point: NSPoint) -> Edges {
        var result: Edges = []
        let reach = Self.edgeReach
        if point.x < reach { result.insert(.left) }
        if point.x > bounds.width - reach { result.insert(.right) }
        if point.y < reach { result.insert(.bottom) }
        if point.y > bounds.height - reach { result.insert(.top) }
        return result
    }

    override func resetCursorRects() {
        let reach = Self.edgeReach, w = bounds.width, h = bounds.height
        addCursorRect(NSRect(x: 0, y: reach, width: reach, height: h - 2 * reach), cursor: .resizeLeftRight)
        addCursorRect(NSRect(x: w - reach, y: reach, width: reach, height: h - 2 * reach), cursor: .resizeLeftRight)
        addCursorRect(NSRect(x: reach, y: 0, width: w - 2 * reach, height: reach), cursor: .resizeUpDown)
        addCursorRect(NSRect(x: reach, y: h - reach, width: w - 2 * reach, height: reach), cursor: .resizeUpDown)
        let corners: [(NSPoint, String)] = [
            (NSPoint(x: 0, y: 0), "bottomLeft"), (NSPoint(x: w - reach, y: 0), "bottomRight"),
            (NSPoint(x: 0, y: h - reach), "topLeft"), (NSPoint(x: w - reach, y: h - reach), "topRight"),
        ]
        for (origin, name) in corners {
            addCursorRect(NSRect(origin: origin, size: NSSize(width: reach, height: reach)), cursor: Self.cornerCursor(name))
        }
    }

    private static func cornerCursor(_ name: String) -> NSCursor {
        if #available(macOS 15.0, *) {
            let position: NSCursor.FrameResizePosition = switch name {
            case "bottomLeft": .bottomLeft
            case "bottomRight": .bottomRight
            case "topLeft": .topLeft
            default: .topRight
            }
            return .frameResize(position: position, directions: .all)
        }
        return .crosshair
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        window?.invalidateCursorRects(for: self)
    }

    override func mouseDown(with event: NSEvent) {
        dragStart = NSEvent.mouseLocation
        originAtDragStart = window?.frame.origin ?? .zero
        frameAtDragStart = window?.frame ?? .zero
        resizeEdges = edges(at: convert(event.locationInWindow, from: nil))
        dragged = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = dragStart, let window else { return }
        let now = NSEvent.mouseLocation
        let dx = now.x - start.x, dy = now.y - start.y
        if hypot(dx, dy) > 3 { dragged = true }
        guard dragged else { return }
        if resizeEdges.isEmpty {
            window.setFrameOrigin(NSPoint(x: originAtDragStart.x + dx, y: originAtDragStart.y + dy))
        } else {
            window.setFrame(resizedFrame(dx: dx, dy: dy), display: true)
        }
    }

    /// The panel resized from the grabbed edge or corner, keeping the source's aspect ratio and
    /// the opposite edges in place.
    private func resizedFrame(dx: CGFloat, dy: CGFloat) -> NSRect {
        let start = frameAtDragStart
        let aspect = start.height / max(start.width, 1)
        var width = start.width
        if resizeEdges.contains(.left) { width = start.width - dx }
        if resizeEdges.contains(.right) { width = start.width + dx }
        var heightWidth = width
        if resizeEdges.contains(.top) { heightWidth = (start.height + dy) / aspect }
        if resizeEdges.contains(.bottom) { heightWidth = (start.height - dy) / aspect }
        if resizeEdges.isDisjoint(with: [.left, .right]) {
            width = heightWidth
        } else if !resizeEdges.isDisjoint(with: [.top, .bottom]) {
            width = abs(heightWidth - start.width) > abs(width - start.width) ? heightWidth : width
        }
        let maximum = maximumSize()
        width = min(max(width, Self.minimumWidth), maximum.width, maximum.height / aspect).rounded()
        let height = (width * aspect).rounded()
        let x = resizeEdges.contains(.left) ? start.maxX - width : start.minX
        let y = resizeEdges.contains(.bottom) ? start.maxY - height : start.minY
        return NSRect(x: x, y: y, width: width, height: height)
    }

    override func mouseUp(with event: NSEvent) {
        defer { dragStart = nil; resizeEdges = [] }
        guard dragged else { onClick(); return }
        if resizeEdges.isEmpty { onDragEnded() } else { onResizeEnded() }
    }
}

/// The panel never becomes key, so its buttons must act on the first click (NSButton ignores a
/// click that only activates its window by default; the PiP close button did nothing).
final class FirstClickButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
