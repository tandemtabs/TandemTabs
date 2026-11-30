import AppKit
import ApplicationServices
import Foundation
import PrivateBridge
import SpikeKit
import WindowEngine

let usage = """
    tt-spike: TandemTabs M1 window spike (PROJECT_PLAN §9)

      trust [--prompt]                     AX trust state (prompt asks macOS to show the grant dialog)
      list                                 E1/E2: AX windows of regular apps + private/public CGWindowID agreement
      frame <pid> <idx> <x> <y> <w> <h> [--eui-off] [--restore]
                                           E3/E10: requested vs actual frame and timing
      switch <win> <win> [--method activate|ax|both] [--count N] [--delay ms] [--stack] [--fixture-state path,...]
                                           E4/E5: alternate focus, measure AX focus latency (+ z-order with --stack,
                                           + FixtureApp key-window check with --fixture-state)
      eui <pid> [on|off]                   E10 helper: read/force AXEnhancedUserInterface on an app
      group-move <win> <win> <win> [--steps N] [--dx pt] [--delay ms] [--concurrent]
                                           E7: move windows together, per-set cost and window-server settle time
      follow <leader> <win>... [--drives N] [--interval ms] [--dx pt] [--no-suppress] [--manual s]
                                           E8: AXObserver kAXMoved follow with echo suppression
      tabs <win>                           E9: select each native tab and report AX window/title/identity
      menu <pid> <menu> <item>             press a menu item (e.g. Shell "New Tab")
      timeout <pid> [--timeout s] [--calls N]
                                           E11: AX call duration/error against a (hung) app
      windows <pid>                        dump one app's AX windows, CG ids, on-screen state, native tabs
      focus <win>                          AX focus path (AXFrontmost + AXMain + AXRaise)
      click <pid> <x> <y>                  click at a point, only if the window under it belongs to pid
      minimize <win> on|off                set AXMinimized
      hide <pid> on|off                    NSRunningApplication.hide()/unhide()
      close <win>                          press the window's close button

    <win> is pid:index or AppName:index (index in `list`).
    """

func flagValue(_ args: [String], _ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    return args[i + 1]
}

/// Positional arguments: everything that is not a flag or a flag's value.
func positionals(_ args: [String], valueFlags: Set<String>) -> [String] {
    var out: [String] = []
    var skip = false
    for a in args {
        if skip { skip = false; continue }
        if valueFlags.contains(a) { skip = true; continue }
        if a.hasPrefix("--") { continue }
        out.append(a)
    }
    return out
}

