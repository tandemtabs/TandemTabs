import Foundation

/// Shared wire protocol between FixtureApp, `fixturectl` and integration tests.
///
/// Commands are single text lines (see `FixtureCommand.parse`). They arrive either on
/// FixtureApp's stdin or as a distributed notification named `FixtureChannel.command`
/// whose `object` is the instance ID and whose `userInfo["command"]` is the line.
/// Every command produces exactly one reply line starting with `ok` or `error`,
/// written to stdout and posted as `FixtureChannel.reply` (`userInfo["reply"]`, plus
/// `userInfo["seq"]` echoing the request's `seq` when one was sent).
public enum FixtureChannel {
    public static let command = "io.github.tandemtabs.TandemTabs.FixtureApp.command"
    public static let reply = "io.github.tandemtabs.TandemTabs.FixtureApp.reply"
    public static let defaultInstance = "default"
    public static let bundleIdentifier = "io.github.tandemtabs.TandemTabs.FixtureApp"
}

/// A plain size, so the protocol has no CoreGraphics dependency.
public struct FixtureSize: Equatable, Sendable {
    public var width: Double
    public var height: Double
    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }

    /// Parses `WxH`, e.g. `640x480`.
    public static func parse(_ text: String) -> FixtureSize? {
        let parts = text.lowercased().split(separator: "x", omittingEmptySubsequences: false)
        guard parts.count == 2, let w = Double(parts[0]), let h = Double(parts[1]), w > 0, h > 0 else {
            return nil
        }
        return FixtureSize(width: w, height: h)
    }
}

public struct FixtureFrame: Equatable, Sendable {
    public var x: Double, y: Double, width: Double, height: Double
    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

/// Which window(s) a command applies to.
public enum FixtureTarget: Equatable, Sendable {
    case all
    case window(String)

    /// Accepts `all`, `w3` or `3` (normalized to `w3`).
    public static func parse(_ text: String) -> FixtureTarget? {
        if text == "all" { return .all }
        guard let id = normalizeWindowID(text) else { return nil }
        return .window(id)
    }
}

/// Window IDs are `w<N>`, assigned monotonically per launch and never reused.
public func normalizeWindowID(_ text: String) -> String? {
    let digits = text.hasPrefix("w") ? String(text.dropFirst()) : text
    guard let n = Int(digits), n > 0 else { return nil }
    return "w\(n)"
}

public enum FixtureCommand: Equatable, Sendable {
    /// `open <count> [title prefix…]`: open `count` windows titled `<prefix> <id>`.
    case open(count: Int, prefix: String?)
    /// `open-titled <title…>`: open one window with an exact title (may duplicate others).
    case openTitled(String)
    /// `rename <id> <title…>`
    case rename(id: String, title: String)
    /// `min-size <id|all> <WxH>`; also enlarges the window if it is below the new minimum.
    case minSize(FixtureTarget, FixtureSize)
    /// `max-size <id|all> <WxH>`; `min-size` == `max-size` makes a fixed-size window.
    case maxSize(FixtureTarget, FixtureSize)
    /// `resizable <id|all> <on|off>`: toggles the resizable style mask bit.
    case resizable(FixtureTarget, Bool)
    /// `frame <id> <x> <y> <w> <h>`: AppKit-independent top-left-origin frame (AX convention).
    case frame(id: String, FixtureFrame)
    /// `focus <id>`: activate the app and make the window key.
    case focus(id: String)
    /// `minimize <id>`
    case minimize(id: String)
    /// `close <id>`
    case close(id: String)
    /// `hang <seconds>`: block the main thread (AX calls into the app will time out).
    case hang(seconds: Double)
    /// `list`: reply with the current window state as one JSON line.
    case list
    /// `ping`: liveness check.
    case ping
    /// `quit`
    case quit

    public enum ParseError: Error, Equatable, CustomStringConvertible {
        case empty
        case unknownVerb(String)
        case badArguments(String)

        public var description: String {
            switch self {
            case .empty: "empty command"
            case .unknownVerb(let v): "unknown command '\(v)'"
            case .badArguments(let usage): "usage: \(usage)"
            }
        }
    }

    public static func parse(_ line: String) -> Result<FixtureCommand, ParseError> {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure(.empty) }
        let tokens = trimmed.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        let verb = tokens[0].lowercased()
        let args = Array(tokens.dropFirst())
        /// The line after dropping the first `n` tokens (verb included), spacing preserved.
        func rest(dropping n: Int) -> String {
            var remainder = Substring(trimmed)
            for _ in 0..<n {
                remainder = remainder.drop(while: { $0 != " " }).drop(while: { $0 == " " })
            }
            return String(remainder)
        }

