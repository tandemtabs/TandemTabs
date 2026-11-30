import ApplicationServices
import Foundation
import WindowEngine

/// E8: observer-driven follow. One `AXObserver` per app, `kAXMovedNotification` on every
/// member window, run on a dedicated run-loop thread (never the main thread). When a member
/// moves, every other member is moved by the same delta. Moves we caused come back as
/// notifications ("echoes"); with suppression on, a follower notification whose position
/// matches what we just set is dropped instead of being treated as a user move.
public struct FollowResult: Codable, Sendable {
    public var members: [String] = []
    public var suppressEchoes = true
    public var drives = 0
    public var driveIntervalMs = 0.0
    /// Driver set leader position → leader `kAXMovedNotification` with that position arrives.
    public var notificationLatency = LatencyStats([])
    /// Drives for which no notification with the exact driven position arrived (coalesced).
    public var drivesWithoutMatchingNotification = 0
    /// Notification → all follower sets returned.
    public var followCost = LatencyStats([])
    /// Driver set leader position → all followers' sets returned.
    public var endToEnd = LatencyStats([])
    public var notificationsTotal = 0
    public var leaderNotifications = 0
    public var followerNotifications = 0
    public var echoesSuppressed = 0
    /// Follower notifications treated as a new user move that actually moved the group
    /// (|delta| > 0.5 pt). With suppression on these indicate oscillation.
    public var spuriousGroupMoves = 0
    public var finalOffsetsOK = true
    public var finalOffsets: [String] = []
    public var errors: [String] = []
    public var restored: [String] = []
}

final class FollowState: @unchecked Sendable {
    let lock = NSLock()
    let members: [AXElement]
    let names: [String]
    let suppress: Bool
    var positions: [CGPoint]
    var expected: [Int: (point: CGPoint, at: UInt64)] = [:]
    var pendingDrive: (point: CGPoint, at: UInt64)?
    var latencies: [Double] = []
    var followCost: [Double] = []
    var endToEnd: [Double] = []
    var total = 0, leaderN = 0, followerN = 0, echoes = 0, spurious = 0
    var errors: [String] = []
    var observers: [AXObserver] = []
    var stop = false
    var log: (@Sendable (String) -> Void)?

    init(members: [AXElement], names: [String], positions: [CGPoint], suppress: Bool) {
        self.members = members; self.names = names; self.positions = positions; self.suppress = suppress
    }

    func index(of element: AXUIElement) -> Int? { members.firstIndex { CFEqual($0.raw, element) } }

    /// Called on the observer thread.
    func handleMoved(_ element: AXUIElement) {
        let receivedAt = now()
        guard let i = index(of: element) else { return }
        guard let pos = try? AXElement(element).point(kAXPositionAttribute) else {
            lock.withLock { errors.append("read position of \(names[i]) failed") }
            return
        }
        var targets: [(Int, CGPoint)] = []
        var driveStart: UInt64?
        lock.lock()
        total += 1
        if i == 0 { leaderN += 1 } else { followerN += 1 }
        if i == 0, let drive = pendingDrive, abs(drive.point.x - pos.x) <= 0.5, abs(drive.point.y - pos.y) <= 0.5 {
            latencies.append(Double(receivedAt - drive.at) / 1_000_000)
            driveStart = drive.at
            pendingDrive = nil
        }
        if suppress, let exp = expected[i], abs(exp.point.x - pos.x) <= 1, abs(exp.point.y - pos.y) <= 1 {
            echoes += 1
            expected[i] = nil
            lock.unlock()
            return
        }
        let delta = CGPoint(x: pos.x - positions[i].x, y: pos.y - positions[i].y)
        positions[i] = pos
        if abs(delta.x) > 0.5 || abs(delta.y) > 0.5 {
            if i != 0 { spurious += 1 }
            for j in members.indices where j != i {
                positions[j] = CGPoint(x: positions[j].x + delta.x, y: positions[j].y + delta.y)
                expected[j] = (positions[j], now())
                targets.append((j, positions[j]))
            }
        }
        lock.unlock()

        guard !targets.isEmpty else { return }
        for (j, p) in targets {
            do { try members[j].setPoint(p, for: kAXPositionAttribute) } catch {
                lock.withLock { errors.append("set \(names[j]): \(error)") }
            }
        }
        lock.withLock {
            followCost.append(ms(since: receivedAt))
            if let driveStart { endToEnd.append(Double(now() - driveStart) / 1_000_000) }
        }
    }
}

private let movedCallback: AXObserverCallback = { _, element, _, refcon in
    guard let refcon else { return }
    Unmanaged<FollowState>.fromOpaque(refcon).takeUnretainedValue().handleMoved(element)
}

/// Starts the observer thread; returns once notifications are registered.
func startObserverThread(_ state: FollowState) throws {
    let ready = DispatchSemaphore(value: 0)
    let failure = LockedBox<String?>(nil)
    let thread = Thread {
        let runLoop = CFRunLoopGetCurrent()
        let refcon = Unmanaged.passUnretained(state).toOpaque()
        var byPID: [pid_t: AXObserver] = [:]
        for member in state.members {
            guard let pid = try? member.pid() else { failure.value = "no pid"; break }
            if byPID[pid] == nil {
                var observer: AXObserver?
                let err = AXObserverCreate(pid, movedCallback, &observer)
                guard err == .success, let observer else { failure.value = "AXObserverCreate(\(pid)) = \(err.rawValue)"; break }
                CFRunLoopAddSource(runLoop, AXObserverGetRunLoopSource(observer), .defaultMode)
                byPID[pid] = observer
            }
            let err = AXObserverAddNotification(byPID[pid]!, member.raw, kAXMovedNotification as CFString, refcon)
            if err != .success { failure.value = "AXObserverAddNotification = \(AXFailure.name(for: err.rawValue)) (\(err.rawValue))" }
        }
        state.lock.withLock { state.observers = Array(byPID.values) }
        ready.signal()
        while !(state.lock.withLock { state.stop }) {
            CFRunLoopRunInMode(.defaultMode, 0.05, false)
        }
        for observer in byPID.values {
            CFRunLoopRemoveSource(runLoop, AXObserverGetRunLoopSource(observer), .defaultMode)
        }
    }
    thread.name = "tt-spike.ax-observer"
    thread.start()
    ready.wait()
    if let message = failure.value { throw SpikeError(message) }
}