@MainActor
func run(_ args: [String]) throws {
    guard let command = args.first else { print(usage); return }
    let rest = Array(args.dropFirst())
    switch command {
    case "trust":
        let trusted = rest.contains("--prompt") ? AccessibilityPermission.request(prompt: true) : AccessibilityPermission.isTrusted
        print("AX trusted: \(trusted)")
        print("PrivateBridge: symbol=\(PrivateBridge.isSymbolLoaded) disabled=\(PrivateBridge.isDisabledByUser)")
        if !trusted {
            print("Grant Accessibility to the host app (Terminal/iTerm/VS Code) in System Settings > Privacy & Security > Accessibility, then restart it.")
        }
    case "list":
        runList()
    case "frame":
        let numbers = rest.filter { !$0.hasPrefix("--") }
        guard numbers.count == 6, let pid = pid_t(numbers[0]), let index = Int(numbers[1]),
              let x = Double(numbers[2]), let y = Double(numbers[3]), let w = Double(numbers[4]), let h = Double(numbers[5])
        else { throw SpikeError("usage: frame <pid> <idx> <x> <y> <w> <h> [--eui-off] [--restore]") }
        try runFrame(pid: pid, index: index, target: CGRect(x: x, y: y, width: w, height: h),
                     euiOff: rest.contains("--eui-off"), restore: rest.contains("--restore"))
    case "switch":
        let pos = positionals(rest, valueFlags: ["--method", "--count", "--delay", "--fixture-state", "--json"])
        guard pos.count == 2 else { throw SpikeError("usage: switch <win> <win> ...") }
        let methodText = flagValue(rest, "--method") ?? "both"
        guard let method = SwitchMethod(rawValue: methodText) else { throw SpikeError("unknown method \(methodText)") }
        let config = SwitchConfig(
            a: try WindowRef(parsing: pos[0]), b: try WindowRef(parsing: pos[1]), method: method,
            count: Int(flagValue(rest, "--count") ?? "20") ?? 20,
            delayMs: Double(flagValue(rest, "--delay") ?? "150") ?? 150,
            stack: rest.contains("--stack"),
            fixtureStateFiles: flagValue(rest, "--fixture-state")?.split(separator: ",").map(String.init) ?? [])
        let result = try runSwitchBenchmark(config)
        if let path = flagValue(rest, "--json") { try writeJSON(result, to: path) }
    case "eui":
        // E10 helper: read or force AXEnhancedUserInterface on an app (always restore it afterwards).
        guard let pidText = rest.first, let pid = pid_t(pidText) else { throw SpikeError("usage: eui <pid> [on|off]") }
        try requireTrust()
        let app = AXElement.application(pid: pid)
        if rest.count > 1 {
            // The set may report notImplemented yet apply; the read-back below is the truth.
            let reported = Result { try app.setBool(rest[1] == "on", for: AXAttributeName.enhancedUserInterface) }
            print("set reported: \(reported.errorText)")
        }
        print("AXEnhancedUserInterface = \(try app.bool(AXAttributeName.enhancedUserInterface).map(String.init) ?? "nil")")
    case "group-move":
        let pos = positionals(rest, valueFlags: ["--steps", "--dx", "--delay"])
        _ = try runGroupMove(pos.map(WindowRef.init(parsing:)),
                             steps: Int(flagValue(rest, "--steps") ?? "40") ?? 40,
                             dx: Double(flagValue(rest, "--dx") ?? "5") ?? 5,
                             delayMs: Double(flagValue(rest, "--delay") ?? "16") ?? 16,
                             concurrent: rest.contains("--concurrent"))
    case "follow":
        let pos = positionals(rest, valueFlags: ["--drives", "--interval", "--dx", "--manual"])
        guard pos.count >= 2 else { throw SpikeError("usage: follow <leader> <win>...") }
        _ = try runFollow(pos.map(WindowRef.init(parsing:)),
                          drives: Int(flagValue(rest, "--drives") ?? "40") ?? 40,
                          intervalMs: Double(flagValue(rest, "--interval") ?? "16") ?? 16,
                          dx: Double(flagValue(rest, "--dx") ?? "5") ?? 5,
                          suppress: !rest.contains("--no-suppress"),
                          manualSeconds: Double(flagValue(rest, "--manual") ?? "0") ?? 0)
    case "tabs":
        guard let ref = rest.first else { throw SpikeError("usage: tabs <win>") }
        try runTabsProbe(try WindowRef(parsing: ref))
    case "menu":
        guard rest.count >= 3, let pid = pid_t(rest[0]) else { throw SpikeError("usage: menu <pid> <menu> <item>") }
        try pressMenu(pid: pid, path: Array(rest.dropFirst()))
        print("pressed \(rest.dropFirst().joined(separator: " > "))")
    case "timeout":
        guard let pidText = rest.first, let pid = pid_t(pidText) else { throw SpikeError("usage: timeout <pid> ...") }
        _ = try runTimeoutProbe(pid: pid, timeout: Float(flagValue(rest, "--timeout") ?? "0.25") ?? 0.25,
                                calls: Int(flagValue(rest, "--calls") ?? "5") ?? 5)
    case "windows":
        guard let pidText = rest.first, let pid = pid_t(pidText) else { throw SpikeError("usage: windows <pid>") }
        try requireTrust()
        dumpAppWindows(pid: pid) { print($0) }
    case "focus":
        guard let text = rest.first else { throw SpikeError("usage: focus <win>") }
        let ref = try WindowRef(parsing: text)
        try requireTrust()
        try axFocus(try window(ref).element, pid: ref.pid)
        print("focused \(text)")
    case "click":
        guard rest.count == 3, let pid = pid_t(rest[0]), let x = Double(rest[1]), let y = Double(rest[2]) else {
            throw SpikeError("usage: click <pid> <x> <y>")
        }
        try safeClick(pid: pid, at: CGPoint(x: x, y: y))
        print("clicked (\(x),\(y))")
    case "minimize":
        guard rest.count == 2 else { throw SpikeError("usage: minimize <win> on|off") }
        try requireTrust()
        let w = try window(try WindowRef(parsing: rest[0]))
        let t = now()
        try w.element.setBool(rest[1] == "on", for: kAXMinimizedAttribute)
        print("AXMinimized=\(rest[1]) set in \(fmt(ms(since: t))) ms; read-back=\(String(describing: try w.element.bool(kAXMinimizedAttribute)))")
    case "hide":
        guard rest.count == 2, let pid = pid_t(rest[0]), let app = NSRunningApplication(processIdentifier: pid) else {
            throw SpikeError("usage: hide <pid> on|off")
        }
        let ok = rest[1] == "on" ? app.hide() : app.unhide()
        sleepMs(300)
        print("\(rest[1] == "on" ? "hide" : "unhide") returned \(ok); isHidden=\(app.isHidden)")
    case "close":
        guard let text = rest.first else { throw SpikeError("usage: close <win>") }
        try requireTrust()
        let w = try window(try WindowRef(parsing: text))
        guard let button = try w.element.element(kAXCloseButtonAttribute) else { throw SpikeError("no close button") }
        try button.perform(kAXPressAction)
        print("pressed close on \(w.app.name) \"\(w.title ?? "")\"")
    default:
        print(usage)
        exit(2)
    }
}

do {
    try MainActor.assumeIsolated { try run(Array(CommandLine.arguments.dropFirst())) }
} catch {
    FileHandle.standardError.write(Data("error: \(error)\n".utf8))
    exit(1)
}
