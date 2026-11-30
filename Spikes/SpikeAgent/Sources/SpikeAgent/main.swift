// SpikeAgent: runs one experiment from a real LSUIElement agent app, writes JSON, quits.
//
//   SpikeAgent --out <file.json> trust
//   SpikeAgent --out <file.json> switch <win> <win> [--method ax|activate|both] [--count N] [--delay ms]
//                                       [--stack] [--fixture-state p1,p2]          (E4/E5, needs AX)
//   SpikeAgent --out <file.json> activate-only <pid> <pid> [--count N] [--delay ms] [--fixture-state p1,p2]
//                                       (E4 `activate` path verified without AX)
//   SpikeAgent --out <file.json> panel <cgWindowID> [--duration s] [--reorder-on-activate | --float-while-active]
//                                       [--reorder-on-click]   (E6, no AX needed)
//
// Launch through LaunchServices (scripts/run.sh → `open -W -n`) so TCC sees SpikeAgent itself,
// not the terminal, as the responsible process.
import AppKit
import SpikeKit
import TandemUI
import WindowEngine

func flagValue(_ args: [String], _ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    return args[i + 1]
}

func positionals(_ args: [String], valueFlags: Set<String>) -> [String] {
    var out: [String] = []
    var skip = false
    for a in args {
        if skip { skip = false; continue }
        if valueFlags.contains(a) { skip = true; continue }
        if a.hasPrefix("-") { continue }
        out.append(a)
    }
    return out
}

struct ErrorResult: Encodable {
    var host: HostInfo
    var command: String
    var error: String
}

struct TrustResult: Encodable {
    var host: HostInfo
    var bundlePath: String
}

// MARK: - E6

struct PanelSample: Encodable {
    /// Unix time (s), to line up with the stimulus log of the driver script.
    var t: Double
    var frontmostApp: String?
    var panelOnScreen: Bool
    /// Indices in the on-screen layer-0 list (0 = front-most).
    var panelIndex: Int?
    var targetIndex: Int?
    var panelAboveTarget: Bool?
    /// Layer-0 windows strictly between the panel and the target (0 = directly above).
    var windowsBetween: Int?
}

struct PanelResult: Encodable {
    var host: HostInfo
    var targetWindowID: UInt32
    var targetOwner: String
    var panelWindowID: Int
    var reorderOnActivate: Bool
    var floatWhileActive: Bool
    var events: [String] = []
    var samples: [PanelSample] = []
    var summary = ""
}

@MainActor
final class PanelExperiment {
    let targetID: CGWindowID
    let reorder: Bool
    let floatWhileActive: Bool
    let panel: TabBarPanel
    var result: PanelResult
    var timer: Timer?
    var token: NSObjectProtocol?
    var mouseMonitor: Any?
    let reorderOnClick: Bool

    init(targetID: CGWindowID, reorder: Bool, floatWhileActive: Bool, reorderOnClick: Bool) throws {
        guard let target = CGWindowList.entries(onScreenOnly: false).first(where: { $0.windowID == targetID }) else {
            throw SpikeError("window \(targetID) not in CGWindowList")
        }
        self.targetID = targetID
        self.reorder = reorder
        self.floatWhileActive = floatWhileActive
        self.reorderOnClick = reorderOnClick
        // Overlap the top of the target's content (just under its title bar), inset from the
        // sides: if ordering fails the panel is hidden behind the target, which is easy to see.
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let topLeftY = target.bounds.minY + 30
        let frame = NSRect(x: target.bounds.minX + 80, y: primaryHeight - topLeftY - TabBarGeometry.barHeight,
                           width: max(120, target.bounds.width - 160), height: TabBarGeometry.barHeight)
        panel = TabBarPanel.make(contentRect: frame)
        let content = NSView(frame: NSRect(origin: .zero, size: frame.size))
        content.wantsLayer = true
        content.layer?.backgroundColor = NSColor.systemPurple.cgColor
        content.layer?.cornerRadius = 6
        let label = NSTextField(labelWithString: "TandemTabs E6 test panel (ordered above window \(targetID))")
        label.textColor = .white
        label.frame = content.bounds.insetBy(dx: 10, dy: 8)
        content.addSubview(label)
        panel.contentView = content
        let owner = NSRunningApplication(processIdentifier: target.ownerPID)?.localizedName ?? "pid \(target.ownerPID)"
        result = PanelResult(host: HostInfo.currentOnMain(), targetWindowID: targetID, targetOwner: owner,
                             panelWindowID: 0, reorderOnActivate: reorder, floatWhileActive: floatWhileActive)
    }

    func event(_ text: String) {
        result.events.append(String(format: "%.3f ", Date().timeIntervalSince1970) + text)
    }

