import AppKit
import Foundation
import PrivateBridge
import TandemCore
import WindowEngine

public struct SpikeError: Error, CustomStringConvertible {
    public let description: String
    public init(_ description: String) { self.description = description }
}

public func now() -> UInt64 { DispatchTime.now().uptimeNanoseconds }
public func ms(since start: UInt64) -> Double { Double(now() - start) / 1_000_000 }
public func sleepMs(_ value: Double) { if value > 0 { Thread.sleep(forTimeInterval: value / 1000) } }

public func fmt(_ rect: CGRect?) -> String {
    guard let r = rect else { return "nil" }
    return String(format: "(%.0f,%.0f %.0fx%.0f)", r.minX, r.minY, r.width, r.height)
}

public func fmt(_ value: Double) -> String { String(format: "%.1f", value) }

public func describe(_ caps: WindowCapabilities) -> String {
    let names: [(WindowCapabilities, String)] = [(.move, "move"), (.resize, "resize"), (.minimize, "min"),
                                                 (.raise, "raise"), (.close, "close")]
    let parts = names.filter { caps.contains($0.0) }.map(\.1)
    return parts.isEmpty ? "-" : parts.joined(separator: ",")
}

extension Result where Success == Void {
    public var errorText: String {
        switch self {
        case .success: "success"
        case .failure(let error): "\(error)"
        }
    }
}

/// Nearest-rank percentile.
public func percentile(_ values: [Double], _ p: Double) -> Double? {
    guard !values.isEmpty else { return nil }
    let sorted = values.sorted()
    let rank = Int((p / 100 * Double(sorted.count)).rounded(.up))
    return sorted[max(0, min(sorted.count - 1, rank - 1))]
}

/// p50/p95/max summary that can be written to JSON.
public struct LatencyStats: Codable, Sendable, CustomStringConvertible {
    public var n: Int
    public var p50: Double?
    public var p95: Double?
    public var max: Double?

    public init(_ values: [Double]) {
        n = values.count
        p50 = percentile(values, 50)
        p95 = percentile(values, 95)
        max = values.max()
    }

    public var description: String {
        guard let p50, let p95, let max else { return "n/a (n=\(n))" }
        return "p50 \(fmt(p50)) ms, p95 \(fmt(p95)) ms, max \(fmt(max)) ms (n=\(n))"
    }
}

public func latencySummary(_ values: [Double]) -> String { LatencyStats(values).description }

public func appInfo(pid: pid_t) throws -> AppInfo {
    guard let app = NSRunningApplication(processIdentifier: pid) else { throw SpikeError("no running app with pid \(pid)") }
    return AppInfo(pid: pid, name: app.localizedName ?? "pid \(pid)", bundleIdentifier: app.bundleIdentifier)
}

/// A window addressed as `pid:index` or `AppName:index` (index in the app's `AXWindows`,
/// as printed by `tt-spike list`). App names are matched against `localizedName`.
public struct WindowRef: Sendable, CustomStringConvertible {
    public let pid: pid_t
    public let index: Int
    public let text: String

    public init(parsing text: String) throws {
        guard let colon = text.lastIndex(of: ":"), let index = Int(text[text.index(after: colon)...]) else {
            throw SpikeError("expected pid:index or AppName:index, got \(text)")
        }
        let head = String(text[..<colon])
        if let pid = pid_t(head) {
            self.pid = pid
        } else {
            let matches = NSWorkspace.shared.runningApplications.filter { $0.localizedName == head && !$0.isTerminated }
            guard let app = matches.first else { throw SpikeError("no running app named \(head)") }
            if matches.count > 1 { throw SpikeError("\(matches.count) running apps named \(head); use pid:index") }
            self.pid = app.processIdentifier
        }
        self.index = index
        self.text = text
    }

    public var description: String { text }
}

/// Resolves the `index`-th AX window of `pid` (as listed by `tt-spike list`).
public func window(pid: pid_t, index: Int) throws -> AXWindowSnapshot {
    let snap = AXWindowInspector.snapshot(app: try appInfo(pid: pid))
    if let error = snap.error { throw SpikeError("\(snap.app.name): \(error)") }
    guard snap.windows.indices.contains(index) else {
        throw SpikeError("\(snap.app.name) has \(snap.windows.count) AX windows; index \(index) is out of range")
    }
    return snap.windows[index]
}

public func window(_ ref: WindowRef) throws -> AXWindowSnapshot { try window(pid: ref.pid, index: ref.index) }

/// CGWindowID for a window: private bridge first, then the public pid+frame matcher.
public func cgWindowID(for window: AXWindowSnapshot, entries: [CGWindowEntry]) -> (CGWindowID?, String) {
    if let id = PrivateBridge.windowID(for: window.element.raw) { return (id, "private") }
    guard let frame = try? window.element.frame() else { return (nil, "none") }
    return (CGWindowMatcher.match(pid: window.app.pid, frame: frame, in: entries).windowID, "public")
}

public func requireTrust() throws {
    guard AccessibilityPermission.isTrusted else {
        throw SpikeError("""
            not trusted for Accessibility. Grant it to the app that launched this command \
            (Terminal / iTerm / VS Code) in System Settings > Privacy & Security > Accessibility, \
            restart that app, then run `tt-spike trust` again.
            """)
    }
}

/// The owner pid of the front-most on-screen layer-0 window. Needs neither AX nor
/// Screen Recording, so it also works in an untrusted process.
public func frontmostWindowOwner() -> pid_t? {
    CGWindowList.entries(onScreenOnly: true).first { $0.layer == 0 && $0.alpha > 0 }?.ownerPID
}

/// Writes any Encodable as pretty JSON (used for the agent's result files).
public func writeJSON<T: Encodable>(_ value: T, to path: String) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(value).write(to: URL(fileURLWithPath: path), options: .atomic)
}

/// Reads `key` for every window of a FixtureApp state file (`--state-file`).
/// Returns `[title: key]` and the fixture pid, or nil if the file is missing or mid-write.
public func readFixtureKeyState(path: String) -> (pid: pid_t, keyByTitle: [String: Bool])? {
    guard let data = FileManager.default.contents(atPath: path),
          let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let pid = (object["pid"] as? NSNumber)?.int32Value,
          let windows = object["windows"] as? [[String: Any]]
    else { return nil }
    var result: [String: Bool] = [:]
    for w in windows {
        if let title = w["title"] as? String { result[title] = (w["key"] as? Bool) ?? false }
    }
    return (pid, result)
}
