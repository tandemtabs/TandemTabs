import Foundation
import TandemCore

/// The on-disk envelope: `{ "schemaVersion": N, "workspaces": [...] }`.
public struct PersistedState: Codable, Sendable, Equatable {
    public var schemaVersion: Int
    public var workspaces: [Workspace]

    public init(schemaVersion: Int, workspaces: [Workspace]) {
        self.schemaVersion = schemaVersion
        self.workspaces = workspaces
    }
}

/// What `load()` found.
public struct StateLoadResult: Sendable, Equatable {
    public enum Source: Sendable, Equatable {
        /// No state file existed; this is a fresh start.
        case noFile
        /// The file was read (and migrated if `migratedFrom` is set).
        case loaded(migratedFrom: Int?)
        /// The file was unreadable. It was moved aside to `backupURL` and the app starts empty.
        case recoveredFromCorruption(backupURL: URL, reason: String)
    }

    public var workspaces: [Workspace]
    public var source: Source

    public init(workspaces: [Workspace], source: Source) {
        self.workspaces = workspaces
        self.source = source
    }
}

/// Stores the workspaces as `state.json` in a directory.
///
/// - Writes are atomic (write to a temporary file, then rename).
/// - Older schemas are migrated in memory through a `MigrationPipeline`.
/// - A corrupt file is renamed to `state.corrupt-<timestamp>.json` and an empty state is returned.
/// - A file from a newer schema produces `PersistenceError.unsupportedSchemaVersion` and is never
///   overwritten: once seen, every later `save` is refused.
public actor JSONStateStore {
    public static let fileName = "state.json"

    public nonisolated let directory: URL
    public nonisolated var fileURL: URL { directory.appendingPathComponent(Self.fileName) }

    private let pipeline: MigrationPipeline
    private let now: @Sendable () -> Date
    /// Set when a newer-schema file was seen. Saving is then refused.
    private var blockedByNewerSchema: Int?

    /// `~/Library/Application Support/TandemTabs/`
    public static var defaultDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("TandemTabs", isDirectory: true)
    }

    public init(
        directory: URL = JSONStateStore.defaultDirectory,
        pipeline: MigrationPipeline = .standard,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.directory = directory
        self.pipeline = pipeline
        self.now = now
    }

    public var schemaVersion: Int { pipeline.currentVersion }

    // MARK: Load

    public func load() throws(PersistenceError) -> StateLoadResult {
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else {
            return StateLoadResult(workspaces: [], source: .noFile)
        }
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            // Unreadable (for example permissions) is not corruption; leave the file alone.
            throw .ioFailure("read \(fileURL.lastPathComponent): \(error.localizedDescription)")
        }

        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? JSONObject else {
            return try recover(reason: "not a JSON object")
        }
        guard let version = Self.schemaVersion(in: object) else {
            return try recover(reason: "missing or invalid schemaVersion")
        }
        if version > pipeline.currentVersion {
            blockedByNewerSchema = version
            throw .unsupportedSchemaVersion(found: version, supported: pipeline.currentVersion)
        }

        let migrated: JSONObject
        do {
            migrated = try pipeline.migrate(object, from: version)
        } catch {
            return try recover(reason: "migration failed: \(error)")
        }
        do {
            let migratedData = try JSONSerialization.data(withJSONObject: migrated)
            let state = try JSONDecoder().decode(PersistedState.self, from: migratedData)
            return StateLoadResult(
                workspaces: state.workspaces,
                source: .loaded(migratedFrom: version < pipeline.currentVersion ? version : nil)
            )
        } catch {
            return try recover(reason: "decoding failed: \(error)")
        }
    }

    // MARK: Save

    /// Atomically writes the workspaces with the current schema version.
    public func save(_ workspaces: [Workspace]) throws(PersistenceError) {
        if let newer = blockedByNewerSchema ?? onDiskNewerVersion() {
            blockedByNewerSchema = newer
            throw .unsupportedSchemaVersion(found: newer, supported: pipeline.currentVersion)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data: Data
        do {
            data = try encoder.encode(PersistedState(schemaVersion: pipeline.currentVersion, workspaces: workspaces))
        } catch {
            throw .encodingFailed(String(describing: error))
        }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            throw .ioFailure("write \(fileURL.lastPathComponent): \(error.localizedDescription)")
        }
    }

    // MARK: Helpers

    private static func schemaVersion(in object: JSONObject) -> Int? {
        // JSONSerialization yields NSNumber; reject booleans and non-integers.
        guard let number = object[StateEnvelopeKeys.schemaVersion] as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID(),
              number.doubleValue == Double(number.intValue)
        else { return nil }
        return number.intValue
    }

    /// The schema version of the file on disk if it is newer than supported.
    private func onDiskNewerVersion() -> Int? {
        guard let data = try? Data(contentsOf: fileURL),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? JSONObject,
              let version = Self.schemaVersion(in: object),
              version > pipeline.currentVersion
        else { return nil }
        return version
    }

    /// Moves the corrupt file aside and returns an empty state.
    private func recover(reason: String) throws(PersistenceError) -> StateLoadResult {
        let backup = corruptBackupURL()
        do {
            try FileManager.default.moveItem(at: fileURL, to: backup)
        } catch {
            throw .ioFailure("move corrupt state aside: \(error.localizedDescription)")
        }
        return StateLoadResult(workspaces: [], source: .recoveredFromCorruption(backupURL: backup, reason: reason))
    }

    private func corruptBackupURL() -> URL {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withYear, .withMonth, .withDay, .withTime, .withTimeZone]
        formatter.timeZone = TimeZone(identifier: "UTC")
        let stamp = formatter.string(from: now()).replacingOccurrences(of: ":", with: "")
        var candidate = directory.appendingPathComponent("state.corrupt-\(stamp).json")
        var n = 1
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent("state.corrupt-\(stamp)-\(n).json")
            n += 1
        }
        return candidate
    }
}
