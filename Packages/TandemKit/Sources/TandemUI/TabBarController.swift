import AppKit
import SwiftUI
import TandemCore

/// Owns one group's `TabBarPanel` and its SwiftUI content, and installs the default
/// confirmation and rename prompts on the view model.
@MainActor
public final class TabBarController {
    public let viewModel: TabBarViewModel
    public let panel: TabBarPanel
    private let hostingView: NSHostingView<TabStripView>
    private let icons: AppIconProvider

    public init(viewModel: TabBarViewModel, icons: AppIconProvider = .shared) {
        self.viewModel = viewModel
        panel = TabBarPanel.make()
        self.icons = icons
        hostingView = NSHostingView(rootView: TabStripView(model: viewModel, icons: icons))
        hostingView.sizingOptions = []
        panel.contentView = hostingView

        viewModel.confirmCloseWindow = { [weak panel] item in
            Self.confirmClose(item, attachedTo: panel)
        }
        viewModel.promptForGroupName = { current in
            Self.promptForName(current)
        }
        viewModel.presentWindowPicker = { [weak self] items in
            self?.showWindowPicker(items)
        }
        let previousEnd = viewModel.intents.endKeyboardNavigation
        viewModel.intents.endKeyboardNavigation = { [weak self] in
            self?.resignKeyboardFocus()
            previousEnd()
        }
    }

    /// Positions the bar directly above `contentFrame` (global top-left coordinates) and shows it.
    public func show(aboveContentFrame contentFrame: CGRect) {
        let height = NSScreen.screens.first?.frame.maxY ?? 0
        panel.setFrame(TabBarGeometry.panelFrame(
            forContentFrame: contentFrame, barHeight: TabBarAppearance.shared.barHeight, primaryScreenHeight: height
        ), display: true)
        panel.orderFront(nil)
    }

    /// Positions the bar at an explicit AppKit frame and shows it.
    public func show(panelFrame: NSRect) {
        panel.setFrame(panelFrame, display: true)
        panel.orderFront(nil)
    }

    public func hide() {
        resignKeyboardFocus()
        panel.orderOut(nil)
    }

    /// Gives the bar keyboard focus (for example from a "focus tab bar" hotkey). Escape ends it.
    public func beginKeyboardNavigation() {
        panel.allowsKeyboardFocus = true
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(hostingView)
        viewModel.isKeyboardNavigating = true
    }

    /// Pops up the native window picker below the "+" button. `popUp` tracks the menu
    /// synchronously, so the picker object only needs to live for this call.
    func showWindowPicker(_ items: [WindowPickerItem]) {
        let picker = WindowPickerMenu(icons: icons) { [weak viewModel] item in
            viewModel?.addWindow(item)
        }
        let menu = picker.makeMenu(items: items)
        let bounds = hostingView.bounds
        // Strip coordinates have a top-left origin; fall back to the bar's trailing edge.
        let anchor = viewModel.addButtonFrame ?? CGRect(x: bounds.maxX - 28, y: 0, width: 28, height: bounds.height)
        let bottom = hostingView.isFlipped ? anchor.maxY : bounds.height - anchor.maxY
        withExtendedLifetime(picker) {
            _ = menu.popUp(positioning: nil, at: NSPoint(x: anchor.minX, y: bottom), in: hostingView)
        }
    }

    private func resignKeyboardFocus() {
        viewModel.isKeyboardNavigating = false
        panel.allowsKeyboardFocus = false
        if panel.isKeyWindow { panel.resignKey() }
    }

    // MARK: Default prompts

    private static func confirmClose(_ item: TabItem, attachedTo panel: NSPanel?) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Close “\(item.displayTitle)”?"
        alert.informativeText = "This closes the real \(item.appName) window. The app may ask you to save changes. "
            + "To keep the window open, use Remove from Group instead."
        alert.addButton(withTitle: "Close Window")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        return alert.runModal() == .alertFirstButtonReturn
    }

    private static func promptForName(_ current: String?) -> String? {
        let alert = NSAlert()
        alert.messageText = "Rename Group"
        alert.informativeText = "Leave empty to remove the name."
        let field = NSTextField(string: current ?? "")
        field.placeholderString = "Group name"
        field.frame = NSRect(x: 0, y: 0, width: 240, height: 22)
        field.setAccessibilityLabel("Group name")
        alert.accessoryView = field
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        NSApp.activate()
        return alert.runModal() == .alertFirstButtonReturn ? field.stringValue : nil
    }
}
