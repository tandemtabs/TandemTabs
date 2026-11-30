import ApplicationServices
import TandemCore

/// A failed AX call: the raw `AXError` code plus what we were trying to do.
///
/// Low-level helpers throw this. The M2 engine maps it to `WindowEngineError`
/// with `engineError(pid:window:)` once it knows which window was involved.
public struct AXFailure: Error, Sendable, Equatable, CustomStringConvertible {
    /// Raw value of the `AXError`.
    public let code: Int32
    /// Human-readable operation, e.g. "get AXPosition" or "perform AXRaise".
    public let operation: String

    public init(code: Int32, operation: String) {
        self.code = code
        self.operation = operation
    }

    public init(_ error: AXError, operation: String) {
        self.init(code: error.rawValue, operation: operation)
    }

    public var axError: AXError? { AXError(rawValue: code) }

    /// `kAXErrorCannotComplete`: the app did not answer (often a hang or messaging timeout).
    public var isTimeoutLike: Bool { code == AXError.cannotComplete.rawValue }
    /// `kAXErrorAPIDisabled`: the process is not trusted for Accessibility.
    public var isPermissionDenied: Bool { code == AXError.apiDisabled.rawValue }
    /// `kAXErrorInvalidUIElement`: the element (window or app) is gone.
    public var isElementGone: Bool { code == AXError.invalidUIElement.rawValue }
    /// The attribute or action is not supported by this element.
    public var isUnsupported: Bool {
        code == AXError.attributeUnsupported.rawValue
            || code == AXError.actionUnsupported.rawValue
            || code == AXError.notImplemented.rawValue
    }

    public var description: String {
        "\(operation) failed: \(Self.name(for: code)) (\(code))"
    }

    /// Maps the failure to the shared engine error contract.
    public func engineError(pid: pid_t, window: WindowIdentifier?) -> WindowEngineError {
        if isPermissionDenied { return .permissionDenied }
        if isTimeoutLike { return .timeout(pid) }
        if let window {
            if isElementGone { return .windowGone(window) }
            if isUnsupported { return .unsupported(window, operation: operation) }
        }
        return .axFailure(code: code, operation: operation)
    }

    public static func name(for code: Int32) -> String {
        switch AXError(rawValue: code) {
        case .success: "success"
        case .failure: "failure"
        case .illegalArgument: "illegalArgument"
        case .invalidUIElement: "invalidUIElement"
        case .invalidUIElementObserver: "invalidUIElementObserver"
        case .cannotComplete: "cannotComplete"
        case .attributeUnsupported: "attributeUnsupported"
        case .actionUnsupported: "actionUnsupported"
        case .notificationUnsupported: "notificationUnsupported"
        case .notImplemented: "notImplemented"
        case .notificationAlreadyRegistered: "notificationAlreadyRegistered"
        case .notificationNotRegistered: "notificationNotRegistered"
        case .apiDisabled: "apiDisabled"
        case .noValue: "noValue"
        case .parameterizedAttributeUnsupported: "parameterizedAttributeUnsupported"
        case .notEnoughPrecision: "notEnoughPrecision"
        default: "unknown"
        }
    }
}
