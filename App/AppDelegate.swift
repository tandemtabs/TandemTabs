import AppKit
import ApplicationServices
import Coordinator
import TandemUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private lazy var app = AppCoordinator()
    /// Target of the "Add Window to Group" submenu items; rebuilt each time the menu opens.
    private var windowPicker: WindowPickerMenu?
    #if DEBUG
    private lazy var playground = UIPlaygroundController()
    #endif

    private var terminationSource: DispatchSourceSignal?
    private var isTerminating = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = StatusIcon.make()
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
        app.onMenuBarIconChanged = { [weak self] in self?.statusItem?.button?.image = StatusIcon.make() }
        // `kill` / logout scripts send SIGTERM: quit the normal way so groups are saved and
        // windows get their original frames back.
        // The handler runs off the main queue and hands over through the run loop: calling
        // `terminate` from inside a main-queue callout deadlocked, because the shutdown task
        // (also on the main queue) could never run while `terminate` waited for it.
        signal(SIGTERM, SIG_IGN)
        let terminate = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .global(qos: .userInitiated))
        terminate.setEventHandler { RunLoop.main.perform { MainActor.assumeIsolated { NSApp.terminate(nil) } } }
        terminate.resume()
        terminationSource = terminate

        app.onNoticesChanged = { [weak self] in self?.updateStatusTooltip() }
        app.start()

        #if DEBUG
        // `-TTOpenPlayground YES` opens the UI Playground at launch (used for screenshots).
        if UserDefaults.standard.bool(forKey: "TTOpenPlayground") {
            playground.show()
        }
        switch UserDefaults.standard.string(forKey: "TTAppearance") {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: break
        }
        if let path = UserDefaults.standard.string(forKey: "TTSnapshotPath") {
            playground.show()
            Task { @MainActor [playground] in
                try? await Task.sleep(for: .seconds(2))
                await playground.writeSnapshot(to: URL(fileURLWithPath: path))
                NSApp.terminate(nil)
            }
        }
        #endif
    }

    /// Flushes the debounced state save before quitting (§5.3).
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !isTerminating else { return .terminateLater }
        isTerminating = true
        Task { @MainActor in
            // A hung app must not keep TandemTabs from quitting: give the shutdown 3 s.
            var replied = false
            let reply = { @MainActor in
                guard !replied else { return }
                replied = true
                sender.reply(toApplicationShouldTerminate: true)
            }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(3))
                reply()
            }
            await self.app.shutdown()
            reply()
        }
        return .terminateLater
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        menu.addItem(withTitle: "TandemTabs \(version)", action: nil, keyEquivalent: "")
        menu.addItem(.separator())

        let newGroup = menu.addItem(withTitle: "New Group from Front Window", action: #selector(newGroup), keyEquivalent: "t")
        newGroup.keyEquivalentModifierMask = [.control, .option]
        menu.addItem(addWindowItem())
        let target = app.coordinator.currentGroupID
        let filled = target.map(app.coordinator.isFilled) ?? false
        let fill = menu.addItem(withTitle: filled ? "Restore Group Size" : "Fill Screen with Group",
                                action: #selector(toggleFillScreen), keyEquivalent: "f")
        fill.keyEquivalentModifierMask = [.control, .option]
        fill.isEnabled = target != nil
        let split = target.map(app.coordinator.isSplit) ?? false
        let sideBySide = menu.addItem(withTitle: split ? "End Side by Side" : "Show Side by Side",
                                      action: #selector(toggleSideBySide), keyEquivalent: "s")
        sideBySide.keyEquivalentModifierMask = [.control, .option]
        sideBySide.isEnabled = target.flatMap { app.coordinator.workspace.group(withID: $0) }.map { $0.tabs.count >= 2 } ?? false
        let focused = app.coordinator.focusedWindow
        let inPiP = focused.map(app.coordinator.isInPictureInPicture) ?? false
        let pip = menu.addItem(withTitle: inPiP ? "Close Picture in Picture" : "Picture in Picture",
                               action: #selector(togglePictureInPicture), keyEquivalent: "p")
        pip.keyEquivalentModifierMask = [.control, .option]
        pip.isEnabled = focused != nil
        let pipCount = app.coordinator.pictureInPictureWindows.count
        if pipCount > 0 {
            menu.addItem(withTitle: pipCount == 1 ? "Close the Picture in Picture Panel" : "Close All \(pipCount) Picture in Picture Panels",
                         action: #selector(closeAllPictureInPicture), keyEquivalent: "")
        }
        menu.addItem(autoMinimizeItem())
        let ungroup = menu.addItem(withTitle: "Ungroup All", action: #selector(ungroupAll), keyEquivalent: "")
        ungroup.isEnabled = !app.coordinator.workspace.groups.isEmpty
        menu.autoenablesItems = false

        if let latest = app.coordinator.notices.last {
            menu.addItem(.separator())
            let recent = NSMenuItem(title: "Recent Issues", action: nil, keyEquivalent: "")
            let submenu = NSMenu()
            for notice in app.coordinator.notices.suffix(10).reversed() {
                let entry = NSMenuItem(title: notice.message, action: nil, keyEquivalent: "")
                entry.image = NSImage(systemSymbolName: Self.symbol(for: notice.severity), accessibilityDescription: nil)
                submenu.addItem(entry)
            }
            recent.submenu = submenu
            menu.addItem(withTitle: latest.message, action: nil, keyEquivalent: "").isEnabled = false
            menu.addItem(recent)
        }

        menu.addItem(.separator())
        if app.isAutomationOn {
            let actions = app.automationActions
            menu.addItem(withTitle: actions == 0 ? "Automation: On" : "Automation: On (\(actions) change\(actions == 1 ? "" : "s"))",
                         action: nil, keyEquivalent: "").isEnabled = false
        }
        let record = menu.addItem(withTitle: "Record Diagnostics", action: #selector(toggleDiagnostics), keyEquivalent: "")
        record.state = app.isRecordingDiagnostics ? .on : .off
        record.toolTip = "Logs window events and timings (never window titles) to a local file, to track down glitches."
        if app.isRecordingDiagnostics || FileManager.default.fileExists(atPath: DiagnosticsRecorder.defaultFileURL.path) {
            menu.addItem(withTitle: "Show Diagnostics Log in Finder", action: #selector(revealDiagnostics), keyEquivalent: "")
        }
        if app.isTrusted {
            menu.addItem(withTitle: "Accessibility: Granted", action: nil, keyEquivalent: "").isEnabled = false
        }
        menu.addItem(withTitle: app.isTrusted ? "Show Onboarding…" : "Grant Accessibility Access…",
                     action: #selector(showOnboarding), keyEquivalent: "")
        #if DEBUG
        menu.addItem(.separator())
        menu.addItem(withTitle: "UI Playground (Debug)…", action: #selector(showPlayground), keyEquivalent: "")
        #endif
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",").target = self
        menu.addItem(withTitle: "Quit TandemTabs", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        for item in menu.items where item.action != nil && item.target == nil
            && item.action != #selector(NSApplication.terminate(_:)) {
            item.target = self
        }
    }

    @objc private func toggleDiagnostics() { app.setRecordingDiagnostics(!app.isRecordingDiagnostics) }
    @objc private func revealDiagnostics() { app.revealDiagnosticsLog() }

    /// "Add Window to Group": the "+" picker for the most recent group (the ⌃⌥A target), as a
    /// submenu. ⌃⌥A itself still adds the front window.
    private func addWindowItem() -> NSMenuItem {
        let item = NSMenuItem(title: "Add Window to Group", action: nil, keyEquivalent: "")
        guard let groupID = app.coordinator.recentGroupID else {
            item.isEnabled = false
            item.toolTip = "Make a group first (⌃⌥T)."
            windowPicker = nil
            return item
        }
        let coordinator = app.coordinator
        let picker = WindowPickerMenu { chosen in
            Task { await coordinator.addWindowFromPicker(chosen.windowID, to: groupID) }
        }
        let submenu = NSMenu(title: item.title)
        picker.populate(submenu, with: coordinator.windowPickerItems())
        item.submenu = submenu
        windowPicker = picker
        return item
    }

    private static func symbol(for severity: CoordinatorNotice.Severity) -> String {
        switch severity {
        case .info: "info.circle"
        case .warning: "exclamationmark.triangle"
        case .error: "xmark.octagon"
        }
    }

    private func updateStatusTooltip() {
        statusItem?.button?.toolTip = app.coordinator.notices.last.map { "TandemTabs: \($0.message)" } ?? "TandemTabs"
    }

    @objc private func newGroup() {
        Task { await app.coordinator.createGroupFromFrontWindow() }
    }

    /// "Auto-Minimize Background Tabs": Off / 1 / 5 / 15 / 30 minutes (ADR-0012).
    private func autoMinimizeItem() -> NSMenuItem {
        let current = AppCoordinator.backgroundMinimizeMinutes
        let item = NSMenuItem(title: "Auto-Minimize Background Tabs", action: nil, keyEquivalent: "")
        item.toolTip = "Minimizes a background tab that has not been selected for this long."
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        let off = submenu.addItem(withTitle: "Off", action: #selector(setAutoMinimize(_:)), keyEquivalent: "")
        off.tag = 0
        off.target = self
        off.state = current == nil ? .on : .off
        submenu.addItem(.separator())
        for minutes in AppCoordinator.backgroundMinimizeChoices {
            let title = minutes == 1 ? "After 1 Minute" : "After \(minutes) Minutes"
            let choice = submenu.addItem(withTitle: title, action: #selector(setAutoMinimize(_:)), keyEquivalent: "")
            choice.tag = minutes
            choice.target = self
            choice.state = current == minutes ? .on : .off
        }
        item.submenu = submenu
        return item
    }

    @objc private func setAutoMinimize(_ sender: NSMenuItem) {
        app.setBackgroundMinimizeMinutes(sender.tag > 0 ? sender.tag : nil)
    }

    /// Opening the app again (Finder, Spotlight, `open`) while it runs shows Settings, as menu-bar apps do.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        app.showSettings()
        return false
    }

    @objc private func showSettings() {
        app.showSettings()
    }

    @objc private func toggleFillScreen() {
        Task { await app.coordinator.toggleFillScreen() }
    }

    @objc private func togglePictureInPicture() {
        Task { await app.coordinator.togglePictureInPicture() }
    }

    @objc private func closeAllPictureInPicture() {
        Task {
            for window in app.coordinator.pictureInPictureWindows {
                await app.coordinator.setPictureInPicture(false, for: window)
            }
        }
    }

    @objc private func toggleSideBySide() {
        Task { await app.coordinator.toggleSideBySide() }
    }

    @objc private func ungroupAll() {
        Task { await app.coordinator.ungroupAll() }
    }

    @objc private func showOnboarding() {
        app.showOnboarding()
    }

    #if DEBUG
    @objc private func showPlayground() {
        playground.show()
    }
    #endif
}
