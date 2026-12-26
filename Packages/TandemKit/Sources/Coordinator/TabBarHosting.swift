import AppKit
import CoreGraphics
import TandemCore
import TandemUI

/// One group's tab bar as the coordinator sees it. The AppKit implementation wraps a
/// `TabBarController`; tests use a recording fake.
@MainActor
public protocol TabBarHosting: AnyObject {
    /// Intents raised by the bar. The coordinator installs them right after creating the bar.
    var intents: TabBarIntents { get set }
    var isShown: Bool { get }
    /// Pushes the authoritative group and per-tab statuses to the bar.
    func update(group: WindowGroup, statuses: [GroupTab.ID: TabStatus])
    /// Positions the bar directly above `contentFrame` (global top-left) and shows it if hidden.
    func show(aboveContentFrame contentFrame: CGRect)
    func hide()
    /// The group is gone; release the bar.
    func close()
    /// Keeps the bar above every normal window while a tab switch is in flight (ADR-0005
    /// fallback), then returns it to the normal level.
    func setFloating(_ floating: Bool)
    /// Whether the group currently fills the screen (ADR-0010), for the bar's menu.
    func setFilled(_ filled: Bool)
    /// Gives the bar keyboard focus (M3 keyboard navigation). Escape hands focus back.
    func beginKeyboardNavigation()
    /// Drops the bar to the normal window level while it waits to hide (ADR-0013), so the
    /// windows of the app the user switched to cover it at once.
    func lowerLevel()
}

public extension TabBarHosting {
    func setFloating(_ floating: Bool) {}
    func setFilled(_ filled: Bool) {}
    func beginKeyboardNavigation() {}
    func lowerLevel() {}
}

/// Orders a group's bar directly above a foreign window (ADR-0005). Separate from
/// `TabBarHosting` so the ordering call and its retry schedule are testable.
@MainActor
public protocol TabBarOrdering {
    func orderBar(_ bar: any TabBarHosting, above window: WindowIdentifier)
}

// MARK: - AppKit implementation

/// The real tab bar: a `TabBarController` (non-activating `TabBarPanel` + SwiftUI strip).
@MainActor
public final class AppKitTabBarHost: TabBarHosting {
    public let controller: TabBarController
    private let primaryScreenHeight: @MainActor () -> CGFloat

    public init(
        group: WindowGroup,
        primaryScreenHeight: @escaping @MainActor () -> CGFloat = { NSScreen.screens.first?.frame.maxY ?? 0 }
    ) {
        controller = TabBarController(viewModel: TabBarViewModel(group: group))
        self.primaryScreenHeight = primaryScreenHeight
    }

    public var panel: TabBarPanel { controller.panel }

    public var intents: TabBarIntents {
        get { controller.viewModel.intents }
        set {
            // Keep the controller's keyboard-navigation hook (it resigns the panel's key status).
            let controllerEnd = controller.viewModel.intents.endKeyboardNavigation
            var updated = newValue
            let coordinatorEnd = newValue.endKeyboardNavigation
            updated.endKeyboardNavigation = {
                controllerEnd()
                coordinatorEnd()
            }
            controller.viewModel.intents = updated
        }
    }

    public var isShown: Bool { panel.isVisible }

    public func update(group: WindowGroup, statuses: [GroupTab.ID: TabStatus]) {
        controller.viewModel.apply(group: group, statuses: statuses)
    }

    public func show(aboveContentFrame contentFrame: CGRect) {
        let frame = TabBarGeometry.panelFrame(
            forContentFrame: contentFrame, barHeight: TabBarAppearance.shared.barHeight, primaryScreenHeight: primaryScreenHeight()
        )
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        // Floating while shown (ADR-0005, revised): at the normal level, every click inside the
        // active app raised its window above the bar until the ordering retries caught up, so the
        // bar flickered on each click. The bar is only shown while its group's window is the
        // focused window, so floating never puts it over an unrelated app.
        if panel.level != .floating { panel.level = .floating }
        if !panel.isVisible { panel.orderFront(nil) }
    }

    public func hide() {
        if panel.isVisible { controller.hide() }
        if panel.level != .normal { panel.level = .normal }
    }

    public func lowerLevel() {
        if panel.level != .normal { panel.level = .normal }
    }

    /// The bar already floats whenever it is shown; nothing extra to do during switches.
    public func setFloating(_ floating: Bool) {}

    public func beginKeyboardNavigation() {
        controller.beginKeyboardNavigation()
    }

    public func setFilled(_ filled: Bool) {
        if controller.viewModel.isFilled != filled { controller.viewModel.isFilled = filled }
    }

    public func close() {
        controller.hide()
        panel.close()
    }
}

/// Orders the panel above the window by its CGWindowID (`order(.above, relativeTo:)`, E6).
/// Without a CGWindowID (PrivateBridge disabled) it falls back to `orderFront`, which is
/// acceptable because the bar is only shown while a member of its group is frontmost.
@MainActor
public struct AppKitTabBarOrdering: TabBarOrdering {
    public init() {}

    public func orderBar(_ bar: any TabBarHosting, above window: WindowIdentifier) {
        guard let host = bar as? AppKitTabBarHost, host.panel.isVisible else { return }
        if let windowNumber = window.cgWindowID {
            host.panel.order(.above, relativeTo: Int(windowNumber))
        } else {
            host.panel.orderFront(nil)
        }
    }
}
