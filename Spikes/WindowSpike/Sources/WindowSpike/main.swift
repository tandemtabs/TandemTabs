import Foundation
import PrivateBridge
import WindowEngine

let usage = """
    tt-spike: TandemTabs M1 window spike (PROJECT_PLAN §9)

      trust [--prompt]                     AX trust state (prompt asks macOS to show the grant dialog)
      list                                 E1/E2: AX windows of regular apps + private/public CGWindowID agreement
      frame <pid> <idx> <x> <y> <w> <h> [--eui-off] [--restore]
                                           E3/E10: requested vs actual frame and timing
      switch <pid:idx> <pid:idx> [--method activate|ax|both] [--count N] [--delay ms] [--stack]
                                           E4/E5: alternate focus, measure AX focus latency (+ z-order with --stack)
      eui <pid> [on|off]                   E10 helper: read/force AXEnhancedUserInterface on an app

    Windows are addressed by pid and their index in `list`.
    """

func flagValue(_ args: [String], _ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    return args[i + 1]
}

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
        let positional = rest.prefix { !$0.hasPrefix("--") }
        guard positional.count == 2 else { throw SpikeError("usage: switch <pid:idx> <pid:idx> ...") }
        let methodText = flagValue(rest, "--method") ?? "both"
        guard let method = SwitchMethod(rawValue: methodText) else { throw SpikeError("unknown method \(methodText)") }
        let count = Int(flagValue(rest, "--count") ?? "20") ?? 20
        let delay = Double(flagValue(rest, "--delay") ?? "150") ?? 150
        try MainActor.assumeIsolated {
            try runSwitch(try WindowRef(parsing: positional[0]), try WindowRef(parsing: positional[1]),
                          method: method, count: count, delayMs: delay, stack: rest.contains("--stack"))
        }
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
    default:
        print(usage)
        exit(2)
    }
}

do {
    try run(Array(CommandLine.arguments.dropFirst()))
} catch {
    FileHandle.standardError.write(Data("error: \(error)\n".utf8))
    exit(1)
}
