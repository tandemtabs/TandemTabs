import AppKit
import SwiftUI
import TandemCore

/// Settings (⌘,), in three toolbar panes so none is taller than a small screen:
/// General (tab bar look, menu bar icon), Groups (full screen, background tabs), Automation.
public struct SettingsView: View {
    public enum Pane: String, CaseIterable, Sendable {
        case general, groups, automation
        public var title: String { rawValue.capitalized }
        public var symbol: String {
            switch self {
            case .general: "gearshape"
            case .groups: "rectangle.stack"
            case .automation: "terminal"
            }
        }
    }

    @Bindable var appearance: TabBarAppearance
    /// Auto-minimize delay in minutes; nil = off (ADR-0012). Owned by the app.
    @Binding var autoMinimizeMinutes: Int?
    let autoMinimizeChoices: [Int]
    /// True = the original "stack" menu bar icon; false = the tabs glyph. Owned by the app.
    @Binding var classicMenuBarIcon: Bool
    /// Background tabs minimized as soon as they are left (one window per group in Mission Control).
    @Binding var oneWindowInMissionControl: Bool
    /// ADR-0014: the green button on a grouped window fills the screen with the group. Owned by the app.
    @Binding var fullscreenFillsGroup: Bool
    /// ADR-0015: the control socket for tandemctl and AI agents (MCP). Owned by the app.
    @Binding var automationEnabled: Bool
    /// The command that registers the MCP server with Claude Code (nil = helpers not bundled).
    let mcpCommand: String?
    var pane: Pane = .general

    // Local mirrors: the app's bindings read plain stored values that SwiftUI cannot observe,
    // so controls redraw from these and write through to the bindings.
    @State private var minutes: Int?
    @State private var classicIcon: Bool
    @State private var fillsGroup: Bool
    @State private var oneWindow: Bool
    @State private var automation: Bool
    @State private var copied = false
    @State private var preview = SettingsView.makePreviewModel()

    public init(
        appearance: TabBarAppearance, autoMinimizeMinutes: Binding<Int?>, autoMinimizeChoices: [Int],
        classicMenuBarIcon: Binding<Bool> = .constant(false),
        oneWindowInMissionControl: Binding<Bool> = .constant(true),
        fullscreenFillsGroup: Binding<Bool> = .constant(true),
        automationEnabled: Binding<Bool> = .constant(false),
        mcpCommand: String? = nil
    ) {
        self.appearance = appearance
        _autoMinimizeMinutes = autoMinimizeMinutes
        self.autoMinimizeChoices = autoMinimizeChoices
        _classicMenuBarIcon = classicMenuBarIcon
        _fullscreenFillsGroup = fullscreenFillsGroup
        _oneWindowInMissionControl = oneWindowInMissionControl
        _oneWindow = State(initialValue: oneWindowInMissionControl.wrappedValue)
        _automationEnabled = automationEnabled
        self.mcpCommand = mcpCommand
        _minutes = State(initialValue: autoMinimizeMinutes.wrappedValue)
        _classicIcon = State(initialValue: classicMenuBarIcon.wrappedValue)
        _fillsGroup = State(initialValue: fullscreenFillsGroup.wrappedValue)
        _automation = State(initialValue: automationEnabled.wrappedValue)
    }

    /// The same settings showing another pane.
    public func showing(_ pane: Pane) -> SettingsView {
        var copy = self
        copy.pane = pane
        return copy
    }

