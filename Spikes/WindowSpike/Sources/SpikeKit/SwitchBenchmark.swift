import AppKit
import ApplicationServices
import Foundation
import PrivateBridge
import WindowEngine

public enum SwitchMethod: String, Codable, Sendable { case activate, ax, both }

public struct SwitchConfig: Sendable {
    public var a: WindowRef
    public var b: WindowRef
    public var method: SwitchMethod
    public var count: Int
    public var delayMs: Double
    public var stack: Bool
    /// FixtureApp `--state-file` paths. When a target window belongs to one of these
    /// fixtures, the benchmark also waits for AppKit to report the window as key
    /// (`NSWindow.isKeyWindow`), the closest non-invasive proxy for "keystrokes go here".
    public var fixtureStateFiles: [String]

    public init(a: WindowRef, b: WindowRef, method: SwitchMethod, count: Int, delayMs: Double,
                stack: Bool, fixtureStateFiles: [String] = []) {
        self.a = a; self.b = b; self.method = method; self.count = count
        self.delayMs = delayMs; self.stack = stack; self.fixtureStateFiles = fixtureStateFiles
    }
}

public struct SwitchResult: Codable, Sendable {
    public var a = ""
    public var b = ""
    public var method = SwitchMethod.ax
    public var count = 0
    public var delayMs = 0.0
    public var stack = false
    public var host = HostInfo.current()
    public var frontmostBefore: String?
    public var focusOK = 0
    public var focusLatency = LatencyStats([])
    public var zChecked = 0
    public var zOK = 0
    public var zLatency = LatencyStats([])
    public var keyChecked = 0
    public var keyOK = 0
    public var keyLatency = LatencyStats([])
    public var windowsBetweenAtEnd: Int?
    public var actionErrors: [String] = []
    public var failures: [String] = []
}

/// Who ran the benchmark: matters for cooperative activation (macOS 14+).
public struct HostInfo: Codable, Sendable {
    public var pid: Int32
    public var bundleIdentifier: String?
    public var executable: String
    public var axTrusted: Bool
    public var activationPolicy: String
    public var isActive: Bool

    @MainActor public static func currentOnMain() -> HostInfo {
        var info = current()
        info.isActive = NSApplication.shared.isActive
        return info
    }

    public static func current() -> HostInfo {
        let app = NSRunningApplication.current
        let policy: String = switch app.activationPolicy {
        case .regular: "regular"
        case .accessory: "accessory"
        case .prohibited: "prohibited"
        @unknown default: "unknown"
        }
        return HostInfo(pid: ProcessInfo.processInfo.processIdentifier, bundleIdentifier: Bundle.main.bundleIdentifier,
                        executable: CommandLine.arguments.first ?? "?", axTrusted: AccessibilityPermission.isTrusted,
                        activationPolicy: policy, isActive: app.isActive)
    }
}

