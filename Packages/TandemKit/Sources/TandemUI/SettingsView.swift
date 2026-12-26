import AppKit
import SwiftUI
import TandemCore

/// Settings (⌘,): tab bar look and background tabs.
public struct SettingsView: View {
    @Bindable var appearance: TabBarAppearance
    /// Auto-minimize delay in minutes; nil = off (ADR-0012). Owned by the app.
    @Binding var autoMinimizeMinutes: Int?
    let autoMinimizeChoices: [Int]
    /// True = the original "stack" menu bar icon; false = the tabs glyph. Owned by the app.
    @Binding var classicMenuBarIcon: Bool
    /// ADR-0014: the green button on a grouped window fills the screen with the group. Owned by the app.
    @Binding var fullscreenFillsGroup: Bool
    /// ADR-0015: the control socket for tandemctl and AI agents (MCP). Owned by the app.
    @Binding var automationEnabled: Bool
    /// The command that registers the MCP server with Claude Code (nil = helpers not bundled).
    let mcpCommand: String?
    @State private var copied = false
    @State private var preview = SettingsView.makePreviewModel()

    public init(
        appearance: TabBarAppearance, autoMinimizeMinutes: Binding<Int?>, autoMinimizeChoices: [Int],
        classicMenuBarIcon: Binding<Bool> = .constant(false),
        fullscreenFillsGroup: Binding<Bool> = .constant(true),
        automationEnabled: Binding<Bool> = .constant(false),
        mcpCommand: String? = nil
    ) {
        self.appearance = appearance
        _autoMinimizeMinutes = autoMinimizeMinutes
        self.autoMinimizeChoices = autoMinimizeChoices
        _classicMenuBarIcon = classicMenuBarIcon
        _fullscreenFillsGroup = fullscreenFillsGroup
        _automationEnabled = automationEnabled
        self.mcpCommand = mcpCommand
    }

    public var body: some View {
        Form {
            Section {
                TabStripView(model: preview, icons: .shared, appearance: appearance)
                    .frame(height: appearance.barHeight)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
            } header: {
                Text("Preview")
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
                        .overlay {
                            if appearance.accent == .custom {
                                Circle().strokeBorder(.primary, lineWidth: 2).frame(width: 26, height: 26).allowsHitTesting(false)
                            }
                        }
                    }
                }

                Toggle("Tint the bar with the accent color", isOn: $appearance.tinted)
            }

            Section {
                Toggle("Full screen button fills the screen with the group", isOn: $fullscreenFillsGroup)
            } header: {
                Text("Groups")
            } footer: {
                Text("Native full screen moves a window to a desktop of its own, away from its group and tab bar. With this on, the group fills the screen instead and stays together.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Allow automation (command line and AI agents)", isOn: $automationEnabled)
                if automationEnabled, let mcpCommand {
                    LabeledContent("Claude Code") {
                        HStack(spacing: 6) {
                            Text(mcpCommand)
                                .font(.system(.caption, design: .monospaced))
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .textSelection(.enabled)
                            Button(copied ? "Copied" : "Copy") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(mcpCommand, forType: .string)
                                copied = true
                            }
                            .controlSize(.small)
                        }
                    }
                }
            } header: {
                Text("Automation")
            } footer: {
                Text("Lets tools on this Mac, under your user only, list windows and arrange groups through TandemTabs: the bundled tandemctl command and an MCP server for Claude and other agents. They can't type, click or read window contents. Off by default.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("Menu Bar") {
                Picker("Menu bar icon", selection: $classicMenuBarIcon) {
                    Label("Tabs", systemImage: "menubar.rectangle").labelStyle(.titleOnly).tag(false)
                    Label("Classic", systemImage: "rectangle.stack").labelStyle(.titleOnly).tag(true)
                }
                .pickerStyle(.segmented)
            }

            Section {
                Picker("Minimize background tabs", selection: $autoMinimizeMinutes) {
                    Text("Never").tag(Int?.none)
                    ForEach(autoMinimizeChoices, id: \.self) { minutes in
                        Text(minutes == 1 ? "After 1 minute" : "After \(minutes) minutes").tag(Int?.some(minutes))
                    }
                }
            } header: {
                Text("Background Tabs")
            } footer: {
                Text("A tab that stays unselected this long is minimized. Per group, right-click the tab bar to minimize background tabs right away.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func swatch(_ accent: TabBarAppearance.Accent) -> some View {
        let selected = appearance.accent == accent
        return Button {
            appearance.accent = accent
        } label: {
            Circle()
                .fill(appearance.color(for: accent))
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

/// The Settings window. TandemTabs is a menu-bar app, so opening it activates the app.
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

    public func show() {
        if window == nil {
            let hosting = NSHostingController(rootView: makeView())
            hosting.sizingOptions = .preferredContentSize
            let window = NSWindow(contentViewController: hosting)
            window.title = "TandemTabs Settings"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            self.window = window
        }
        guard let window else { return }
        if !window.isVisible {
            // Size to the SwiftUI content first, then center on the screen with the mouse, so
            // the window is not centered at its pre-layout size and then grown off-center.
            if let content = window.contentViewController?.view {
                content.layoutSubtreeIfNeeded()
                window.setContentSize(content.fittingSize)
            }
            let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
            if let visible = screen?.visibleFrame {
                let size = window.frame.size
                window.setFrameOrigin(NSPoint(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2 + visible.height * 0.08))
            } else {
                window.center()
            }
        }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }
}
