// MirrorSpike: ScreenCaptureKit window mirror in a floating, non-activating panel.
//
//   MirrorSpike list                                   windows ScreenCaptureKit can see
//   MirrorSpike mirror <windowID> [--fps 5] [--seconds 20] [--width 480] [--report path.json]
//
// Per second it logs frames delivered (complete / idle / other), the share of non-blank pixels and
// mean luma of the latest frame (black = capture failed or protected), and this process's CPU.
// Clicking the panel activates the source app (the production version focuses the exact window).
// Nothing is saved except the JSON report (numbers only, no pixels, no titles).
import AppKit
import AVFoundation
import CoreMedia
import ScreenCaptureKit

setvbuf(stdout, nil, _IOLBF, 0)
let args = Array(CommandLine.arguments.dropFirst())

func option(_ name: String, _ fallback: Double) -> Double {
    guard let i = args.firstIndex(of: name), i + 1 < args.count, let v = Double(args[i + 1]) else { return fallback }
    return v
}
func optionString(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    return args[i + 1]
}

func cpuSeconds() -> Double {
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    return Double(usage.ru_utime.tv_sec) + Double(usage.ru_utime.tv_usec) / 1e6
        + Double(usage.ru_stime.tv_sec) + Double(usage.ru_stime.tv_usec) / 1e6
}

func residentMB() -> Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
    }
    return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
}

// MARK: Frame statistics

final class Stats: @unchecked Sendable {
    private let lock = NSLock()
    var complete = 0, idle = 0, other = 0
    var nonBlank = 0.0, luma = 0.0
    var firstFrameAt: Double?
    func take() -> (Int, Int, Int, Double, Double) {
        lock.withLock {
            defer { complete = 0; idle = 0; other = 0 }
            return (complete, idle, other, nonBlank, luma)
        }
    }
    func record(_ body: (Stats) -> Void) { lock.withLock { body(self) } }
}