/// E4 (focus switching) + E5 (occlusion with `stack`).
@MainActor
public func runSwitchBenchmark(_ config: SwitchConfig, log: (String) -> Void = { print($0) }) throws -> SwitchResult {
    try requireTrust()
    let wa = try window(config.a)
    let wb = try window(config.b)
    let entries = CGWindowList.entries(onScreenOnly: false)
    let (idA, srcA) = cgWindowID(for: wa, entries: entries)
    let (idB, srcB) = cgWindowID(for: wb, entries: entries)
    var result = SwitchResult()
    result.host = HostInfo.currentOnMain()
    result.a = "\(wa.app.name)[\(config.a.index)] \"\(wa.title ?? "")\" cg=\(idA.map(String.init) ?? "nil")(\(srcA))"
    result.b = "\(wb.app.name)[\(config.b.index)] \"\(wb.title ?? "")\" cg=\(idB.map(String.init) ?? "nil")(\(srcB))"
    result.method = config.method
    result.count = config.count
    result.delayMs = config.delayMs
    result.stack = config.stack
    result.frontmostBefore = NSWorkspace.shared.frontmostApplication?.localizedName
    log("A = \(result.a)")
    log("B = \(result.b)")
    log("method=\(config.method.rawValue) count=\(config.count) delay=\(fmt(config.delayMs)) ms stack=\(config.stack)")
    log("host: \(result.host.bundleIdentifier ?? result.host.executable) policy=\(result.host.activationPolicy) active=\(result.host.isActive)")

    // Fixture key-window check: map pid -> state file.
    var stateFileByPID: [pid_t: String] = [:]
    for path in config.fixtureStateFiles {
        if let state = readFixtureKeyState(path: path) { stateFileByPID[state.pid] = path } else { log("warning: cannot read fixture state \(path)") }
    }

    let originalB = try wb.element.frame()
    if config.stack {
        guard let frameA = try wa.element.frame() else { throw SpikeError("A has no frame") }
        try wb.element.setFrame(frameA)
        sleepMs(200)
        log("stacked: A=\(fmt(frameA)) B=\(fmt(try? wb.element.frame()))")
    }
    defer {
        if config.stack, let originalB {
            do { try wb.element.setFrame(originalB) } catch { log("RESTORE of B FAILED: \(error)") }
            sleepMs(200)
            log("restored B -> \(fmt(try? wb.element.frame())) (original \(fmt(originalB)))")
        }
    }

    var latencies: [Double] = [], zLatencies: [Double] = [], keyLatencies: [Double] = []

    for i in 0..<config.count {
        let (target, other, targetID, otherID) = i % 2 == 0 ? (wb, wa, idB, idA) : (wa, wb, idA, idB)
        let start = now()
        do {
            try perform(config.method, on: target)
        } catch {
            result.actionErrors.append("#\(i) \(target.app.name): \(error)")
        }

        // Poll AX focus: system-wide focused app pid and its focused window must match.
        var focusedAt: Double?
        while ms(since: start) < 1000 {
            if let focus = AXWindowInspector.focusedWindow(), focus.pid == target.app.pid, let fw = focus.window {
                let same = fw == target.element
                    || (targetID != nil && PrivateBridge.windowID(for: fw.raw) == targetID)
                if same { focusedAt = ms(since: start); break }
            }
            sleepMs(1)
        }
        if let t = focusedAt {
            result.focusOK += 1
            latencies.append(t)
        } else {
            let focus = AXWindowInspector.focusedWindow()
            result.failures.append("#\(i) -> \(target.app.name): focused pid=\(focus.map { String($0.pid) } ?? "nil")")
        }

        // Keystroke proxy: the target fixture reports the target window as key.
        if let path = stateFileByPID[target.app.pid], let title = target.title {
            result.keyChecked += 1
            var keyAt: Double?
            while ms(since: start) < 1000 {
                if let state = readFixtureKeyState(path: path), state.keyByTitle[title] == true { keyAt = ms(since: start); break }
                sleepMs(2)
            }
            if let k = keyAt { result.keyOK += 1; keyLatencies.append(k) } else { result.failures.append("#\(i) key: \(title) not key") }
        }

        // E5: target must be above the other window in the on-screen front-to-back list.
        if config.stack, let targetID, let otherID {
            result.zChecked += 1
            var zAt: Double?
            while ms(since: start) < 1000 {
                if CGWindowList.isAbove(targetID, otherID, in: CGWindowList.entries(onScreenOnly: true)) == true {
                    zAt = ms(since: start); break
                }
                sleepMs(2)
            }
            if let z = zAt { result.zOK += 1; zLatencies.append(z) } else { result.failures.append("#\(i) z-order: \(target.app.name) not above \(other.app.name)") }
        }
        sleepMs(config.delayMs)
    }
    result.focusLatency = LatencyStats(latencies)
    result.zLatency = LatencyStats(zLatencies)
    result.keyLatency = LatencyStats(keyLatencies)

    log("\n== Result (\(config.method.rawValue))")
    log("focus success: \(result.focusOK)/\(config.count)  latency: \(result.focusLatency)")
    if result.keyChecked > 0 { log("key-window success: \(result.keyOK)/\(result.keyChecked)  latency: \(result.keyLatency)") }
    if config.stack {
        log("z-order success: \(result.zOK)/\(result.zChecked)  latency: \(result.zLatency)")
        // Any third window between or above the pair would be a visible flash/drift.
        let order = CGWindowList.entries(onScreenOnly: true).filter { $0.layer == 0 }
        if let idA, let idB,
           let ia = order.firstIndex(where: { $0.windowID == idA }), let ib = order.firstIndex(where: { $0.windowID == idB }) {
            let between = order[min(ia, ib)..<max(ia, ib)].dropFirst()
            result.windowsBetweenAtEnd = between.count
            log("final layer-0 positions: A=\(ia) B=\(ib); windows between them: \(between.count)")
        }
    }
    if !result.actionErrors.isEmpty { log("action errors (\(result.actionErrors.count)):"); result.actionErrors.prefix(10).forEach { log("  \($0)") } }
    if !result.failures.isEmpty { log("failures (\(result.failures.count)):"); result.failures.prefix(20).forEach { log("  \($0)") } }
    return result
}

