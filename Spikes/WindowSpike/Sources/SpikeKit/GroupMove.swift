import ApplicationServices
import Foundation
import WindowEngine

/// E7: move N windows together (what a tab-bar drag does), measuring each AX position set
/// and when the window server reports every window at its new place.
public struct GroupMoveResult: Codable, Sendable {
    public var windows: [String] = []
    public var concurrent = false
    public var steps = 0
    public var dx = 0.0
    /// One `AXPosition` set per window per step.
    public var perSet = LatencyStats([])
    public var perSetByApp: [String: LatencyStats] = [:]
    /// Wall time for all sets of one step (what one drag frame costs the engine).
    public var perStep = LatencyStats([])
    /// From step start until `CGWindowList` shows every window at its new origin.
    public var cgSettle = LatencyStats([])
    public var cgSettleTimeouts = 0
    public var errors: [String] = []
    public var restored: [String] = []
}

private final class Samples: @unchecked Sendable {
    private let lock = NSLock()
    private var byApp: [String: [Double]] = [:]
    private var all: [Double] = []
    private(set) var errors: [String] = []
    func add(_ app: String, _ value: Double) { lock.withLock { byApp[app, default: []].append(value); all.append(value) } }
    func error(_ text: String) { lock.withLock { errors.append(text) } }
    var snapshot: (all: [Double], byApp: [String: [Double]]) { lock.withLock { (all, byApp) } }
}

public func runGroupMove(_ refs: [WindowRef], steps: Int, dx: Double, delayMs: Double, concurrent: Bool,
                         log: (String) -> Void = { print($0) }) throws -> GroupMoveResult {
    try requireTrust()
    let windows = try refs.map { try window($0) }
    let entries = CGWindowList.entries(onScreenOnly: false)
    let ids = windows.map { cgWindowID(for: $0, entries: entries).0 }
    let originals = try windows.map { w -> CGRect in
        guard let f = try w.element.frame() else { throw SpikeError("\(w.app.name) has no frame") }
        return f
    }
    var result = GroupMoveResult()
    result.windows = zip(windows, originals).map { "\($0.app.name) \"\($0.title ?? "")\" \(fmt($1))" }
    result.concurrent = concurrent
    result.steps = steps
    result.dx = dx
    for line in result.windows { log("member: \(line)") }

    let samples = Samples()
    var stepTimes: [Double] = [], settle: [Double] = []
    for s in 0..<steps {
        // Triangle path: out and back, ending where it started.
        let k = s < steps / 2 ? Double(s + 1) : Double(steps - s - 1)
        let targets = originals.map { CGPoint(x: $0.minX + k * dx, y: $0.minY) }
        let start = now()
        let setOne: @Sendable (Int) -> Void = { i in
            let t = now()
            do { try windows[i].element.setPoint(targets[i], for: kAXPositionAttribute) } catch {
                samples.error("step \(s) \(windows[i].app.name): \(error)")
            }
            samples.add(windows[i].app.name, ms(since: t))
        }
        if concurrent {
            DispatchQueue.concurrentPerform(iterations: windows.count, execute: setOne)
        } else {
            for i in windows.indices { setOne(i) }
        }
        stepTimes.append(ms(since: start))
        // Window-server view of the move (what the user sees).
        var settledAt: Double?
        while ms(since: start) < 500 {
            let cg = CGWindowList.entries(onScreenOnly: false)
            let done = zip(ids, targets).allSatisfy { id, p in
                guard let id, let e = cg.first(where: { $0.windowID == id }) else { return true }
                return abs(e.bounds.minX - p.x) <= 1 && abs(e.bounds.minY - p.y) <= 1
            }
            if done { settledAt = ms(since: start); break }
            sleepMs(0.5)
        }
        if let t = settledAt { settle.append(t) } else { result.cgSettleTimeouts += 1 }
        sleepMs(delayMs)
    }
    let snap = samples.snapshot
    result.perSet = LatencyStats(snap.all)
    result.perSetByApp = snap.byApp.mapValues { LatencyStats($0) }
    result.perStep = LatencyStats(stepTimes)
    result.cgSettle = LatencyStats(settle)
    result.errors = samples.errors

    for (w, f) in zip(windows, originals) {
        try? w.element.setFrame(f)
    }
    sleepMs(200)
    for (w, f) in zip(windows, originals) {
        let back = try? w.element.frame()
        let ok = back.map { CGWindowMatcher.framesMatch($0, f) } ?? false
        result.restored.append("\(w.app.name) -> \(fmt(back))\(ok ? "" : " MISMATCH vs \(fmt(f))")")
    }

    log("\n== E7 group move (\(concurrent ? "concurrent" : "sequential"), \(windows.count) windows, \(steps) steps, dx=\(dx))")
    log("per AXPosition set: \(result.perSet)")
    for (app, stats) in result.perSetByApp.sorted(by: { $0.key < $1.key }) { log("  \(app): \(stats)") }
    log("per step (all windows): \(result.perStep)")
    log("CG shows all at new origin: \(result.cgSettle); timeouts=\(result.cgSettleTimeouts)")
    if !result.errors.isEmpty { log("errors: \(result.errors.prefix(10))") }
    result.restored.forEach { log("restored \($0)") }
    return result
}
