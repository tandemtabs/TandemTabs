import AppKit
import ApplicationServices
import Foundation
import PrivateBridge
import WindowEngine

enum SwitchMethod: String { case activate, ax, both }

struct WindowRef {
    let pid: pid_t
    let index: Int

    init(parsing text: String) throws {
        let parts = text.split(separator: ":")
        guard parts.count == 2, let pid = pid_t(parts[0]), let index = Int(parts[1]) else {
            throw SpikeError("expected pid:index, got \(text)")
        }
        self.pid = pid
        self.index = index
    }
}

/// E4 (focus switching) + E5 (occlusion with --stack).
@MainActor
func runSwitch(_ a: WindowRef, _ b: WindowRef, method: SwitchMethod, count: Int, delayMs: Double, stack: Bool) throws {
    try requireTrust()
    let wa = try window(pid: a.pid, index: a.index)
    let wb = try window(pid: b.pid, index: b.index)
    let entries = CGWindowList.entries(onScreenOnly: false)
    let (idA, srcA) = cgWindowID(for: wa, entries: entries)
    let (idB, srcB) = cgWindowID(for: wb, entries: entries)
    print("A = \(wa.app.name)[\(a.index)] \"\(wa.title ?? "")\" cg=\(idA.map(String.init) ?? "nil")(\(srcA))")
    print("B = \(wb.app.name)[\(b.index)] \"\(wb.title ?? "")\" cg=\(idB.map(String.init) ?? "nil")(\(srcB))")
    print("method=\(method.rawValue) count=\(count) delay=\(fmt(delayMs)) ms stack=\(stack)")
    print("frontmost before: \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "?")")

    let originalB = try wb.element.frame()
    if stack {
        guard let frameA = try wa.element.frame() else { throw SpikeError("A has no frame") }
        try wb.element.setFrame(frameA)
        sleepMs(200)
        print("stacked: A=\(fmt(frameA)) B=\(fmt(try? wb.element.frame()))")
    }
    defer {
        if stack, let originalB {
            do { try wb.element.setFrame(originalB) } catch { print("RESTORE of B FAILED: \(error)") }
            sleepMs(200)
            print("restored B -> \(fmt(try? wb.element.frame())) (original \(fmt(originalB)))")
        }
    }

    var latencies: [Double] = []
    var zLatencies: [Double] = []
    var focusOK = 0, zOK = 0, zChecked = 0
    var actionErrors: [String] = []
    var failures: [String] = []

    for i in 0..<count {
        let (target, other, targetID, otherID) = i % 2 == 0 ? (wb, wa, idB, idA) : (wa, wb, idA, idB)
        let start = now()
        do {
            try perform(method, on: target)
        } catch {
            actionErrors.append("#\(i) \(target.app.name): \(error)")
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
            focusOK += 1
            latencies.append(t)
        } else {
            let focus = AXWindowInspector.focusedWindow()
            failures.append("#\(i) -> \(target.app.name): focused pid=\(focus.map { String($0.pid) } ?? "nil")")
        }

        // E5: target must be above the other window in the on-screen front-to-back list.
        if stack, let targetID, let otherID {
            zChecked += 1
            var zAt: Double?
            while ms(since: start) < 1000 {
                if CGWindowList.isAbove(targetID, otherID, in: CGWindowList.entries(onScreenOnly: true)) == true {
                    zAt = ms(since: start); break
                }
                sleepMs(2)
            }
            if let z = zAt { zOK += 1; zLatencies.append(z) } else { failures.append("#\(i) z-order: \(target.app.name) not above \(other.app.name)") }
        }
        sleepMs(delayMs)
    }

    print("\n== Result (\(method.rawValue))")
    print("focus success: \(focusOK)/\(count)  latency: \(latencySummary(latencies))")
    if stack {
        print("z-order success: \(zOK)/\(zChecked)  latency: \(latencySummary(zLatencies))")
        // Any third window between or above the pair would be a visible flash/drift.
        let order = CGWindowList.entries(onScreenOnly: true).filter { $0.layer == 0 }
        if let idA, let idB,
           let ia = order.firstIndex(where: { $0.windowID == idA }), let ib = order.firstIndex(where: { $0.windowID == idB }) {
            let between = order[min(ia, ib)..<max(ia, ib)].dropFirst()
            print("final layer-0 positions: A=\(ia) B=\(ib); windows between them: \(between.count)")
        }
    }
    if !actionErrors.isEmpty { print("action errors (\(actionErrors.count)):"); actionErrors.prefix(10).forEach { print("  \($0)") } }
    if !failures.isEmpty { print("failures (\(failures.count)):"); failures.prefix(20).forEach { print("  \($0)") } }
}

@MainActor
private func perform(_ method: SwitchMethod, on target: AXWindowSnapshot) throws {
    switch method {
    case .activate:
        try activate(target.app.pid)
    case .ax:
        try axFocus(target)
    case .both:
        try axFocus(target)
        try activate(target.app.pid)
    }
}

@MainActor
private func activate(_ pid: pid_t) throws {
    guard let app = NSRunningApplication(processIdentifier: pid) else { throw SpikeError("app \(pid) gone") }
    if !app.activate(options: []) { throw SpikeError("activate(options: []) returned false") }
}

private func axFocus(_ target: AXWindowSnapshot) throws {
    let app = AXElement.application(pid: target.app.pid)
    try app.setBool(true, for: kAXFrontmostAttribute)
    try target.element.setBool(true, for: kAXMainAttribute)
    try target.element.perform(kAXRaiseAction)
}