    func start(duration: Double, done: @escaping @MainActor () -> Void) {
        panel.order(.above, relativeTo: Int(targetID))
        result.panelWindowID = panel.windowNumber
        event("order(.above, relativeTo: \(targetID)); isVisible=\(panel.isVisible)")
        if reorder || floatWhileActive {
            token = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
            ) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.event("activated \(app?.localizedName ?? "?")")
                    let targetPID = CGWindowList.entries(onScreenOnly: false).first { $0.windowID == self.targetID }?.ownerPID
                    let targetActive = app?.processIdentifier == targetPID
                    if self.floatWhileActive {
                        // Fallback strategy: float while the target's app is active, otherwise sit
                        // at .normal directly above the target so other apps' windows cover it.
                        self.panel.level = targetActive ? .floating : .normal
                        self.panel.order(.above, relativeTo: Int(self.targetID))
                        self.event("level=\(targetActive ? "floating" : "normal") + re-ordered")
                    } else if targetActive {
                        self.reorderBurst(reason: "activation")
                    }
                }
            }
        }
        if reorderOnClick {
            // Global mouse monitors need no Accessibility grant (only key monitors do). A click on
            // the target raises it without any activation notification when its app is already active.
            mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp]) { [weak self] _ in
                MainActor.assumeIsolated { self?.reorderBurst(reason: "global mouse-up") }
            }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sample() }
        }
        Timer.scheduledTimer(withTimeInterval: duration, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.timer?.invalidate()
                if let token = self.token { NSWorkspace.shared.notificationCenter.removeObserver(token) }
                if let monitor = self.mouseMonitor { NSEvent.removeMonitor(monitor) }
                self.panel.orderOut(nil)
                self.summarize()
                done()
            }
        }
    }

    /// Re-order now and again after the triggering raise has landed in the window server.
    func reorderBurst(reason: String) {
        for delay in [0.0, 0.05, 0.15, 0.3] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                MainActor.assumeIsolated {
                    self.panel.order(.above, relativeTo: Int(self.targetID))
                    self.event("re-ordered above target (\(reason) +\(Int(delay * 1000)) ms)")
                }
            }
        }
    }

    func sample() {
        // Ordinary windows plus our panel at whatever level it is (a .floating panel is layer 3).
        let me = ProcessInfo.processInfo.processIdentifier
        let layer0 = CGWindowList.entries(onScreenOnly: true).filter { ($0.layer == 0 || $0.ownerPID == me) && $0.alpha > 0 && $0.ownerName != "Dock" }
        let p = layer0.firstIndex { $0.windowID == CGWindowID(panel.windowNumber) }
        let t = layer0.firstIndex { $0.windowID == targetID }
        var s = PanelSample(t: Date().timeIntervalSince1970,
                            frontmostApp: NSWorkspace.shared.frontmostApplication?.localizedName,
                            panelOnScreen: p != nil, panelIndex: p, targetIndex: t)
        if let p, let t {
            s.panelAboveTarget = p < t
            s.windowsBetween = p < t ? t - p - 1 : nil
        }
        result.samples.append(s)
    }

    func summarize() {
        let n = result.samples.count
        let above = result.samples.filter { $0.panelAboveTarget == true }.count
        let directly = result.samples.filter { $0.windowsBetween == 0 }.count
        result.summary = "samples=\(n) panelAboveTarget=\(above) directlyAbove=\(directly)"
    }
}

// MARK: - App

@MainActor
final class AgentDelegate: NSObject, NSApplicationDelegate {
    var panelExperiment: PanelExperiment?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let args = Array(CommandLine.arguments.dropFirst())
        let out = flagValue(args, "--out") ?? NSTemporaryDirectory() + "spikeagent-result.json"
        let pos = positionals(args, valueFlags: ["--out", "--method", "--count", "--delay", "--fixture-state", "--duration"])
        let command = pos.first ?? "trust"
        let rest = Array(pos.dropFirst())
        let fixtureStates = flagValue(args, "--fixture-state")?.split(separator: ",").map(String.init) ?? []

        func finish<T: Encodable>(_ value: T) {
            do { try writeJSON(value, to: out) } catch { NSLog("SpikeAgent: cannot write \(out): \(error)") }
            NSApp.terminate(nil)
        }

        do {
            switch command {
            case "trust":
                finish(TrustResult(host: HostInfo.currentOnMain(), bundlePath: Bundle.main.bundlePath))
            case "switch":
                guard AccessibilityPermission.isTrusted else {
                    finish(ErrorResult(host: HostInfo.currentOnMain(), command: command,
                                       error: "not trusted for Accessibility: add \(Bundle.main.bundlePath) in System Settings > Privacy & Security > Accessibility"))
                    return
                }
                guard rest.count == 2 else { throw SpikeError("switch needs two windows") }
                let method = SwitchMethod(rawValue: flagValue(args, "--method") ?? "ax") ?? .ax
                let config = SwitchConfig(
                    a: try WindowRef(parsing: rest[0]), b: try WindowRef(parsing: rest[1]), method: method,
                    count: Int(flagValue(args, "--count") ?? "100") ?? 100,
                    delayMs: Double(flagValue(args, "--delay") ?? "100") ?? 100,
                    stack: args.contains("--stack"), fixtureStateFiles: fixtureStates)
                finish(try runSwitchBenchmark(config) { NSLog("SpikeAgent: %@", $0) })
            case "activate-only":
                let pids = rest.compactMap { pid_t($0) }
                guard pids.count >= 2 else { throw SpikeError("activate-only needs two pids") }
                finish(runActivateOnly(pids: pids, count: Int(flagValue(args, "--count") ?? "20") ?? 20,
                                       delayMs: Double(flagValue(args, "--delay") ?? "200") ?? 200,
                                       fixtureStateFiles: fixtureStates) { NSLog("SpikeAgent: %@", $0) })
            case "panel":
                guard let idText = rest.first, let id = UInt32(idText) else { throw SpikeError("panel needs a CGWindowID") }
                let experiment = try PanelExperiment(targetID: id, reorder: args.contains("--reorder-on-activate"),
                                                    floatWhileActive: args.contains("--float-while-active"),
                                                    reorderOnClick: args.contains("--reorder-on-click"))
                panelExperiment = experiment
                experiment.start(duration: Double(flagValue(args, "--duration") ?? "20") ?? 20) {
                    finish(experiment.result)
                }
            default:
                throw SpikeError("unknown command \(command)")
            }
        } catch {
            finish(ErrorResult(host: HostInfo.currentOnMain(), command: command, error: "\(error)"))
        }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AgentDelegate()
app.delegate = delegate
app.run()