    public var body: some View {
        Form {
            switch pane {
            case .general: general
            case .groups: groups
            case .automation: automationPane
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .frame(width: 500)
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: minutes) { _, value in autoMinimizeMinutes = value }
        .onChange(of: classicIcon) { _, value in classicMenuBarIcon = value }
        .onChange(of: fillsGroup) { _, value in fullscreenFillsGroup = value }
        .onChange(of: oneWindow) { _, value in oneWindowInMissionControl = value }
        .onChange(of: automation) { _, value in automationEnabled = value }
    }

    @ViewBuilder
    private var general: some View {
        Section {
            TabStripView(model: preview, icons: .shared, appearance: appearance)
                .frame(height: appearance.barHeight)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
        }

        Section("Tab Bar") {
            Picker("Size", selection: $appearance.size) {
                ForEach(TabBarAppearance.Size.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)

            Picker("Tab width", selection: $appearance.tabWidth) {
                ForEach(TabBarAppearance.TabWidth.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)

            LabeledContent("Accent color") {
                HStack(spacing: 8) {
                    ForEach(TabBarAppearance.Accent.allCases.filter { $0 != .custom }) { accent in
                        swatch(accent)
                    }
                    ColorPicker("Custom", selection: Binding(
                        get: { appearance.customColor.color },
                        set: { appearance.customColor = .init($0); appearance.accent = .custom }
                    ), supportsOpacity: false)
                    .labelsHidden()
                    .help("Custom color")
                    .accessibilityLabel("Custom color")
                    .opacity(appearance.accent == .custom ? 1 : 0.55)
                }
            }

            Toggle("Tint the bar with the accent color", isOn: $appearance.tinted)
        }

        Section("Menu Bar") {
            Picker("Menu bar icon", selection: $classicIcon) {
                Text("Tabs").tag(false)
                Text("Classic").tag(true)
            }
            .pickerStyle(.segmented)
        }
    }

    @ViewBuilder
    private var groups: some View {
        Section {
            Toggle("Show one window per group in Mission Control", isOn: $oneWindow)
        } footer: {
            footer("Tabs you leave are put away at once, so Mission Control shows mostly each group's current tab. An app whose windows are all background tabs is hidden, which is instant. Nothing is minimized: a window whose app is also in use stays behind the current tab. Per group, right-click the tab bar to minimize background tabs instead.")
        }

        Section {
            Toggle("Full screen button fills the screen with the group", isOn: $fillsGroup)
        } footer: {
            footer("Native full screen moves a window to a desktop of its own, away from its group and tab bar. With this on, the group fills the screen instead and stays together.")
        }

        Section {
            Picker("Minimize background tabs", selection: $minutes) {
                Text("Never").tag(Int?.none)
                ForEach(autoMinimizeChoices, id: \.self) { minutes in
                    Text(minutes == 1 ? "After 1 minute" : "After \(minutes) minutes").tag(Int?.some(minutes))
                }
            }
            .disabled(oneWindow) // already minimized right away
        } footer: {
            footer("A tab that stays unselected this long is minimized. Per group, right-click the tab bar to minimize background tabs right away.")
        }

        Section {
            LabeledContent("Side by side", value: "⌃⌥S")
            LabeledContent("Fill screen", value: "⌃⌥F")
        } footer: {
            footer("Side by side shows the current tab next to the previous one. Right-click any tab for more.")
        }
    }

    @ViewBuilder
    private var automationPane: some View {
        Section {
            Toggle("Allow automation (command line and AI agents)", isOn: $automation)
            if automation, let mcpCommand {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Add to Claude Code")
                    HStack(spacing: 6) {
                        Text(mcpCommand)
                            .font(.system(.caption, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button(copied ? "Copied" : "Copy") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(mcpCommand, forType: .string)
                            copied = true
                        }
                        .controlSize(.small)
                    }
                }
            }
        } footer: {
            footer("Lets tools on this Mac, under your user only, list windows and arrange groups through TandemTabs: the bundled tandemctl command and an MCP server for Claude and other agents. They can't type, click or read window contents. Off by default.")
        }
    }

    private func footer(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func swatch(_ accent: TabBarAppearance.Accent) -> some View {
        let selected = appearance.accent == accent
        return Button {
            appearance.accent = accent
        } label: {
            Group {
                if accent == .system {
                    // Like System Settings' "Multicolor": follows the Mac's accent color.
                    Circle().fill(AngularGradient(colors: [.red, .orange, .yellow, .green, .blue, .purple, .pink, .red], center: .center))
                } else {
                    Circle().fill(appearance.color(for: accent))
                }
            }
                .frame(width: 20, height: 20)
                .overlay { Circle().strokeBorder(.primary.opacity(selected ? 1 : 0.15), lineWidth: selected ? 2 : 1).padding(selected ? -3 : 0) }
        }
        .buttonStyle(.plain)
        .help(accent.title)
        .accessibilityLabel(accent.title)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    static func makePreviewModel() -> TabBarViewModel {
        let samples: [(String, String, String)] = [
            ("com.apple.Safari", "Safari", "TandemTabs: Tab together windows"),
            ("com.apple.Terminal", "Terminal", "zsh"),
            ("com.apple.TextEdit", "TextEdit", "Notes.txt"),
        ]
        let tabs = samples.map { bundle, app, title in
            GroupTab(reference: WindowReference(bundleIdentifier: bundle, appDisplayName: app, lastKnownTitle: title))
        }
        return TabBarViewModel(group: WindowGroup(tabs: tabs, activeTabID: tabs[0].id))
    }
}

/// The Settings window: a standard toolbar-tab window (General / Groups / Automation). Each pane
/// sizes the window to its content, and the window is always kept on the screen.
/// TandemTabs is a menu-bar app, so opening it activates the app.
/// The window is kept after it closes and reused. Measured over 12 open/close cycles: the first
/// open costs ~19 MB either way (mostly SwiftUI form controls); releasing the window on close
/// saved nothing and crept up ~6 MB more than keeping it (31.1 vs 27.6 MB).
@MainActor
public final class SettingsWindowController {
    private(set) var window: NSWindow?
    private let makeView: @MainActor () -> SettingsView

    public init(makeView: @escaping @MainActor () -> SettingsView) {
        self.makeView = makeView
    }

    public func show(_ pane: SettingsView.Pane? = nil) {
        if window == nil {
            let tabs = SettingsTabViewController()
            let view = makeView()
            for pane in SettingsView.Pane.allCases {
                let hosting = NSHostingController(rootView: view.showing(pane))
                hosting.sizingOptions = .preferredContentSize
                hosting.title = pane.title
                let item = NSTabViewItem(viewController: hosting)
                item.label = pane.title
                item.image = NSImage(systemSymbolName: pane.symbol, accessibilityDescription: pane.title)
                tabs.addTabViewItem(item)
            }
            let window = NSWindow(contentViewController: tabs)
            window.styleMask = [.titled, .closable]
            window.toolbarStyle = .preference
            window.isReleasedWhenClosed = false
            window.title = SettingsView.Pane.general.title
            self.window = window
        }
        guard let window, let tabs = window.contentViewController as? SettingsTabViewController else { return }
        if let pane, let index = SettingsView.Pane.allCases.firstIndex(of: pane) { tabs.selectedTabViewItemIndex = index }
        if !window.isVisible {
            tabs.fitWindow(animated: false)
            let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
            if let visible = screen?.visibleFrame {
                let size = window.frame.size
                let origin = NSPoint(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2 + visible.height * 0.08)
                window.setFrameOrigin(origin)
                SettingsTabViewController.keepOnScreen(window)
            } else {
                window.center()
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }
}

/// Toolbar tabs that resize the window to the selected pane (keeping its top edge in place).
@MainActor
final class SettingsTabViewController: NSTabViewController {
    override init(nibName: NSNib.Name?, bundle: Bundle?) {
        super.init(nibName: nibName, bundle: bundle)
        tabStyle = .toolbar
        transitionOptions = [.allowUserInteraction]
        canPropagateSelectedChildViewControllerTitle = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        super.tabView(tabView, didSelect: tabViewItem)
        fitWindow(animated: view.window?.isVisible == true)
    }

    func fitWindow(animated: Bool) {
        guard let window = view.window, let content = tabView.selectedTabViewItem?.viewController?.view else { return }
        content.layoutSubtreeIfNeeded()
        let size = content.fittingSize
        guard size.width > 0, size.height > 0 else { return }
        var frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: size))
        frame.origin = NSPoint(x: window.frame.minX, y: window.frame.maxY - frame.height)
        window.setFrame(frame, display: true, animate: animated)
        Self.keepOnScreen(window)
    }

    /// The title bar must stay reachable: never above the visible top, never below the bottom.
    static func keepOnScreen(_ window: NSWindow) {
        guard let visible = (window.screen ?? NSScreen.main)?.visibleFrame else { return }
        var frame = window.frame
        if frame.height > visible.height { frame.size.height = visible.height }
        frame.origin.y = min(max(frame.minY, visible.minY), visible.maxY - frame.height)
        frame.origin.x = min(max(frame.minX, visible.minX), visible.maxX - frame.width)
        if frame != window.frame { window.setFrame(frame, display: true) }
    }
}
