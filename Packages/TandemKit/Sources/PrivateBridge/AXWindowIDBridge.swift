// The ONLY place private symbols may be used (ADR-0002).
// Owner: Window Platform (docs/agents/window-platform.md).

import ApplicationServices
import CoreGraphics
import Darwin
import Foundation

/// Bridge to private macOS symbols, loaded at runtime with `dlsym` so a missing
/// symbol degrades to `nil` instead of failing to link.
///
/// Kill-switch: `defaults write <bundle-id> TandemTabsDisablePrivateBridge -bool YES`
/// (or `-TandemTabsDisablePrivateBridge YES` as a launch argument). Callers must fall
/// back to the public pid + frame matcher when this returns `nil`.
public enum PrivateBridge {
    /// User-default key that disables every private symbol in this module.
    public static let killSwitchDefaultsKey = "TandemTabsDisablePrivateBridge"

    /// `AXError _AXUIElementGetWindow(AXUIElementRef, CGWindowID *)`
    typealias GetWindowFunction = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError

    /// Function pointers are immutable after load, so sharing them is safe.
    private struct Symbols: @unchecked Sendable {
        let getWindow: GetWindowFunction?
    }

    private static let symbols: Symbols = {
        // RTLD_DEFAULT is a macro ((void *)-2) and is not imported into Swift.
        let rtldDefault = UnsafeMutableRawPointer(bitPattern: -2)
        guard let raw = dlsym(rtldDefault, "_AXUIElementGetWindow") else {
            return Symbols(getWindow: nil)
        }
        return Symbols(getWindow: unsafeBitCast(raw, to: GetWindowFunction.self))
    }()

    /// True when the user disabled private APIs with the kill-switch default.
    public static var isDisabledByUser: Bool {
        UserDefaults.standard.bool(forKey: killSwitchDefaultsKey)
    }

    /// True when `_AXUIElementGetWindow` resolved in this process.
    public static var isSymbolLoaded: Bool { symbols.getWindow != nil }

    /// True when `windowID(for:)` can return a value.
    public static var isAvailable: Bool { isSymbolLoaded && !isDisabledByUser }

    /// The `CGWindowID` backing an AX window element, or `nil` when the bridge is
    /// disabled, the symbol is missing, the call fails, or the element has no window.
    public static func windowID(for element: AXUIElement) -> CGWindowID? {
        guard !isDisabledByUser, let getWindow = symbols.getWindow else { return nil }
        var windowID = CGWindowID(0)
        let result = getWindow(element, &windowID)
        guard result == .success, windowID != 0 else { return nil }
        return windowID
    }
}
