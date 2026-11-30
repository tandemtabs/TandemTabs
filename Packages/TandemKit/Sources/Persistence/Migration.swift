import Foundation

/// A JSON object as produced by `JSONSerialization` (the envelope, at the top level).
public typealias JSONObject = [String: Any]

/// One pure migration step from schema `from` to `from + 1`.
///
/// Steps work on untyped JSON objects, so old schemas never need Swift types.
/// A step receives the whole envelope and must return the whole envelope; the
/// pipeline sets `schemaVersion` afterwards.
public struct Migration: Sendable {
    public let from: Int
    public let migrate: @Sendable (JSONObject) throws -> JSONObject

    public var to: Int { from + 1 }

    public init(from: Int, migrate: @escaping @Sendable (JSONObject) throws -> JSONObject) {
        self.from = from
        self.migrate = migrate
    }
}

/// An ordered chain of migrations ending at `currentVersion`.
public struct MigrationPipeline: Sendable {
    public let currentVersion: Int
    /// Keyed by source version.
    private let steps: [Int: Migration]

    public init(currentVersion: Int, migrations: [Migration]) {
        self.currentVersion = currentVersion
        var steps: [Int: Migration] = [:]
        for m in migrations {
            precondition(steps[m.from] == nil, "Duplicate migration from v\(m.from)")
            precondition(m.from < currentVersion, "Migration from v\(m.from) is not below v\(currentVersion)")
            steps[m.from] = m
        }
        self.steps = steps
    }

    /// The schema the app writes today. Add a `Migration(from: 1) { … }` here and bump
    /// `currentVersion` when the persisted format changes.
    public static let standard = MigrationPipeline(currentVersion: 1, migrations: [])

    /// Runs every step from `version` to `currentVersion`.
    /// - Throws: `PersistenceError.migrationFailed` if a step is missing or throws,
    ///   `PersistenceError.unsupportedSchemaVersion` if `version` is newer than supported.
    public func migrate(_ object: JSONObject, from version: Int) throws(PersistenceError) -> JSONObject {
        guard version <= currentVersion else {
            throw .unsupportedSchemaVersion(found: version, supported: currentVersion)
        }
        var object = object
        var v = version
        while v < currentVersion {
            guard let step = steps[v] else {
                throw .migrationFailed(from: v, reason: "no migration from v\(v)")
            }
            do {
                object = try step.migrate(object)
            } catch {
                throw .migrationFailed(from: v, reason: String(describing: error))
            }
            v = step.to
            object[StateEnvelopeKeys.schemaVersion] = v
        }
        return object
    }
}

enum StateEnvelopeKeys {
    static let schemaVersion = "schemaVersion"
    static let workspaces = "workspaces"
}
