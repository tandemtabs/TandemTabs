import AppKit
import ApplicationServices
import Foundation
import PrivateBridge
import WindowEngine

// MARK: - Generic helpers

public func children(_ element: AXElement) -> [AXElement] { (try? element.elements(kAXChildrenAttribute)) ?? [] }
public func role(_ element: AXElement) -> String? { try? element.string(kAXRoleAttribute) }
public func title(_ element: AXElement) -> String? { try? element.string(kAXTitleAttribute) }

/// Presses `top > item` in an app's menu bar (e.g. "Shell" > "New Tab"). Matching is by
/// exact title, falling back to a prefix match (menu titles can carry ellipses or profile names).
public func pressMenu(pid: pid_t, path: [String]) throws {
    try requireTrust()
    let app = AXElement.application(pid: pid)
    try app.setMessagingTimeout(1)
    guard var current = try app.element(kAXMenuBarAttribute) else { throw SpikeError("no menu bar") }
    for (depth, name) in path.enumerated() {
        var items = children(current)
        // A menu bar item's or menu item's submenu is its single AXMenu child.
        if depth > 0, items.count == 1, role(items[0]) == kAXMenuRole { items = children(items[0]) }
        guard let next = items.first(where: { title($0) == name }) ?? items.first(where: { title($0)?.hasPrefix(name) == true }) else {
            throw SpikeError("menu item \"\(name)\" not found; have: \(items.compactMap(title).filter { !$0.isEmpty })")
        }
        current = next
    }
    try current.perform(kAXPressAction)
}

/// Posts a left click at a global (top-left origin) point, but only if the front-most
/// on-screen window under the point belongs to `pid`. Keeps clicks off the user's windows.
public func safeClick(pid: pid_t, at point: CGPoint) throws {
    try requireTrust()
    // The Dock owns transparent layer-0 overlay windows; they do not receive clicks.
    let under = CGWindowList.entries(onScreenOnly: true).first {
        $0.layer == 0 && $0.alpha > 0 && $0.ownerName != "Dock" && $0.bounds.contains(point)
    }
    guard let under, under.ownerPID == pid else {
        throw SpikeError("refusing to click: window under \(point) belongs to pid \(under.map { String($0.ownerPID) } ?? "none"), not \(pid)")
    }
    let source = CGEventSource(stateID: .hidSystemState)
    for type in [CGEventType.leftMouseDown, .leftMouseUp] {
        CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
        sleepMs(30)
    }
}

// MARK: - E9 native tabs

/// Finds the first `AXTabGroup` under a window (breadth-first, a few levels deep).
public func tabGroup(in windowElement: AXElement) -> AXElement? {
    var level = [windowElement]
    for _ in 0..<4 {
        var next: [AXElement] = []
        for e in level {
            for c in children(e) {
                if role(c) == kAXTabGroupRole { return c }
                next.append(c)
            }
        }
        level = next
    }
    return nil
}

public func tabButtons(in group: AXElement) -> [AXElement] {
    children(group).filter { role($0) == kAXRadioButtonRole }
}

public func describeTabs(of windowElement: AXElement) -> String {
    guard let group = tabGroup(in: windowElement) else { return "no AXTabGroup" }
    let tabs = tabButtons(in: group).map { tab -> String in
        let selected = (try? tab.value(kAXValueAttribute)).flatMap { ($0 as? NSNumber)?.boolValue } ?? false
        return "\(selected ? "*" : "")\"\(title(tab) ?? "?")\""
    }
    return "AXTabGroup tabs=[\(tabs.joined(separator: ", "))]"
}

public func dumpAppWindows(pid: pid_t, log: (String) -> Void) {
    guard let info = try? appInfo(pid: pid) else { log("no app \(pid)"); return }
    let snap = AXWindowInspector.snapshot(app: info)
    let onScreen = Set(CGWindowList.entries(onScreenOnly: true).map(\.windowID))
    let all = CGWindowList.entries(onScreenOnly: false).filter { $0.ownerPID == pid && $0.layer == 0 }
    log("  AXWindows=\(snap.windows.count)  CG layer-0 windows for pid=\(all.count) (on-screen \(all.filter { onScreen.contains($0.windowID) }.count))")
    for w in snap.windows where w.isStandardWindow {
        log("  [\(w.index)] \"\(w.title ?? "nil")\" cg=\(w.cgWindowID.map(String.init) ?? "nil") \(w.cgWindowID.map { onScreen.contains($0) ? "on" : "off" } ?? "?") \(fmt(w.frame)) main=\(w.isMain) hash=\(CFHash(w.element.raw)) \(describeTabs(of: w.element))")
    }
}

