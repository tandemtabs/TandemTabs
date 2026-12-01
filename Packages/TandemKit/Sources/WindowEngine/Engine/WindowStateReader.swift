import ApplicationServices
import CoreGraphics
import TandemCore

/// Reads `RawWindowState` from an AX window, failing fast. Unlike the spike-grade
/// `AXWindowInspector`, which records every error and keeps going, this throws on the first
/// failure that makes further reads pointless (timeout, element gone, permission revoked),
/// so a hung app costs one messaging timeout per operation, not one per attribute.
enum WindowStateReader {
    /// Errors that end the read. Everything else (unsupported, no value, generic failure)
    /// reads as "no value".
    static func isFatal(_ failure: AXFailure) -> Bool {
        failure.isTimeoutLike || failure.isElementGone || failure.isPermissionDenied
    }

    static func optional<T>(_ body: () throws(AXFailure) -> T?) throws(AXFailure) -> T? {
        do { return try body() } catch {
            if isFatal(error) { throw error }
            return nil
        }
    }

    static func read(_ window: AXElement, includeCapabilities: Bool) throws(AXFailure) -> RawWindowState {
        let role = try optional { () throws(AXFailure) in try window.string(kAXRoleAttribute) }
        let subrole = try optional { () throws(AXFailure) in try window.string(kAXSubroleAttribute) }
        let title = try optional { () throws(AXFailure) in try window.string(kAXTitleAttribute) }
        let frame = try optional { () throws(AXFailure) in try window.frame() }
        let minimized = try optional { () throws(AXFailure) in try window.bool(kAXMinimizedAttribute) } ?? false
        let fullscreen = try optional { () throws(AXFailure) in try window.bool(AXAttributeName.fullScreen) } ?? false
        var capabilities: WindowCapabilities?
        if includeCapabilities {
            let actions = try optional { () throws(AXFailure) in try window.actionNames() } ?? []
            let closeButton = try optional { () throws(AXFailure) in try window.element(kAXCloseButtonAttribute) }
            capabilities = AXWindowInspector.capabilities(
                positionSettable: window.isSettable(kAXPositionAttribute),
                sizeSettable: window.isSettable(kAXSizeAttribute),
                minimizedSettable: window.isSettable(kAXMinimizedAttribute),
                actions: actions,
                hasCloseButton: closeButton != nil
            )
        }
        return RawWindowState(
            role: role, subrole: subrole, title: title, frame: frame,
            isMinimized: minimized, isFullscreen: fullscreen, capabilities: capabilities
        )
    }

    /// `true` while the element still exists. Native tabs that are not selected stay valid
    /// (E9); a closed window answers `kAXErrorInvalidUIElement`.
    static func isValid(_ element: AXElement) throws(AXFailure) -> Bool {
        do {
            _ = try element.value(kAXRoleAttribute)
            return true
        } catch {
            if error.isElementGone { return false }
            if isFatal(error) { throw error }
            return true
        }
    }
}
