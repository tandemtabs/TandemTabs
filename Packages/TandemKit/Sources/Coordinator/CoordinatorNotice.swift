import Foundation
import Persistence
import TandemCore

/// A user-facing message from the coordinator. Every failed OS operation produces one, so the UI
/// never shows success for something that did not happen (CLAUDE.md, PROJECT_PLAN §5.1).
public struct CoordinatorNotice: Identifiable, Sendable, Equatable {
    public enum Severity: Sendable, Equatable, Comparable {
        case info, warning, error
    }

    public let id: UUID
    public let severity: Severity
    public let message: String
    /// The engine error behind this notice, if any.
    public let engineError: WindowEngineError?
    public let date: Date

    public init(
        id: UUID = UUID(),
        severity: Severity,
        message: String,
        engineError: WindowEngineError? = nil,
        date: Date = Date()
    ) {
        self.id = id
        self.severity = severity
        self.message = message
        self.engineError = engineError
        self.date = date
    }
}

extension WindowEngineError {
    /// A short, user-facing explanation. `subject` names the window or app ("Terminal").
    public func userDescription(subject: String) -> String {
        switch self {
        case .permissionDenied:
            "TandemTabs needs Accessibility access to control \(subject)."
        case .windowGone:
            "\(subject) is no longer open."
        case let .unsupported(_, operation):
            "\(subject) does not support \(Self.operationName(operation))."
        case .timeout:
            "\(subject) is not responding."
        case let .rejected(_, requested, actual):
            "\(subject) refused the size \(Int(requested.width))×\(Int(requested.height)) "
                + "(it used \(Int(actual.width))×\(Int(actual.height)))."
        case let .axFailure(code, operation):
            "\(subject): \(Self.operationName(operation)) failed (AX error \(code))."
        }
    }

    static func operationName(_ operation: String) -> String {
        switch operation {
        case "setFrame": "moving or resizing"
        case "focus": "being brought to the front"
        case "close": "closing from TandemTabs"
        case "setVisibility": "minimizing or restoring"
        case "discoverWindows": "listing windows"
        default: operation
        }
    }
}

extension PersistenceError {
    var userDescription: String {
        switch self {
        case let .unsupportedSchemaVersion(found, supported):
            "Saved groups come from a newer TandemTabs (format \(found), this version reads \(supported)). "
                + "They were left untouched and changes are not saved."
        case let .migrationFailed(from, reason):
            "Saved groups could not be upgraded from format \(from): \(reason)."
        case let .encodingFailed(reason):
            "Groups could not be saved: \(reason)."
        case let .ioFailure(reason):
            "Groups could not be saved or loaded: \(reason)."
        }
    }
}