/// Selects each native tab of a window in turn and reports how the AX window, its title
/// and its identity (AX element, CGWindowID) change.
public func runTabsProbe(_ ref: WindowRef, settleMs: Double = 400, log: (String) -> Void = { print($0) }) throws {
    try requireTrust()
    let w = try window(ref)
    let original = w.element
    let originalID = PrivateBridge.windowID(for: original.raw)
    guard let group = tabGroup(in: original) else { throw SpikeError("\(w.app.name)[\(ref.index)] has no AXTabGroup (no native tabs?)") }
    let count = tabButtons(in: group).count
    log("window \(w.app.name)[\(ref.index)] \"\(w.title ?? "")\" cg=\(originalID.map(String.init) ?? "nil") tabs=\(count)")
    dumpAppWindows(pid: ref.pid, log: log)
    for i in 0..<count {
        // Re-read the tab group each time: it may belong to a different window after a switch.
        guard let currentWindow = try? AXElement.application(pid: ref.pid).element(kAXFocusedWindowAttribute) ?? original,
              let g = tabGroup(in: currentWindow) ?? tabGroup(in: original)
        else { log("tab group gone"); break }
        let buttons = tabButtons(in: g)
        guard buttons.indices.contains(i) else { break }
        let label = title(buttons[i]) ?? "?"
        do { try buttons[i].perform(kAXPressAction) } catch { log("press tab \(i) failed: \(error)") }
        sleepMs(settleMs)
        let focused = try? AXElement.application(pid: ref.pid).element(kAXFocusedWindowAttribute)
        let focusedID = focused.flatMap { PrivateBridge.windowID(for: $0.raw) }
        let originalTitle = Result { try original.string(kAXTitleAttribute) }
        let originalFrame = try? original.frame()
        log("\n-- selected tab \(i) \"\(label)\"")
        log("  original element: title=\(String(describing: try? originalTitle.get())) error=\(originalTitle.failureText) frame=\(fmt(originalFrame)) cg(now)=\(PrivateBridge.windowID(for: original.raw).map(String.init) ?? "nil")")
        log("  focused window: \"\(focused.flatMap(title) ?? "nil")\" cg=\(focusedID.map(String.init) ?? "nil") sameElementAsOriginal=\(focused.map { $0 == original } ?? false)")
        dumpAppWindows(pid: ref.pid, log: log)
    }
}

extension Result {
    var failureText: String {
        if case .failure(let e) = self { return "\(e)" }
        return "none"
    }
}

// MARK: - E11 messaging timeout

public struct TimeoutProbeResult: Codable, Sendable {
    public var timeoutSeconds: Float = 0
    public var calls: [String] = []
    public var durations = LatencyStats([])
}

/// Reads `AXWindows` (app element) and `AXTitle` (first window) `calls` times with the given
/// messaging timeout, logging duration and error for each. Run while the app is hung.
public func runTimeoutProbe(pid: pid_t, timeout: Float, calls: Int, log: (String) -> Void = { print($0) }) throws -> TimeoutProbeResult {
    try requireTrust()
    var result = TimeoutProbeResult()
    result.timeoutSeconds = timeout
    var durations: [Double] = []
    for i in 0..<calls {
        let a = AXElement.application(pid: pid)
        if timeout > 0 { try a.setMessagingTimeout(timeout) }
        let t = now()
        let r = Result { () throws -> Int in try a.elements(kAXWindowsAttribute).count }
        let d = ms(since: t)
        durations.append(d)
        let line: String
        switch r {
        case .success(let n): line = "#\(i) AXWindows ok n=\(n) in \(fmt(d)) ms"
        case .failure(let e): line = "#\(i) AXWindows \(e) in \(fmt(d)) ms"
        }
        result.calls.append(line)
        log(line)
    }
    result.durations = LatencyStats(durations)
    log("durations: \(result.durations)")
    return result
}