        switch verb {
        case "open":
            guard let count = args.first.flatMap(Int.init), count > 0 else {
                return .failure(.badArguments("open <count> [title prefix]"))
            }
            let prefix = rest(dropping: 2)
            return .success(.open(count: count, prefix: prefix.isEmpty ? nil : prefix))
        case "open-titled":
            let title = rest(dropping: 1)
            guard !args.isEmpty else { return .failure(.badArguments("open-titled <title>")) }
            return .success(.openTitled(title))
        case "rename":
            guard args.count >= 2, let id = normalizeWindowID(args[0]) else {
                return .failure(.badArguments("rename <id> <title>"))
            }
            return .success(.rename(id: id, title: rest(dropping: 2)))
        case "min-size", "max-size":
            guard args.count == 2, let target = FixtureTarget.parse(args[0]),
                  let size = FixtureSize.parse(args[1]) else {
                return .failure(.badArguments("\(verb) <id|all> <WxH>"))
            }
            return .success(verb == "min-size" ? .minSize(target, size) : .maxSize(target, size))
        case "resizable":
            guard args.count == 2, let target = FixtureTarget.parse(args[0]),
                  ["on", "off"].contains(args[1]) else {
                return .failure(.badArguments("resizable <id|all> <on|off>"))
            }
            return .success(.resizable(target, args[1] == "on"))
        case "frame":
            let numbers = args.dropFirst().compactMap(Double.init)
            guard args.count == 5, let id = normalizeWindowID(args[0]), numbers.count == 4,
                  numbers[2] > 0, numbers[3] > 0 else {
                return .failure(.badArguments("frame <id> <x> <y> <w> <h>"))
            }
            return .success(.frame(id: id, FixtureFrame(x: numbers[0], y: numbers[1],
                                                         width: numbers[2], height: numbers[3])))
        case "focus", "minimize", "close":
            guard args.count == 1, let id = normalizeWindowID(args[0]) else {
                return .failure(.badArguments("\(verb) <id>"))
            }
            switch verb {
            case "focus": return .success(.focus(id: id))
            case "minimize": return .success(.minimize(id: id))
            default: return .success(.close(id: id))
            }
        case "hang":
            guard args.count == 1, let seconds = Double(args[0]), seconds > 0, seconds <= 600 else {
                return .failure(.badArguments("hang <seconds (0-600]>"))
            }
            return .success(.hang(seconds: seconds))
        case "list", "ping", "quit":
            guard args.isEmpty else { return .failure(.badArguments(verb)) }
            return .success(verb == "list" ? .list : verb == "ping" ? .ping : .quit)
        default:
            return .failure(.unknownVerb(verb))
        }
    }
}

/// Launch options for FixtureApp.
public struct FixtureOptions: Equatable, Sendable {
    public var instance = FixtureChannel.defaultInstance
    public var windows = 1
    public var titlePrefix = "Fixture"
    public var size = FixtureSize(width: 640, height: 420)
    public var minSize: FixtureSize?
    public var maxSize: FixtureSize?
    public var stateFile: String?
    public var readStdin = true
    /// Commands to run right after launch, in order (`--run "rename w1 X"`).
    public var startupCommands: [String] = []

    public init() {}

    public static let usage = """
        FixtureApp [--instance ID] [--windows N] [--title-prefix TEXT] [--size WxH]
                   [--min-size WxH] [--max-size WxH] [--state-file PATH]
                   [--run "COMMAND"]... [--no-stdin]
        """

    public static func parse(_ arguments: [String]) -> Result<FixtureOptions, FixtureCommand.ParseError> {
        var options = FixtureOptions()
        var index = 0
        func value() -> String? {
            index += 1
            return index < arguments.count ? arguments[index] : nil
        }
        while index < arguments.count {
            let flag = arguments[index]
            switch flag {
            case "--instance":
                guard let v = value(), !v.isEmpty else { return .failure(.badArguments(usage)) }
                options.instance = v
            case "--windows":
                guard let v = value().flatMap(Int.init), v >= 0 else { return .failure(.badArguments(usage)) }
                options.windows = v
            case "--title-prefix":
                guard let v = value() else { return .failure(.badArguments(usage)) }
                options.titlePrefix = v
            case "--size", "--min-size", "--max-size":
                guard let v = value().flatMap(FixtureSize.parse) else { return .failure(.badArguments(usage)) }
                if flag == "--size" { options.size = v }
                else if flag == "--min-size" { options.minSize = v }
                else { options.maxSize = v }
            case "--state-file":
                guard let v = value() else { return .failure(.badArguments(usage)) }
                options.stateFile = v
            case "--run":
                guard let v = value() else { return .failure(.badArguments(usage)) }
                options.startupCommands.append(v)
            case "--no-stdin":
                options.readStdin = false
            default:
                // Ignore system-injected arguments such as -NSDocumentRevisionsDebugMode YES.
                if flag.hasPrefix("-NS") || flag.hasPrefix("-Apple") {
                    index += 1
                } else {
                    return .failure(.badArguments(usage))
                }
            }
            index += 1
        }
        return .success(options)
    }
}

/// Snapshot of one fixture window, as reported by `list` and the state file.
public struct FixtureWindowState: Codable, Equatable, Sendable {
    public var id: String
    public var title: String
    /// Top-left origin, global coordinates (AX convention), so tests can compare with AX frames.
    public var x: Double, y: Double, width: Double, height: Double
    public var minWidth: Double, minHeight: Double
    public var maxWidth: Double?, maxHeight: Double?
    public var resizable: Bool
    public var minimized: Bool
    public var key: Bool

    public init(id: String, title: String, x: Double, y: Double, width: Double, height: Double,
                minWidth: Double, minHeight: Double, maxWidth: Double?, maxHeight: Double?,
                resizable: Bool, minimized: Bool, key: Bool) {
        self.id = id
        self.title = title
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.minWidth = minWidth
        self.minHeight = minHeight
        self.maxWidth = maxWidth
        self.maxHeight = maxHeight
        self.resizable = resizable
        self.minimized = minimized
        self.key = key
    }
}

public struct FixtureState: Codable, Equatable, Sendable {
    public var instance: String
    public var pid: Int32
    public var windows: [FixtureWindowState]
    public init(instance: String, pid: Int32, windows: [FixtureWindowState]) {
        self.instance = instance
        self.pid = pid
        self.windows = windows
    }
}
