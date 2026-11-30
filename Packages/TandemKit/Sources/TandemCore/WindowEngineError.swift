import CoreGraphics
import Darwin

/// Every failure is reported. The engine never pretends an operation succeeded.
public enum WindowEngineError: Error, Sendable, Equatable {
    /// Accessibility permission is missing or was revoked.
    case permissionDenied
    /// The window no longer exists.
    case windowGone(WindowIdentifier)
    /// The app or window does not support this operation.
    case unsupported(WindowIdentifier, operation: String)
    /// The app did not answer the AX request in time (it may be hung).
    case timeout(pid_t)
    /// The app accepted a different frame than the one requested (for example because of a minimum size).
    case rejected(WindowIdentifier, requested: CGRect, actual: CGRect)
    /// Any other AX error code.
    case axFailure(code: Int32, operation: String)
}
