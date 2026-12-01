import AppKit
import FixtureProtocol
import Foundation
import TandemCore
import WindowEngine

enum HarnessError: Error, CustomStringConvertible {
    case missing(String)
    case timeout(String)
    case command(String)

    var description: String {
        switch self {
        case .missing(let s): "missing: \(s)"
        case .timeout(let s): "timed out: \(s)"
        case .command(let s): "fixture command failed: \(s)"
        }
    }
}

enum Paths {
    /// Repo root, derived from this file's location (IntegrationTests/Tests/<target>/Harness.swift).
    static let root: URL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let fixtureApp = root.appendingPathComponent("Fixtures/FixtureApp/.build/FixtureApp.app")
    static let fixturectl = root.appendingPathComponent("Fixtures/FixtureApp/.build/debug/fixturectl")
}

/// One FixtureApp process launched by a test. Only these windows are ever touched.
final class Fixture: @unchecked Sendable {
    let instance: String
    let stateFile: String
    private(set) var pid: pid_t = 0

    private init(instance: String) {
        self.instance = instance
        self.stateFile = NSTemporaryDirectory() + "tt-it-\(instance).json"
    }

    /// Launches with `open -n -g` (new instance, in the background) and waits for its state file.
    static func launch(windows: Int, extra: [String] = []) async throws -> Fixture {
        guard FileManager.default.fileExists(atPath: Paths.fixtureApp.path),
              FileManager.default.fileExists(atPath: Paths.fixturectl.path) else {
            throw HarnessError.missing("FixtureApp.app / fixturectl: run Fixtures/FixtureApp/scripts/make-app.sh (or IntegrationTests/run.sh)")
        }
        let fixture = Fixture(instance: "it-\(UUID().uuidString.prefix(8))")
        try? FileManager.default.removeItem(atPath: fixture.stateFile)
        let open = Process()
        open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        open.arguments = ["-n", "-g", Paths.fixtureApp.path, "--args",
                          "--instance", fixture.instance, "--windows", "\(windows)", "--no-stdin",
                          "--title-prefix", "IT", "--state-file", fixture.stateFile] + extra
        try open.run()
        open.waitUntilExit()
        let state = try await poll("fixture state file", timeout: 10) { fixture.readState() }
        fixture.pid = state.pid
        // Wait until the windows are actually up.
        _ = try await poll("fixture windows", timeout: 10) { () -> FixtureState? in
            guard let s = fixture.readState(), s.windows.count == windows else { return nil }
            return s
        }
        return fixture
    }

    func readState() -> FixtureState? {
        guard let data = FileManager.default.contents(atPath: stateFile) else { return nil }
        return try? JSONDecoder().decode(FixtureState.self, from: data)
    }

    /// Sends one command through `fixturectl`. Returns the reply line.
    @discardableResult
    func command(_ line: String, timeout: Double = 5) throws -> String {
        let process = Process()
        process.executableURL = Paths.fixturectl
        process.arguments = ["--instance", instance, "--timeout", "\(timeout)"] + line.split(separator: " ").map(String.init)
        let out = Pipe()
        process.standardOutput = out
        process.standardError = Pipe()
        try process.run()
        process.waitUntilExit()
        let reply = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard process.terminationStatus == 0 else { throw HarnessError.command("\(line) → \(reply) (exit \(process.terminationStatus))") }
        return reply
    }

    func list() throws -> FixtureState {
        let reply = try command("list")
        guard reply.hasPrefix("ok ") else { throw HarnessError.command("list → \(reply)") }
        return try JSONDecoder().decode(FixtureState.self, from: Data(reply.dropFirst(3).utf8))
    }

    func window(titled title: String) throws -> FixtureWindowState? {
        try list().windows.first { $0.title == title }
    }

    /// Best-effort cleanup: quit, then SIGKILL if it is still around (e.g. stopped or hung).
    func terminate() {
        guard pid > 0 else { return }
        kill(pid, SIGCONT)
        _ = try? command("quit", timeout: 1)
        for _ in 0..<20 where kill(pid, 0) == 0 { usleep(50_000) }
        if kill(pid, 0) == 0 { kill(pid, SIGKILL) }
        try? FileManager.default.removeItem(atPath: stateFile)
    }
}

/// Collects engine events so tests can wait for one.
actor EventLog {
    private(set) var events: [WindowEvent] = []
    private var task: Task<Void, Never>?

    func attach(_ stream: AsyncStream<WindowEvent>) {
        task = Task { [weak self] in
            for await event in stream { await self?.append(event) }
        }
    }

    private func append(_ event: WindowEvent) { events.append(event) }

    func clear() { events.removeAll() }

    /// Waits for the first event (logged after the last `clear()`) matching `predicate`.
    func waitFor(_ what: String, timeout: Double = 3, _ predicate: @Sendable (WindowEvent) -> Bool) async throws -> WindowEvent {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let hit = events.first(where: predicate) { return hit }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw HarnessError.timeout("event \(what); got \(events)")
    }

    func matching(_ predicate: @Sendable (WindowEvent) -> Bool) -> [WindowEvent] { events.filter(predicate) }
}

/// Polls `body` until it returns a value.
func poll<T>(_ what: String, timeout: Double, interval: Double = 0.05, _ body: () throws -> T?) async throws -> T {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if let value = try body() { return value }
        try await Task.sleep(for: .seconds(interval))
    }
    throw HarnessError.timeout(what)
}

/// An engine observing only `fixture`'s process.
func makeEngine(for fixture: Fixture) async -> (AXWindowEngine, EventLog) {
    let pid = fixture.pid
    let engine = AXWindowEngine(configuration: .init(appFilter: { $0.pid == pid }))
    let log = EventLog()
    await log.attach(engine.events)
    await engine.start()
    return (engine, log)
}

func framesClose(_ a: CGRect, _ b: CGRect, tolerance: CGFloat = 1) -> Bool {
    abs(a.minX - b.minX) <= tolerance && abs(a.minY - b.minY) <= tolerance
        && abs(a.width - b.width) <= tolerance && abs(a.height - b.height) <= tolerance
}

extension FixtureWindowState {
    var frame: CGRect { CGRect(x: x, y: y, width: width, height: height) }
}