/// Samples every 8th pixel of a BGRA buffer: share of pixels that are not near-black, and mean luma.
func analyze(_ buffer: CVPixelBuffer) -> (nonBlank: Double, luma: Double) {
    CVPixelBufferLockBaseAddress(buffer, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddress(buffer) else { return (0, 0) }
    let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
    let stride = CVPixelBufferGetBytesPerRow(buffer)
    var lit = 0, total = 0, lumaSum = 0.0
    for y in Swift.stride(from: 0, to: height, by: 8) {
        let row = base.advanced(by: y * stride).assumingMemoryBound(to: UInt8.self)
        for x in Swift.stride(from: 0, to: width, by: 8) {
            let b = Double(row[x * 4]), g = Double(row[x * 4 + 1]), r = Double(row[x * 4 + 2])
            let l = 0.2126 * r + 0.7152 * g + 0.0722 * b
            lumaSum += l
            if l > 12 { lit += 1 }
            total += 1
        }
    }
    return total == 0 ? (0, 0) : (Double(lit) / Double(total), lumaSum / Double(total))
}

// MARK: Panel

final class MirrorView: NSView {
    let display = AVSampleBufferDisplayLayer()
    var onClick: () -> Void = {}
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor.black.cgColor
        display.videoGravity = .resizeAspect
        display.frame = bounds
        display.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        layer?.addSublayer(display)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func mouseUp(with event: NSEvent) { if event.clickCount == 1 { onClick() } }
    override var mouseDownCanMoveWindow: Bool { true }
}

func makePanel(size: CGSize) -> (NSPanel, MirrorView) {
    let visible = NSScreen.main?.visibleFrame ?? .zero
    let frame = NSRect(x: visible.maxX - size.width - 24, y: visible.minY + 24, width: size.width, height: size.height)
    let panel = NSPanel(contentRect: frame, styleMask: [.nonactivatingPanel, .borderless, .resizable], backing: .buffered, defer: false)
    panel.level = .floating
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
    panel.hidesOnDeactivate = false
    panel.isMovableByWindowBackground = true
    panel.hasShadow = true
    panel.backgroundColor = .clear
    panel.isOpaque = false
    panel.contentAspectRatio = size
    let view = MirrorView(frame: NSRect(origin: .zero, size: size))
    panel.contentView = view
    panel.orderFrontRegardless()
    return (panel, view)
}

// MARK: Stream

final class Output: NSObject, SCStreamOutput, SCStreamDelegate {
    let stats = Stats()
    weak var view: MirrorView?
    let started = CACurrentMediaTime()
    var analyzeEvery = 0

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sample.isValid else { return }
        let attachments = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first
        let status = (attachments?[.status] as? Int).flatMap(SCFrameStatus.init(rawValue:))
        switch status {
        case .complete:
            analyzeEvery += 1
            let measure = analyzeEvery % 5 == 1
            let result = measure ? CMSampleBufferGetImageBuffer(sample).map(analyze) : nil
            stats.record { s in
                s.complete += 1
                if s.firstFrameAt == nil { s.firstFrameAt = CACurrentMediaTime() - started }
                if let result { s.nonBlank = result.nonBlank; s.luma = result.luma }
            }
            DispatchQueue.main.async { [weak self] in self?.view?.display.enqueue(sample) }
        case .idle: stats.record { $0.idle += 1 }
        default: stats.record { $0.other += 1 }
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        print("STREAM STOPPED: \(error)")
    }
}

@MainActor
func run() async {
    let command = args.first ?? "list"
    print("screen capture preflight: \(CGPreflightScreenCaptureAccess())")
    if !CGPreflightScreenCaptureAccess() {
        let granted = CGRequestScreenCaptureAccess()
        print("requested access, granted now: \(granted). If not, allow MirrorSpike in System Settings → Privacy & Security → Screen & System Audio Recording, then run again.")
    }
    let content: SCShareableContent
    do {
        content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
    } catch {
        print("SCShareableContent failed: \(error)")
        exit(2)
    }

    if command == "ticker" {
        // A normal window whose content changes 30 times a second, opened behind the front app.
        let window = NSWindow(contentRect: NSRect(x: 200, y: 300, width: 640, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "MirrorSpike ticker"
        let label = NSTextField(labelWithString: "0")
        label.font = .monospacedDigitSystemFont(ofSize: 96, weight: .bold)
        label.frame = window.contentView!.bounds.insetBy(dx: 20, dy: 120)
        label.alignment = .center
        window.contentView!.addSubview(label)
        window.contentView!.wantsLayer = true
        window.orderBack(nil)
        print("ticker window \(window.windowNumber)")
        var n = 0
        Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { _ in
            n += 1
            label.stringValue = "\(n)"
            window.contentView!.layer?.backgroundColor = NSColor(hue: CGFloat(n % 300) / 300, saturation: 0.5, brightness: 0.8, alpha: 1).cgColor
        }
        if args.contains("--minimize") {
            try? await Task.sleep(for: .seconds(1))
            window.styleMask.insert(.miniaturizable)
            window.miniaturize(nil)
            print("minimized")
        }
        if args.contains("--hide") {
            try? await Task.sleep(for: .seconds(1))
            NSApp.hide(nil)
            print("hidden: \(NSRunningApplication.current.isHidden)")
        }
        try? await Task.sleep(for: .seconds(option("--seconds", 120)))
        exit(0)
    }

    if command == "list" {
        for w in content.windows where w.windowLayer == 0 && w.frame.width > 100 {
            let app = w.owningApplication
            print("\(w.windowID)\t\(app?.bundleIdentifier ?? "-")\tpid \(app?.processID ?? 0)\tonScreen=\(w.isOnScreen)\t\(Int(w.frame.width))x\(Int(w.frame.height))\t\(args.contains("--titles") ? (w.title ?? "") : "")")
        }
        exit(0)
    }

    guard command == "mirror", args.count >= 2, let id = UInt32(args[1]),
          let window = content.windows.first(where: { $0.windowID == id }) else {
        print("usage: MirrorSpike mirror <windowID> [--fps 5] [--seconds 20] [--width 480] [--report path.json]")
        exit(1)
    }
    let fps = option("--fps", 5), seconds = option("--seconds", 20), width = option("--width", 480)
    let aspect = window.frame.height / max(window.frame.width, 1)
    let size = CGSize(width: width, height: (width * aspect).rounded())
    let (panel, view) = makePanel(size: size)
    let pid = window.owningApplication?.processID ?? 0
    view.onClick = { NSRunningApplication(processIdentifier: pid)?.activate() }

    let scale = NSScreen.main?.backingScaleFactor ?? 2
    let config = SCStreamConfiguration()
    config.width = Int(size.width * scale)
    config.height = Int(size.height * scale)
    config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps))
    config.queueDepth = 3
    config.showsCursor = false
    config.pixelFormat = kCVPixelFormatType_32BGRA
    config.ignoreShadowsSingleWindow = true
    let filter = SCContentFilter(desktopIndependentWindow: window)
    let output = Output()
    output.view = view
    let stream = SCStream(filter: filter, configuration: config, delegate: output)
    do {
        try stream.addStreamOutput(output, type: .screen, sampleHandlerQueue: DispatchQueue(label: "mirror.frames", qos: .userInteractive))
        try await stream.startCapture()
    } catch {
        print("startCapture failed: \(error)")
        exit(3)
    }
    print("mirroring window \(id) (\(window.owningApplication?.bundleIdentifier ?? "-"), onScreen=\(window.isOnScreen)) at \(Int(fps)) fps, panel \(Int(size.width))x\(Int(size.height)) pt, \(config.width)x\(config.height) px")

    var samples: [[String: Double]] = []
    var lastCPU = cpuSeconds(), lastTime = CACurrentMediaTime()
    for second in 1...Int(seconds) {
        try? await Task.sleep(for: .seconds(1))
        let now = CACurrentMediaTime(), cpu = cpuSeconds()
        let (complete, idle, other, nonBlank, luma) = output.stats.take()
        let cpuPct = (cpu - lastCPU) / (now - lastTime) * 100
        lastCPU = cpu; lastTime = now
        let line: [String: Double] = ["t": Double(second), "complete": Double(complete), "idle": Double(idle), "other": Double(other),
                                      "nonBlank": (nonBlank * 1000).rounded() / 1000, "luma": luma.rounded(), "cpu": (cpuPct * 10).rounded() / 10, "mb": residentMB().rounded()]
        samples.append(line)
        print(String(format: "t=%2d  frames complete=%2d idle=%2d other=%d  nonBlank=%.2f luma=%3.0f  cpu=%.1f%%  mem=%.0fMB",
                     second, complete, idle, other, nonBlank, luma, cpuPct, residentMB()))
    }
    try? await stream.stopCapture()
    panel.close()

    let steady = samples.dropFirst(2)
    func mean(_ key: String) -> Double { steady.isEmpty ? 0 : steady.map { $0[key] ?? 0 }.reduce(0, +) / Double(steady.count) }
    let summary: [String: Any] = [
        "windowID": id, "bundleID": window.owningApplication?.bundleIdentifier ?? "-", "onScreen": window.isOnScreen,
        "fps": fps, "panelWidthPt": size.width, "pixels": "\(config.width)x\(config.height)",
        "firstFrameSeconds": output.stats.firstFrameAt ?? -1,
        "meanCompleteFps": mean("complete"), "meanCPU": mean("cpu"), "meanNonBlank": mean("nonBlank"), "peakMB": samples.map { $0["mb"] ?? 0 }.max() ?? 0,
        "samples": samples,
    ]
    let data = try! JSONSerialization.data(withJSONObject: summary, options: [.prettyPrinted, .sortedKeys])
    if let path = optionString("--report") { try? data.write(to: URL(fileURLWithPath: path)) }
    print("SUMMARY " + String(format: "fps=%.1f cpu=%.1f%% nonBlank=%.2f firstFrame=%.2fs peak=%.0fMB",
                              mean("complete"), mean("cpu"), mean("nonBlank"), output.stats.firstFrameAt ?? -1, summary["peakMB"] as! Double))
    exit(0)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
Task { @MainActor in await run() }
app.run()
