import AppKit
import Foundation
import PrivateBridge
import TandemCore
import WindowEngine

struct SpikeError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

func now() -> UInt64 { DispatchTime.now().uptimeNanoseconds }
func ms(since start: UInt64) -> Double { Double(now() - start) / 1_000_000 }
func sleepMs(_ value: Double) { if value > 0 { Thread.sleep(forTimeInterval: value / 1000) } }

func fmt(_ rect: CGRect?) -> String {
    guard let r = rect else { return "nil" }
    return String(format: "(%.0f,%.0f %.0fx%.0f)", r.minX, r.minY, r.width, r.height)
}

func fmt(_ value: Double) -> String { String(format: "%.1f", value) }

func describe(_ caps: WindowCapabilities) -> String {
    let names: [(WindowCapabilities, String)] = [(.move, "move"), (.resize, "resize"), (.minimize, "min"),
                                                 (.raise, "raise"), (.close, "close")]
    let parts = names.filter { caps.contains($0.0) }.map(\.1)
    return parts.isEmpty ? "-" : parts.joined(separator: ",")
}

extension Result where Success == Void {
    var errorText: String {
        switch self {
        case .success: "success"
        case .failure(let error): "\(error)"
        }
    }
}

/// Nearest-rank percentile.
func percentile(_ values: [Double], _ p: Double) -> Double? {
    guard !values.isEmpty else { return nil }
    let sorted = values.sorted()
    let rank = Int((p / 100 * Double(sorted.count)).rounded(.up))
    return sorted[max(0, min(sorted.count - 1, rank - 1))]
}

func latencySummary(_ values: [Double]) -> String {
    guard let p50 = percentile(values, 50), let p95 = percentile(values, 95), let max = values.max() else {
        return "n/a"
    }
    return "p50 \(fmt(p50)) ms, p95 \(fmt(p95)) ms, max \(fmt(max)) ms (n=\(values.count))"
}

func appInfo(pid: pid_t) throws -> AppInfo {
    guard let app = NSRunningApplication(processIdentifier: pid) else { throw SpikeError("no running app with pid \(pid)") }
    return AppInfo(pid: pid, name: app.localizedName ?? "pid \(pid)", bundleIdentifier: app.bundleIdentifier)
}

/// Resolves the `index`-th AX window of `pid` (as listed by `tt-spike list`).
func window(pid: pid_t, index: Int) throws -> AXWindowSnapshot {
    let snap = AXWindowInspector.snapshot(app: try appInfo(pid: pid))
    if let error = snap.error { throw SpikeError("\(snap.app.name): \(error)") }
    guard snap.windows.indices.contains(index) else {
        throw SpikeError("\(snap.app.name) has \(snap.windows.count) AX windows; index \(index) is out of range")
    }
    return snap.windows[index]
}

/// CGWindowID for a window: private bridge first, then the public pid+frame matcher.
func cgWindowID(for window: AXWindowSnapshot, entries: [CGWindowEntry]) -> (CGWindowID?, String) {
    if let id = PrivateBridge.windowID(for: window.element.raw) { return (id, "private") }
    guard let frame = try? window.element.frame() else { return (nil, "none") }
    return (CGWindowMatcher.match(pid: window.app.pid, frame: frame, in: entries).windowID, "public")
}

func requireTrust() throws {
    guard AccessibilityPermission.isTrusted else {
        throw SpikeError("""
            not trusted for Accessibility. Grant it to the app that launched this command \
            (Terminal / iTerm / VS Code) in System Settings > Privacy & Security > Accessibility, \
            restart that app, then run `tt-spike trust` again.
            """)
    }
}