@MainActor
private func perform(_ method: SwitchMethod, on target: AXWindowSnapshot) throws {
    switch method {
    case .activate:
        try activate(target.app.pid)
    case .ax:
        try axFocus(target.element, pid: target.app.pid)
    case .both:
        try axFocus(target.element, pid: target.app.pid)
        try activate(target.app.pid)
    }
}

@MainActor
public func activate(_ pid: pid_t) throws {
    guard let app = NSRunningApplication(processIdentifier: pid) else { throw SpikeError("app \(pid) gone") }
    if !app.activate(options: []) { throw SpikeError("activate(options: []) returned false") }
}

/// The ADR-0007 focus path: `AXFrontmost` on the app, `AXMain` on the window, then `AXRaise`.
public func axFocus(_ element: AXElement, pid: pid_t) throws {
    let app = AXElement.application(pid: pid)
    try app.setBool(true, for: kAXFrontmostAttribute)
    try element.setBool(true, for: kAXMainAttribute)
    try element.perform(kAXRaiseAction)
}

// MARK: - Untrusted variant

public struct ActivateOnlyResult: Codable, Sendable {
    public var host = HostInfo.current()
    public var pids: [Int32] = []
    public var count = 0
    public var activateReturnedTrue = 0
    /// Front-most on-screen window belongs to the target pid (CGWindowList; no AX needed).
    public var frontOK = 0
    public var frontLatency = LatencyStats([])
    public var keyChecked = 0
    public var keyOK = 0
    public var keyLatency = LatencyStats([])
    public var failures: [String] = []
}

/// `NSRunningApplication.activate` between two apps, verified without AX: the front-most
/// window owner (CGWindowList) and, for FixtureApp targets, the fixture's own key-window state.
/// This is the part of E4 an untrusted background agent can still measure.
@MainActor
public func runActivateOnly(pids: [pid_t], count: Int, delayMs: Double, fixtureStateFiles: [String],
                            log: (String) -> Void = { print($0) }) -> ActivateOnlyResult {
    var result = ActivateOnlyResult()
    result.host = HostInfo.currentOnMain()
    result.pids = pids
    result.count = count
    var stateFileByPID: [pid_t: String] = [:]
    for path in fixtureStateFiles { if let s = readFixtureKeyState(path: path) { stateFileByPID[s.pid] = path } }
    var front: [Double] = [], key: [Double] = []
    for i in 0..<count {
        let pid = pids[i % pids.count]
        let start = now()
        if NSRunningApplication(processIdentifier: pid)?.activate(options: []) == true { result.activateReturnedTrue += 1 }
        var frontAt: Double?
        while ms(since: start) < 1000 {
            if frontmostWindowOwner() == pid { frontAt = ms(since: start); break }
            sleepMs(2)
        }
        if let t = frontAt { result.frontOK += 1; front.append(t) } else {
            result.failures.append("#\(i) front window owner=\(frontmostWindowOwner().map(String.init) ?? "nil"), wanted \(pid)")
        }
        if let path = stateFileByPID[pid] {
            result.keyChecked += 1
            var keyAt: Double?
            while ms(since: start) < 1000 {
                if let s = readFixtureKeyState(path: path), s.keyByTitle.values.contains(true) { keyAt = ms(since: start); break }
                sleepMs(2)
            }
            if let k = keyAt { result.keyOK += 1; key.append(k) } else { result.failures.append("#\(i) no key window in fixture \(pid)") }
        }
        sleepMs(delayMs)
    }
    result.frontLatency = LatencyStats(front)
    result.keyLatency = LatencyStats(key)
    log("activate-only: returned true \(result.activateReturnedTrue)/\(count); front window \(result.frontOK)/\(count) \(result.frontLatency); key \(result.keyOK)/\(result.keyChecked) \(result.keyLatency)")
    return result
}
