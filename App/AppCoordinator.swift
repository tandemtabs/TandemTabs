import AppKit
import ApplicationServices
import ControlServer
import WindowMirror
import Coordinator
import OSLog
import SwiftUI
import Persistence
import TandemCore
import TandemUI

/// Builds and wires the app: window engine, `GroupCoordinator`, persistence, hotkeys, the
/// ordering triggers of ADR-0005, onboarding and notices.
@MainActor
final class AppCoordinator {
    let coordinator: GroupCoordinator
    let isEngineAvailable: Bool
    private let hotkeys = CarbonHotkeyRegistrar()
    private let permission: AccessibilityPermissionMonitor
    private let onboarding: OnboardingWindowController
    private var activationObserver: NSObjectProtocol?
    private var mouseUpMonitor: Any?
    private var screenObserver: (any NSObjectProtocol)?
    private let log = Logger(subsystem: "io.github.tandemtabs.TandemTabs", category: "coordinator")
    /// Called when a notice arrives, so the status item can refresh.
    var onNoticesChanged: @MainActor () -> Void = {}

    init(engine: any WindowManaging = makeWindowEngine()) {
        isEngineAvailable = !(engine is UnavailableWindowEngine)
        permission = AccessibilityPermissionMonitor()
        onboarding = OnboardingWindowController(monitor: permission)
        let environment = CoordinatorEnvironment(screenFrame: { rect in Self.visibleScreenFrame(containing: rect) })
        coordinator = GroupCoordinator(engine: engine, store: JSONStateStore(), environment: environment)
        coordinator.backgroundMinimizeDelay = Self.backgroundMinimizeMinutes.map { .seconds($0 * 60) }
        coordinator.fullscreenFillsGroup = Self.fullscreenFillsGroup
        coordinator.minimizesBackgroundTabsByDefault = Self.oneWindowInMissionControl
        if Self.diagnosticsEnabled { coordinator.diagnostics = DiagnosticsRecorder() }
        coordinator.pictureInPicture = MirrorController()
        coordinator.barHeight = TabBarAppearance.shared.barHeight
        TabBarAppearance.shared.onChange = { [weak self] heightChanged in
            guard heightChanged, let self else { return }
            self.coordinator.barHeight = TabBarAppearance.shared.barHeight
            Task { await self.coordinator.screenParametersChanged() }
        }
    }

    // MARK: Settings

    private lazy var settings = SettingsWindowController { [weak self] in
        SettingsView(
            appearance: .shared,
            autoMinimizeMinutes: Binding(
                get: { Self.backgroundMinimizeMinutes },
                set: { self?.setBackgroundMinimizeMinutes($0) }
            ),
            autoMinimizeChoices: Self.backgroundMinimizeChoices,
            classicMenuBarIcon: Binding(
                get: { StatusIcon.style == .classic },
                set: { StatusIcon.style = $0 ? .classic : .tabs; self?.onMenuBarIconChanged() }
            ),
            oneWindowInMissionControl: Binding(
                get: { Self.oneWindowInMissionControl },
                set: { Self.oneWindowInMissionControl = $0; self?.coordinator.minimizesBackgroundTabsByDefault = $0 }
            ),
            fullscreenFillsGroup: Binding(
                get: { Self.fullscreenFillsGroup },
                set: { Self.fullscreenFillsGroup = $0; self?.coordinator.fullscreenFillsGroup = $0 }
            ),
            automationEnabled: Binding(
                get: { Self.automationEnabled },
                set: { self?.setAutomationEnabled($0) }
            ),
            mcpCommand: Self.mcpCommand
        )
    }

    /// The status item re-reads `StatusIcon.style` (set by AppDelegate).
    var onMenuBarIconChanged: @MainActor () -> Void = {}

    func showSettings() { settings.show() }

    // MARK: Auto-minimize background tabs (ADR-0012)

    static let backgroundMinimizeKey = "TTBackgroundMinimizeMinutes"
    // MARK: Automation (ADR-0015)

