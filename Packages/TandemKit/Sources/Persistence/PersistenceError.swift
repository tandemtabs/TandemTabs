import Foundation

public enum PersistenceError: Error, Sendable, Equatable {
    /// The file was written by a newer TandemTabs. It is left untouched and saving is refused,
    /// so a downgrade never destroys the newer state.
    case unsupportedSchemaVersion(found: Int, supported: Int)
    /// A migration step is missing or failed.
    case migrationFailed(from: Int, reason: String)
    /// Encoding the state failed.
    case encodingFailed(String)
    /// Reading, writing, or renaming a file failed.
    case ioFailure(String)
}