final class LockedBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var _value: T
    init(_ value: T) { _value = value }
    var value: T {
        get { lock.withLock { _value } }
        set { lock.withLock { _value = newValue } }
    }
}

/// - Parameters:
///   - drives: number of programmatic leader moves (simulated drag frames). 0 = manual only.
///   - manualSeconds: extra time to keep following while a human drags any member.
public func runFollow(_ refs: [WindowRef], drives: Int, intervalMs: Double, dx: Double, suppress: Bool,
                      manualSeconds: Double, log: (String) -> Void = { print($0) }) throws -> FollowResult {
    try requireTrust()
    let windows = try refs.map { try window($0) }
    let originals = try windows.map { w -> CGRect in
        guard let f = try w.element.frame() else { throw SpikeError("\(w.app.name) has no frame") }
        return f
    }
    for w in windows { try? w.element.setMessagingTimeout(0.25) }
    let state = FollowState(members: windows.map(\.element), names: windows.map { "\($0.app.name)[\($0.index)]" },
                            positions: originals.map(\.origin), suppress: suppress)
    var result = FollowResult()
    result.members = zip(windows, originals).map { "\($0.app.name) \"\($0.title ?? "")\" \(fmt($1))" }
    result.suppressEchoes = suppress
    result.drives = drives
    result.driveIntervalMs = intervalMs
    result.members.forEach { log("member: \($0)") }
    try startObserverThread(state)
    defer { state.lock.withLock { state.stop = true } }

    // Drive the leader like a drag: out by dx per frame, then back.
    var unmatched = 0
    for s in 0..<drives {
        let k = s < drives / 2 ? Double(s + 1) : Double(drives - s - 1)
        let p = CGPoint(x: originals[0].minX + k * dx, y: originals[0].minY)
        state.lock.withLock {
            if state.pendingDrive != nil { unmatched += 1 }
            state.pendingDrive = (p, now())
        }
        do { try windows[0].element.setPoint(p, for: kAXPositionAttribute) } catch { result.errors.append("drive \(s): \(error)") }
        sleepMs(intervalMs)
    }
    if manualSeconds > 0 {
        log("manual: drag any member's title bar for \(fmt(manualSeconds)) s …")
        sleepMs(manualSeconds * 1000)
    }
    sleepMs(500)  // let trailing notifications arrive
    state.lock.withLock {
        if state.pendingDrive != nil { unmatched += 1 }
        state.stop = true
        result.notificationLatency = LatencyStats(state.latencies)
        result.followCost = LatencyStats(state.followCost)
        result.endToEnd = LatencyStats(state.endToEnd)
        result.notificationsTotal = state.total
        result.leaderNotifications = state.leaderN
        result.followerNotifications = state.followerN
        result.echoesSuppressed = state.echoes
        result.spuriousGroupMoves = state.spurious
        result.errors += state.errors
    }
    result.drivesWithoutMatchingNotification = unmatched
    sleepMs(100)

    // Did the group keep its shape? Offsets relative to the leader must be unchanged.
    let finals = windows.map { try? $0.element.frame() }
    if let leader = finals[0] {
        for i in 1..<windows.count {
            let want = CGPoint(x: originals[i].minX - originals[0].minX, y: originals[i].minY - originals[0].minY)
            guard let f = finals[i] else { continue }
            let got = CGPoint(x: f.minX - leader.minX, y: f.minY - leader.minY)
            let ok = abs(want.x - got.x) <= 1 && abs(want.y - got.y) <= 1
            if !ok { result.finalOffsetsOK = false }
            result.finalOffsets.append("\(state.names[i]): want \(want) got \(got)\(ok ? "" : " DRIFT")")
        }
    }
    for (w, f) in zip(windows, originals) { try? w.element.setFrame(f) }
    sleepMs(200)
    for (w, f) in zip(windows, originals) {
        let back = try? w.element.frame()
        result.restored.append("\(w.app.name) -> \(fmt(back))\(back.map { CGWindowMatcher.framesMatch($0, f) } == true ? "" : " MISMATCH vs \(fmt(f))")")
    }

    log("\n== E8 follow (suppress=\(suppress), drives=\(drives) every \(fmt(intervalMs)) ms)")
    log("notification latency (set → kAXMoved): \(result.notificationLatency)")
    log("drives without a matching notification (coalesced): \(unmatched)")
    log("follow cost (notification → follower sets done): \(result.followCost)")
    log("end-to-end (leader set → followers set): \(result.endToEnd)")
    log("notifications: total \(result.notificationsTotal), leader \(result.leaderNotifications), follower \(result.followerNotifications); echoes suppressed \(result.echoesSuppressed); spurious group moves \(result.spuriousGroupMoves)")
    result.finalOffsets.forEach { log("offset \($0)") }
    if !result.errors.isEmpty { log("errors: \(result.errors.prefix(10))") }
    result.restored.forEach { log("restored \($0)") }
    return result
}