    static let automationKey = "TTAutomationEnabled"
    static var automationEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: automationKey) }
        set { UserDefaults.standard.set(newValue, forKey: automationKey) }
    }

    private var controlServer: ControlSocketServer?
    private var controlHandler: ControlHandler?
    private var announcedAutomationClient = false
    /// Changing requests served since launch (shown in the menu).
    private(set) var automationActions = 0
    var isAutomationOn: Bool { controlServer != nil }

    static var helpersURL: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers") }
    static var mcpCommand: String? {
        let tool = helpersURL.appendingPathComponent("tandemtabs-mcp")
        guard FileManager.default.isExecutableFile(atPath: tool.path) else { return nil }
        return "claude mcp add tandemtabs -- \"\(tool.path)\""
    }

    func setAutomationEnabled(_ on: Bool) {
        Self.automationEnabled = on
        on ? startAutomation() : stopAutomation()
    }

    func startAutomation() {
        guard controlServer == nil else { return }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let handler = ControlHandler(
            coordinator: coordinator,
            appVersion: version,
            displays: { Self.visibleDisplayFrames() },
            setDiagnostics: { [weak self] on in self?.setRecordingDiagnostics(on) }
        )
        handler.onMutation = { [weak self] _ in self?.automationActions += 1 }
        let server = ControlSocketServer { request in await handler.handle(request) }
        server.onConnect = { [weak self] _ in
            guard let self, !self.announcedAutomationClient else { return }
            self.announcedAutomationClient = true
            self.coordinator.post(.info, "An automation client (tandemctl or an AI agent) connected. Turn automation off in Settings at any time.")
        }
        do {
            try server.start()
            controlServer = server
            controlHandler = handler
        } catch {
            coordinator.post(.error, "Automation could not start: \(error)")
        }
    }

    func stopAutomation() {
        controlServer?.stop()
        controlServer = nil
        controlHandler = nil
    }

    /// Visible frames of every display, top-left coordinates, primary first.
    static func visibleDisplayFrames() -> [CGRect] {
        guard let primaryHeight = NSScreen.screens.first?.frame.maxY else { return [] }
        return NSScreen.screens.map { screen in
            let f = screen.visibleFrame
            return CGRect(x: f.minX, y: primaryHeight - f.maxY, width: f.width, height: f.height)
        }
    }

    // MARK: Diagnostics (opt-in, local only)

    static let diagnosticsKey = "TTDiagnosticsEnabled"
    static var diagnosticsEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: diagnosticsKey) }
        set { UserDefaults.standard.set(newValue, forKey: diagnosticsKey) }
    }

    var isRecordingDiagnostics: Bool { coordinator.diagnostics != nil }

    func setRecordingDiagnostics(_ on: Bool) {
        Self.diagnosticsEnabled = on
        if on {
            if coordinator.diagnostics == nil { coordinator.diagnostics = DiagnosticsRecorder() }
        } else if let recorder = coordinator.diagnostics {
            recorder.log("diagnostics.stop")
            coordinator.diagnostics = nil
            Task { await recorder.flush() }
        }
    }

    func revealDiagnosticsLog() {
        let url = DiagnosticsRecorder.defaultFileURL
        Task { @MainActor in
            await coordinator.diagnostics?.flush()
            if FileManager.default.fileExists(atPath: url.path) {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } else {
                NSWorkspace.shared.open(url.deletingLastPathComponent().deletingLastPathComponent())
            }
        }
    }

    /// ADR-0014; default on.
    /// Background tabs minimized as soon as they are left, so Mission Control shows one window per
    /// group. On by default (owner, 2026-12-26).
    static let oneWindowInMissionControlKey = "TTOneWindowInMissionControl"
    static var oneWindowInMissionControl: Bool {
        get { UserDefaults.standard.object(forKey: oneWindowInMissionControlKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: oneWindowInMissionControlKey) }
    }

    static let fullscreenFillsGroupKey = "TTFullscreenFillsGroup"
    static var fullscreenFillsGroup: Bool {
        get { UserDefaults.standard.object(forKey: fullscreenFillsGroupKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: fullscreenFillsGroupKey) }
    }
    static let backgroundMinimizeChoices = [1, 5, 15, 30]

    /// The user's choice in minutes; nil = off. Defaults to 5 minutes.
    static var backgroundMinimizeMinutes: Int? {
        guard let stored = UserDefaults.standard.object(forKey: backgroundMinimizeKey) as? Int else { return 5 }
        return stored > 0 ? stored : nil
    }

    func setBackgroundMinimizeMinutes(_ minutes: Int?) {
        UserDefaults.standard.set(minutes ?? 0, forKey: Self.backgroundMinimizeKey)
        coordinator.backgroundMinimizeDelay = minutes.map { .seconds($0 * 60) }
    }

    func start() {
        let log = log
        coordinator.onNotice = { [weak self] notice in
            switch notice.severity {
            case .info: log.info("\(notice.message, privacy: .public)")
            case .warning: log.warning("\(notice.message, privacy: .public)")
            case .error: log.error("\(notice.message, privacy: .public)")
            }
            self?.onNoticesChanged()
        }
        if !isEngineAvailable {
            coordinator.post(.warning, "Window control is not available in this build yet (the window engine is still being built).")
        }
        if !permission.isTrusted { onboarding.show() }
        permission.onChange = { [weak self] trusted in
            guard trusted, let self else { return }
            Task { await self.coordinator.reconcile() }
        }

        coordinator.installHotkeys(using: hotkeys)
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            MainActor.assumeIsolated {
                if let pid { self?.coordinator.noteApplicationActivated(pid: pid) }
            }
        }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                Task { await self.coordinator.screenParametersChanged() }
            }
        }
        mouseUpMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in
            MainActor.assumeIsolated { self?.coordinator.noteMouseUp() }
        }
        Task { await coordinator.start() }
        if Self.automationEnabled { startAutomation() }
    }

    /// Saves pending state and releases system hooks. Called from `applicationShouldTerminate`.
    func shutdown() async {
        await coordinator.waitForFrameSync()
        await coordinator.flush()
        await coordinator.diagnostics?.flush()
        stopAutomation()
        coordinator.stop()
        hotkeys.unregisterAll()
        if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver) }
        if let mouseUpMonitor { NSEvent.removeMonitor(mouseUpMonitor) }
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
    }

    func showOnboarding() { onboarding.show() }

    var isTrusted: Bool { permission.isTrusted }

    // MARK: Screens

    /// The visible frame (global top-left coordinates) of the screen that holds most of `rect`.
    static func visibleScreenFrame(containing rect: CGRect) -> CGRect? {
        guard let primaryHeight = NSScreen.screens.first?.frame.maxY else { return nil }
        func topLeft(_ frame: NSRect) -> CGRect {
            CGRect(x: frame.minX, y: primaryHeight - frame.maxY, width: frame.width, height: frame.height)
        }
        let best = NSScreen.screens.max { a, b in
            area(topLeft(a.frame).intersection(rect)) < area(topLeft(b.frame).intersection(rect))
        }
        // On no screen at all (its display was unplugged): use the main display.
        guard let best, area(topLeft(best.frame).intersection(rect)) > 0 else {
            return NSScreen.screens.first.map { topLeft($0.visibleFrame) }
        }
        return topLeft(best.visibleFrame)
    }

    private static func area(_ rect: CGRect) -> CGFloat {
        rect.isNull ? 0 : rect.width * rect.height
    }
}
