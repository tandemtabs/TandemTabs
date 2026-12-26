import CoreGraphics
import Foundation
import TandemCore

/// Opt-in diagnostics (owner request 2026-12-26: find what feels "clunky"). Records what the
/// coordinator sees and does, with timings, to a local JSONL file and an in-memory ring buffer.
///
/// Privacy: window titles are never recorded, only bundle identifiers, window ids (pid:token),
/// frames and flags. Nothing leaves the Mac.
@MainActor
public final class DiagnosticsRecorder {
    public struct Entry: Sendable, Codable, Equatable {
        /// Seconds since recording started.
        public var t: Double
        /// What happened, e.g. `event.focused`, `bar.show`, `select.end`.
        public var k: String
        public var f: [String: String]
    }

    public static let ringCapacity = 2000
    public private(set) var entries: [Entry] = []
    public let fileURL: URL?
    private let started = ContinuousClock.now
    private let writer: DiagnosticsWriter?

    /// `fileURL` nil keeps entries in memory only (tests).
    public init(fileURL: URL? = DiagnosticsRecorder.defaultFileURL) {
        self.fileURL = fileURL
        writer = fileURL.map(DiagnosticsWriter.init)
    }

    public static var defaultFileURL: URL {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs/TandemTabs/diagnostics.jsonl")
    }

    public func log(_ kind: String, _ fields: [String: String] = [:]) {
        let elapsed = ContinuousClock.now - started
        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        let entry = Entry(t: (seconds * 1000).rounded() / 1000, k: kind, f: fields)
        entries.append(entry)
        if entries.count > Self.ringCapacity { entries.removeFirst(entries.count - Self.ringCapacity) }
        if let writer, let data = try? JSONEncoder.diagnostics.encode(entry) {
            Task { await writer.append(data) }
        }
    }

    /// Writes buffered lines now (before quitting or reading the file).
    public func flush() async { await writer?.flush() }
}

extension JSONEncoder {
    static let diagnostics: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()
}

/// Appends lines to the diagnostics file off the main actor; rotates at 5 MB (one `.1` copy).
actor DiagnosticsWriter {
    private let url: URL
    private var buffer = Data()
    private var flushScheduled = false
    static let maxBytes = 5 * 1024 * 1024

    init(_ url: URL) { self.url = url }

    func append(_ line: Data) {
        buffer.append(line)
        buffer.append(0x0A)
        guard !flushScheduled else { return }
        flushScheduled = true
        Task {
            try? await Task.sleep(for: .seconds(1))
            flush()
        }
    }

    func flush() {
        flushScheduled = false
        guard !buffer.isEmpty else { return }
        let fm = FileManager.default
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let size = (try? fm.attributesOfItem(atPath: url.path)[.size] as? Int) ?? nil, size > Self.maxBytes {
            let old = url.appendingPathExtension("1")
            try? fm.removeItem(at: old)
            try? fm.moveItem(at: url, to: old)
        }
        if !fm.fileExists(atPath: url.path) {
            fm.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: buffer)
        buffer.removeAll(keepingCapacity: true)
    }
}

// MARK: - Field helpers

extension WindowIdentifier {
    /// "pid:token", the id used by diagnostics and the control interface.
    public var shortID: String { "\(pid):\(token)" }
}

extension UUID {
    var short: String { String(uuidString.prefix(8)) }
}

func diag(_ rect: CGRect?) -> String {
    guard let rect else { return "-" }
    return "\(Int(rect.minX)),\(Int(rect.minY)) \(Int(rect.width))x\(Int(rect.height))"
}

func diag(_ duration: Duration) -> String {
    let ms = Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
    return String(format: "%.1f", ms)
}

extension GroupCoordinator {
    /// Logs when diagnostics are on; free otherwise.
    func trace(_ kind: String, _ fields: @autoclosure () -> [String: String] = [:]) {
        guard let diagnostics else { return }
        diagnostics.log(kind, fields())
    }

    func traceEvent(_ event: WindowEvent) {
        guard diagnostics != nil else { return }
        switch event {
        case let .appeared(d):
            trace("event.appeared", window(d))
        case let .disappeared(id):
            trace("event.disappeared", ["win": id.shortID])
        case let .changed(d, kind):
            trace("event.changed", window(d).merging(["kind": "\(kind)"]) { a, _ in a })
        case let .focused(id):
            trace("event.focused", ["win": id?.shortID ?? "none", "grouped": id.flatMap { tabID(boundTo: $0) } != nil ? "yes" : "no"])
        case let .appLaunched(pid, bundle):
            trace("event.appLaunched", ["pid": "\(pid)", "app": bundle ?? "-"])
        case let .appTerminated(pid):
            trace("event.appTerminated", ["pid": "\(pid)"])
        case let .appUnresponsive(pid):
            trace("event.appUnresponsive", ["pid": "\(pid)"])
        case let .permissionChanged(granted):
            trace("event.permission", ["granted": "\(granted)"])
        }
    }

    private func window(_ d: WindowDescriptor) -> [String: String] {
        var fields = ["win": d.id.shortID, "app": d.bundleIdentifier ?? "-", "frame": diag(d.frame)]
        if d.isMinimized { fields["min"] = "1" }
        if d.isFullscreen { fields["fs"] = "1" }
        if tabID(boundTo: d.id) != nil { fields["grouped"] = "yes" }
        return fields
    }
}
