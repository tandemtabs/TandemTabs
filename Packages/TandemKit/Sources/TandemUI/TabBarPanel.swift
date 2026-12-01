import AppKit

/// The borderless, non-activating panel that hosts a group's tab bar (PROJECT_PLAN §3.3).
///
/// Clicking it never activates TandemTabs or takes keyboard focus from the managed app.
/// It becomes key only while `allowsKeyboardFocus` is true (keyboard navigation of the bar).
/// Create it with `TabBarPanel.make(contentRect:)`.
public final class TabBarPanel: NSPanel {
    /// When false (the default) the panel never becomes key, so clicks leave the keyboard with
    /// the managed app. Set it while the user navigates the bar with the keyboard.
    public var allowsKeyboardFocus = false

    public static func make(contentRect: NSRect = NSRect(x: 0, y: 0, width: 600, height: TabBarGeometry.barHeight)) -> TabBarPanel {
        let panel = TabBarPanel(
            contentRect: contentRect,
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: true
        )
        panel.becomesKeyOnlyIfNeeded = true
        panel.level = .normal
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = false
        panel.isReleasedWhenClosed = false
        panel.isMovable = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.animationBehavior = .none
        // `.transient`: Mission Control / Exposé hide the bar instead of showing it as a loose
        // strip next to the group's windows (owner test 2026-12-01). The bar is hidden whenever
        // focus leaves the group, so floating between Spaces never shows it on the wrong one.
        panel.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        // A borderless panel defaults to the "system dialog" subrole, which VoiceOver announces as
        // such; the bar is a floating panel.
        panel.setAccessibilityRole(.window)
        panel.setAccessibilitySubrole(.floatingWindow)
        panel.setAccessibilityLabel("Tab bar")
        return panel
    }

    override public var canBecomeKey: Bool { allowsKeyboardFocus }
    override public var canBecomeMain: Bool { false }
}
