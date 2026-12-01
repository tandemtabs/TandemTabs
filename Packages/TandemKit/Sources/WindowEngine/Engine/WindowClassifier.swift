import ApplicationServices
import CoreGraphics
import TandemCore

/// Attribute values read from one AX window element. Every field is optional because apps
/// may not answer; `nil` means "no value / unsupported", never "failed" (failures throw).
public struct RawWindowState: Sendable, Equatable {
    public var role: String?
    public var subrole: String?
    public var title: String?
    public var frame: CGRect?
    public var isMinimized: Bool
    public var isFullscreen: Bool
    /// `nil` when capabilities were not read (cheap refresh).
    public var capabilities: WindowCapabilities?

    public init(
        role: String?, subrole: String?, title: String?, frame: CGRect?,
        isMinimized: Bool = false, isFullscreen: Bool = false, capabilities: WindowCapabilities? = nil
    ) {
        self.role = role
        self.subrole = subrole
        self.title = title
        self.frame = frame
        self.isMinimized = isMinimized
        self.isFullscreen = isFullscreen
        self.capabilities = capabilities
    }
}

/// Decides which AX windows the engine reports (ADR-0009). Pure, unit tested.
public enum WindowClassifier {
    public static let standardSubrole = kAXStandardWindowSubrole as String
    public static let dialogSubrole = kAXDialogSubrole as String
    public static let windowRole = kAXWindowRole as String
    public static let finderBundleID = "com.apple.finder"

    public enum Exclusion: String, Sendable, Equatable {
        /// Finder lists the Desktop as an `AXScrollArea` in `AXWindows` (E1).
        case finderDesktop
        /// Role is not `AXWindow` (or is missing).
        case notAWindow
        /// Sheets, panels, floating windows, system dialogs, `AXUnknown` (not ready yet)…
        case nonStandardSubrole
    }

    public enum Classification: Sendable, Equatable {
        /// Reported to the coordinator. `stateMasked` is true when the raw subrole was not
        /// `AXStandardWindow` only because the window is minimized or its app is hidden.
        case groupable(stateMasked: Bool)
        case excluded(Exclusion)

        public var isGroupable: Bool {
            if case .groupable = self { return true }
            return false
        }
    }

    /// ADR-0009 §1: state (minimized, app hidden) is classified **before** the subrole filter,
    /// because macOS reports both as `AXDialog`. A window once seen as standard keeps that
    /// classification while minimized or hidden.
    public static func classify(
        _ state: RawWindowState, appIsHidden: Bool, previouslyStandard: Bool, bundleIdentifier: String?
    ) -> Classification {
        if bundleIdentifier == finderBundleID, state.role == kAXScrollAreaRole as String {
            return .excluded(.finderDesktop)
        }
        guard state.role == windowRole else { return .excluded(.notAWindow) }
        if state.subrole == standardSubrole { return .groupable(stateMasked: false) }
        let masked = state.isMinimized || appIsHidden
        if masked, previouslyStandard || state.subrole == dialogSubrole || state.subrole == nil {
            return .groupable(stateMasked: true)
        }
        return .excluded(.nonStandardSubrole)
    }

    /// Builds the descriptor the engine reports. A state-masked window is reported with the
    /// subrole `AXStandardWindow` (what it is when visible), so consumers that filter on
    /// `WindowDescriptor.isStandardWindow` do not drop minimized members.
    public static func descriptor(
        id: WindowIdentifier, state: RawWindowState, classification: Classification,
        app: AppInfo, capabilities: WindowCapabilities, windowIndex: Int?
    ) -> WindowDescriptor {
        var subrole = state.subrole
        if case .groupable(stateMasked: true) = classification { subrole = standardSubrole }
        return WindowDescriptor(
            id: id,
            bundleIdentifier: app.bundleIdentifier,
            appName: app.name,
            title: state.title ?? "",
            frame: state.frame ?? .zero,
            role: state.role ?? "",
            subrole: subrole,
            isMinimized: state.isMinimized,
            isFullscreen: state.isFullscreen,
            capabilities: capabilities,
            windowIndex: windowIndex
        )
    }
}
