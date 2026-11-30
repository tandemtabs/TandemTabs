import ApplicationServices
import CoreGraphics

/// Thin, typed wrapper around `AXUIElement`.
///
/// `AXUIElement` is an immutable CF handle and the AX client API is thread-safe,
/// so the wrapper is `@unchecked Sendable`. Every call is synchronous IPC into the
/// target app and can block up to the messaging timeout, so never call these on
/// the main actor in product code.
public struct AXElement: @unchecked Sendable, Hashable, CustomStringConvertible {
    public let raw: AXUIElement

    public init(_ raw: AXUIElement) { self.raw = raw }

    public static func application(pid: pid_t) -> AXElement {
        AXElement(AXUIElementCreateApplication(pid))
    }

    public static var systemWide: AXElement { AXElement(AXUIElementCreateSystemWide()) }

    public static func == (lhs: AXElement, rhs: AXElement) -> Bool { CFEqual(lhs.raw, rhs.raw) }
    public func hash(into hasher: inout Hasher) { hasher.combine(CFHash(raw)) }

    public var description: String { "AXElement(\(CFHash(raw)))" }

    // MARK: - Process

    public func pid() throws(AXFailure) -> pid_t {
        var pid: pid_t = 0
        let err = AXUIElementGetPid(raw, &pid)
        guard err == .success else { throw AXFailure(err, operation: "get pid") }
        return pid
    }

    /// Sets the IPC timeout for this element (seconds). 0 restores the global default (~6 s).
    public func setMessagingTimeout(_ seconds: Float) throws(AXFailure) {
        let err = AXUIElementSetMessagingTimeout(raw, seconds)
        guard err == .success else { throw AXFailure(err, operation: "set messaging timeout") }
    }

    // MARK: - Raw attribute access

    /// Returns the attribute value, or `nil` when the element has no value for it.
    public func value(_ attribute: String) throws(AXFailure) -> CFTypeRef? {
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(raw, attribute as CFString, &value)
        switch err {
        case .success: return value
        case .noValue: return nil
        default: throw AXFailure(err, operation: "get \(attribute)")
        }
    }

    public func setValue(_ value: CFTypeRef, for attribute: String) throws(AXFailure) {
        let err = AXUIElementSetAttributeValue(raw, attribute as CFString, value)
        guard err == .success else { throw AXFailure(err, operation: "set \(attribute)") }
    }

    /// Whether the attribute can be written. Errors (including unsupported) read as `false`.
    public func isSettable(_ attribute: String) -> Bool {
        var settable: DarwinBoolean = false
        let err = AXUIElementIsAttributeSettable(raw, attribute as CFString, &settable)
        return err == .success && settable.boolValue
    }

    public func attributeNames() throws(AXFailure) -> [String] {
        var names: CFArray?
        let err = AXUIElementCopyAttributeNames(raw, &names)
        guard err == .success else { throw AXFailure(err, operation: "list attributes") }
        return (names as? [String]) ?? []
    }

    public func actionNames() throws(AXFailure) -> [String] {
        var names: CFArray?
        let err = AXUIElementCopyActionNames(raw, &names)
        guard err == .success else { throw AXFailure(err, operation: "list actions") }
        return (names as? [String]) ?? []
    }

    public func perform(_ action: String) throws(AXFailure) {
        let err = AXUIElementPerformAction(raw, action as CFString)
        guard err == .success else { throw AXFailure(err, operation: "perform \(action)") }
    }

    // MARK: - Typed getters

    public func string(_ attribute: String) throws(AXFailure) -> String? {
        try value(attribute) as? String
    }

    public func bool(_ attribute: String) throws(AXFailure) -> Bool? {
        guard let value = try value(attribute) else { return nil }
        if CFGetTypeID(value) == CFBooleanGetTypeID() {
            return CFBooleanGetValue((value as! CFBoolean))
        }
        return (value as? NSNumber)?.boolValue
    }

    public func point(_ attribute: String) throws(AXFailure) -> CGPoint? {
        guard let axValue = try axValue(attribute, type: .cgPoint) else { return nil }
        var point = CGPoint.zero
        return AXValueGetValue(axValue, .cgPoint, &point) ? point : nil
    }

    public func size(_ attribute: String) throws(AXFailure) -> CGSize? {
        guard let axValue = try axValue(attribute, type: .cgSize) else { return nil }
        var size = CGSize.zero
        return AXValueGetValue(axValue, .cgSize, &size) ? size : nil
    }

    public func element(_ attribute: String) throws(AXFailure) -> AXElement? {
        guard let value = try value(attribute), CFGetTypeID(value) == AXUIElementGetTypeID() else {
            return nil
        }
        return AXElement(value as! AXUIElement)
    }

    public func elements(_ attribute: String) throws(AXFailure) -> [AXElement] {
        guard let value = try value(attribute), CFGetTypeID(value) == CFArrayGetTypeID() else {
            return []
        }
        let array = value as! [AnyObject]
        return array.compactMap { item in
            CFGetTypeID(item) == AXUIElementGetTypeID() ? AXElement(item as! AXUIElement) : nil
        }
    }

    private func axValue(_ attribute: String, type: AXValueType) throws(AXFailure) -> AXValue? {
        guard let value = try value(attribute), CFGetTypeID(value) == AXValueGetTypeID() else {
            return nil
        }
        let axValue = value as! AXValue
        return AXValueGetType(axValue) == type ? axValue : nil
    }

    // MARK: - Typed setters

    public func setBool(_ flag: Bool, for attribute: String) throws(AXFailure) {
        try setValue(flag ? kCFBooleanTrue : kCFBooleanFalse, for: attribute)
    }

    public func setPoint(_ point: CGPoint, for attribute: String) throws(AXFailure) {
        var point = point
        guard let value = AXValueCreate(.cgPoint, &point) else {
            throw AXFailure(.illegalArgument, operation: "encode \(attribute)")
        }
        try setValue(value, for: attribute)
    }

    public func setSize(_ size: CGSize, for attribute: String) throws(AXFailure) {
        var size = size
        guard let value = AXValueCreate(.cgSize, &size) else {
            throw AXFailure(.illegalArgument, operation: "encode \(attribute)")
        }
        try setValue(value, for: attribute)
    }

    // MARK: - Window conveniences

    /// Frame in global top-left coordinates, or `nil` if position or size is missing.
    public func frame() throws(AXFailure) -> CGRect? {
        guard let origin = try point(kAXPositionAttribute),
              let size = try size(kAXSizeAttribute)
        else { return nil }
        return CGRect(origin: origin, size: size)
    }

    /// Applies a frame as size → position → size (the order most window managers use:
    /// the first resize lets the move land on screen edges, the second fixes size
    /// changes the move clamped). Returns nothing: callers must re-read the frame,
    /// because apps can silently adjust it.
    public func setFrame(_ frame: CGRect) throws(AXFailure) {
        try setSize(frame.size, for: kAXSizeAttribute)
        try setPoint(frame.origin, for: kAXPositionAttribute)
        try setSize(frame.size, for: kAXSizeAttribute)
    }
}

/// Attribute names not exported as constants by the SDK.
public enum AXAttributeName {
    public static let fullScreen = "AXFullScreen"
    public static let enhancedUserInterface = "AXEnhancedUserInterface"
    public static let manualAccessibility = "AXManualAccessibility"
}
