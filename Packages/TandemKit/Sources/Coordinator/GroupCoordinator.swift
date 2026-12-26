import AppKit
import CoreGraphics
import Foundation
import GroupManager
import Persistence
import TandemCore
import TandemUI

/// Injectable collaborators of the coordinator. The defaults are the real AppKit pieces.
public struct CoordinatorEnvironment {
    /// Creates one group's tab bar.
    public var makeTabBar: @MainActor (WindowGroup) -> any TabBarHosting
    /// Whether an app is hidden (⌘H), including by an earlier TandemTabs run.
    public var isAppHidden: @MainActor (pid_t) -> Bool
    /// Orders a bar above the group's active window (ADR-0005).
    public var ordering: any TabBarOrdering
    /// The visible frame (global, top-left) of the screen containing a rect, used to clamp the
    /// negotiated group frame. nil when unknown.
    public var screenFrame: @MainActor (CGRect) -> CGRect?
    /// Used for the ordering retry schedule and the close grace period.
    public var sleep: @Sendable (Duration) async throws -> Void
    /// ADR-0005: re-order the bar at these offsets after every trigger.
    public var orderingSchedule: [Duration]
    /// ADR-0013: after launch, how long apps get to reopen their windows before the tabs of apps
    /// that are still not running are removed.
    public var launchGracePeriod: Duration
    /// Whether an app with this bundle identifier is running (ADR-0013 launch sweep).
    public var isAppRunning: @MainActor (String) -> Bool
    /// ADR-0013: a bar whose group lost the focus to an ungrouped window hides after this delay,
    /// so a closing or quitting active tab can hand over to the next tab without the bar
    /// blinking out and back. `.zero` hides at once.
    public var barHideDelay: Duration
    /// Whether the primary mouse button is down (a window drag in progress, ADR-0014).
    public var isMouseButtonDown: @MainActor () -> Bool
    /// Debounce for saving `state.json` (§5.3).
    public var saveDelay: Duration
    public var barHeight: CGFloat
    /// TandemTabs' own process: its windows are never offered in the window picker.
    public var ownProcessID: pid_t
    /// ADR-0012: a background tab is minimized after this long unselected. nil disables it.
    public var backgroundMinimizeDelay: Duration?
    /// The login session (ADR-0011), for window-number hints. nil disables them.
    public var sessionID: String?

    public static let defaultOrderingSchedule: [Duration] = [.zero, .milliseconds(50), .milliseconds(150), .milliseconds(300)]

    @MainActor
    public init(
        makeTabBar: @escaping @MainActor (WindowGroup) -> any TabBarHosting = { AppKitTabBarHost(group: $0) },
        ordering: any TabBarOrdering = AppKitTabBarOrdering(),
        screenFrame: @escaping @MainActor (CGRect) -> CGRect? = { _ in nil },
        // Suspending clock: time asleep does not count, so background-tab timers (ADR-0012) do not
        // all fire at once on wake.
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0, clock: .suspending) },
        orderingSchedule: [Duration] = CoordinatorEnvironment.defaultOrderingSchedule,
        launchGracePeriod: Duration = .seconds(30),
        isAppRunning: @escaping @MainActor (String) -> Bool = { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty },
        barHideDelay: Duration = .milliseconds(250),
        isMouseButtonDown: @escaping @MainActor () -> Bool = { NSEvent.pressedMouseButtons & 1 != 0 },
        saveDelay: Duration = .milliseconds(500),
        barHeight: CGFloat = TabBarGeometry.barHeight,
        ownProcessID: pid_t = ProcessInfo.processInfo.processIdentifier,
        sessionID: String? = LoginSession.current(),
        backgroundMinimizeDelay: Duration? = .seconds(300),
        isAppHidden: @escaping @MainActor (pid_t) -> Bool = { NSRunningApplication(processIdentifier: $0)?.isHidden == true }
    ) {
        self.isAppHidden = isAppHidden
        self.makeTabBar = makeTabBar
        self.ordering = ordering
        self.screenFrame = screenFrame
        self.sleep = sleep
        self.orderingSchedule = orderingSchedule
        self.launchGracePeriod = launchGracePeriod
        self.isAppRunning = isAppRunning
        self.barHideDelay = barHideDelay
        self.isMouseButtonDown = isMouseButtonDown
        self.saveDelay = saveDelay
        self.barHeight = barHeight
        self.ownProcessID = ownProcessID
        self.sessionID = sessionID
        self.backgroundMinimizeDelay = backgroundMinimizeDelay
    }
}

/// The single consumer of `WindowManaging.events` and the only writer of group state
/// (PROJECT_PLAN §3.4). Owns the persisted `Workspace`, the runtime bindings (never persisted),
/// one tab bar per group, and saving through `JSONStateStore` + `Debouncer`.
///
/// Every engine failure is reported through `notices` / `onNotice`; a flow that fails never
/// leaves the model claiming it succeeded.
@MainActor
public final class GroupCoordinator {
    // MARK: Public state

    public internal(set) var workspace: Workspace
    /// Runtime-only link of every tab to a live window (§5.2).
    public internal(set) var bindings: [GroupTab.ID: BindingState] = [:]
    /// The live windows the coordinator knows about (from discovery and events).
    public internal(set) var windows: [WindowIdentifier: WindowDescriptor] = [:]
    public internal(set) var focusedWindow: WindowIdentifier? {
        didSet { if let focusedWindow, focusedWindow != oldValue { noteRecentlyUsed(focusedWindow.pid) } }
    }
    /// Target of ⌃⌥A and fallback of the tab hotkeys.
    public internal(set) var mostRecentGroupID: WindowGroup.ID?
    public internal(set) var unresponsivePIDs: Set<pid_t> = []
    /// Grouped windows that are background tabs of their app's native tabs (ADR-0009).
    public internal(set) var hiddenNativeTabs: Set<WindowIdentifier> = []
    /// Members that would peek out of the group and therefore use the Minimize strategy while
    /// inactive (ADR-0004 fallback).
    public internal(set) var minimizeFallback: Set<WindowIdentifier> = []
    /// Background tabs minimized after `backgroundMinimizeDelay` (ADR-0012). Their normal state.
    public internal(set) var autoMinimized: Set<WindowIdentifier> = []
    /// One sleeping task per background tab, cancelled when it is selected again.
    var backgroundTimers: [WindowIdentifier: Task<Void, Never>] = [:]
    /// ADR-0012: how long a background tab waits before it is minimized; nil = never. Starts at
    /// the environment's value; the app sets the user's choice. Changing it restarts the timers.
    public var backgroundMinimizeDelay: Duration? {
        didSet {
            guard backgroundMinimizeDelay != oldValue else { return }
            for task in backgroundTimers.values { task.cancel() }
            backgroundTimers.removeAll()
            refreshBars()
        }
    }
    public internal(set) var isPermissionGranted = true
    /// Most recent notices, newest last (bounded).
    public internal(set) var notices: [CoordinatorNotice] = []
    public static let maxNotices = 50

    /// Called for every new notice (the app shows them in the menu bar).
    public var onNotice: @MainActor (CoordinatorNotice) -> Void = { _ in }
    /// Called after any change of groups, bindings or bars.
    public var onChange: @MainActor () -> Void = {}

    // MARK: Collaborators

    public let engine: any WindowManaging
    let environment: CoordinatorEnvironment
    private let store: JSONStateStore?
    let resolver: WindowResolver
    private var saver: Debouncer<UInt64>?
    private var saveGeneration: UInt64 = 0
    private var isDirty = false
    private var persistenceBlocked = false

    // MARK: Runtime bookkeeping

    var bars: [WindowGroup.ID: any TabBarHosting] = [:]
    var eventsTask: Task<Void, Never>?
    var orderingTasks: [WindowGroup.ID: Task<Void, Never>] = [:]
    /// Groups whose tab switch is in flight. Their bar stays shown and floating until the switch
    /// settles, so the transient "no focused window" between apps doesn't hide/re-show it (flicker).
    var switchingGroups: Set<WindowGroup.ID> = []
    /// ADR-0013: removes, once after launch, the tabs of apps that did not reopen.
    var launchSweepTask: Task<Void, Never>?
    /// The grouped window that last lost the focus, and when, so a window that closes (or whose
    /// app quits) right after macOS moved the focus away still hands over to its group's next tab.
    var focusLeft: (window: WindowIdentifier, at: ContinuousClock.Instant)?
    /// Bars waiting `barHideDelay` before hiding (ADR-0013).
    var barHideTasks: [WindowGroup.ID: Task<Void, Never>] = [:]
    /// ADR-0014 live drag: the latest frame for the other members, the task applying it, and the
    /// task waiting for the mouse button to come up.
    var liveFollowFrames: [WindowGroup.ID: CGRect] = [:]
    var liveFollowTasks: [WindowGroup.ID: Task<Void, Never>] = [:]
    var liveDragWatchers: [WindowGroup.ID: Task<Void, Never>] = [:]
    /// ADR-0014: windows being taken out of native full screen.
    var fullscreenConversions: [WindowIdentifier: Task<Void, Never>] = [:]
    /// ADR-0016: the tab that was active before the current one, per group (⌃⌥S partner).
    var previousActiveTabs: [WindowGroup.ID: GroupTab.ID] = [:]
    /// ADR-0017: windows shown in a picture-in-picture panel.
    var pipWindows: Set<WindowIdentifier> = []
    /// Apps TandemTabs hid because all their windows were background tabs (no minimize animation).
    var hiddenApps: Set<pid_t> = []
    /// "One window per group in Mission Control": background tabs are minimized as soon as they
    /// are left (ADR-0012 per group, now also app-wide; a group's own choice wins). Only
    /// minimized windows leave Mission Control (owner, 2026-12-26).
    public var minimizesBackgroundTabsByDefault = false {
        didSet {
            guard minimizesBackgroundTabsByDefault != oldValue, eventsTask != nil else { return }
            Task { await self.applyBackgroundTabDefault() }
        }
    }
    /// Shows picture-in-picture panels (the app sets a ScreenCaptureKit host; nil = unavailable).
    public var pictureInPicture: (any PictureInPictureHosting)? {
        didSet { wirePictureInPicture() }
    }
    /// ADR-0014: the green button on a grouped window fills the screen with the group instead of
    /// native full screen. The app sets the user's choice.
    public var fullscreenFillsGroup = true
    /// Opt-in diagnostics; nil = off (no cost).
    public var diagnostics: DiagnosticsRecorder? {
        didSet { if diagnostics != nil, oldValue == nil { trace("diagnostics.start", ["groups": "\(workspace.groups.count)", "windows": "\(windows.count)"]) } }
    }
    /// Tabs whose window we asked the engine to close: removed as soon as it disappears.
    var closeRequested: Set<GroupTab.ID> = []
    /// Frames the coordinator set, to drop their echo if the engine reports them (§3.4).
    var expectedFrames: [WindowIdentifier: CGRect] = [:]
    /// Coalesced group frame changes (follow and bar drag) waiting to be applied.
    var pendingGroupFrames: [WindowGroup.ID: CGRect] = [:]
    var frameSyncTasks: [WindowGroup.ID: Task<Void, Never>] = [:]
    var barDragOrigins: [WindowGroup.ID: CGRect] = [:]
    /// Fill Screen (ADR-0010): the content frame each filled group had before, restored on toggle.
    /// Runtime only; a manual move or resize ends the filled state.
    var fillRestoreFrames: [WindowGroup.ID: CGRect] = [:]
    /// The content bounds (screen minus bar strip) each group was last synced on, so a screen
    /// change can tell which groups filled their screen (M5, ENV-04..06).
    var lastContentBounds: [WindowGroup.ID: CGRect] = [:]
    /// The tab bar height in use (Settings → Tab Bar size). Starts at the environment's value;
    /// after changing it, call `screenParametersChanged()` so groups re-fit.
    public var barHeight: CGFloat
    /// PIDs of recently focused or activated apps, most recent first (window picker order).
    var recentPIDs: [pid_t] = []

    public init(
        engine: any WindowManaging,
        store: JSONStateStore?,
        workspace: Workspace = Workspace(),
        environment: CoordinatorEnvironment = CoordinatorEnvironment()
    ) {
        self.engine = engine
        self.store = store
        self.workspace = workspace
        self.environment = environment
        backgroundMinimizeDelay = environment.backgroundMinimizeDelay
        barHeight = environment.barHeight
        resolver = WindowResolver(currentSession: environment.sessionID)
        if store != nil {
            saver = Debouncer<UInt64>(delay: environment.saveDelay) { [weak self] _ in
                await self?.saveNow()
            }
        }
        for tab in workspace.allTabs { bindings[tab.id] = .searching }
    }

    // MARK: Lifecycle

    /// Restore on launch: load state → discover windows → resolve tabs → sync frames, then start
    /// consuming engine events.
    public func start() async {
        await loadState()
        await reconcile()
        for group in workspace.groups {
            if let content = group.contentFrame { _ = await syncFrames(groupID: group.id, target: content) }
        }
        refreshBars()
        startEventLoop()
        scheduleLaunchSweep()
        if minimizesBackgroundTabsByDefault { await applyBackgroundTabDefault() }
    }

    /// Stops consuming events, cancels timers and closes every bar. Call `flush()` first on quit.
    public func stop() {
        closeAllPictureInPicture()
        eventsTask?.cancel()
        eventsTask = nil
        for task in orderingTasks.values { task.cancel() }
        orderingTasks.removeAll()
        launchSweepTask?.cancel()
        launchSweepTask = nil
        for task in barHideTasks.values { task.cancel() }
        barHideTasks.removeAll()
        for task in liveFollowTasks.values { task.cancel() }
        liveFollowTasks.removeAll()
        for task in liveDragWatchers.values { task.cancel() }
        liveDragWatchers.removeAll()
        for task in fullscreenConversions.values { task.cancel() }
        fullscreenConversions.removeAll()
        for task in frameSyncTasks.values { task.cancel() }
        frameSyncTasks.removeAll()
        for task in backgroundTimers.values { task.cancel() }
        backgroundTimers.removeAll()
        for bar in bars.values { bar.close() }
        bars.removeAll()
    }

    /// Writes any pending change now. Call on app termination.
    public func flush() async {
        if let saver { await saver.cancel() }
        if isDirty { await saveNow() }
    }

    func startEventLoop() {
        guard eventsTask == nil else { return }
        let stream = engine.events
        eventsTask = Task { [weak self] in
            for await event in stream {
                guard let self, !Task.isCancelled else { return }
                await self.handle(event)
            }
        }
    }

    // MARK: Persistence

    private func loadState() async {
        guard let store else { return }
        do throws(PersistenceError) {
            let result = try await store.load()
            workspace = result.workspaces.first ?? Workspace()
            if case let .recoveredFromCorruption(backupURL, reason) = result.source {
                post(.warning, "Saved groups were unreadable (\(reason)) and were moved to \(backupURL.lastPathComponent). Starting empty.")
            }
        } catch {
            if case .unsupportedSchemaVersion = error { persistenceBlocked = true }
            post(.error, error.userDescription)
            workspace = Workspace()
        }
        bindings = Dictionary(uniqueKeysWithValues: workspace.allTabs.map { ($0.id, BindingState.searching) })
    }

    /// Marks the workspace dirty and schedules a debounced save.
    /// A change worth saving but not worth a disk write of its own (window titles change
    /// constantly in terminals and browsers). Written with the next real save or on quit.
    func markDirty() {
        guard store != nil, !persistenceBlocked else { return }
        isDirty = true
    }

    func persist() {
        onChange()
        guard let saver, !persistenceBlocked else { return }
        isDirty = true
        saveGeneration &+= 1
        let generation = saveGeneration
        Task { await saver.submit(generation) }
    }

    private func saveNow() async {
        guard let store, isDirty, !persistenceBlocked else { return }
        isDirty = false
        do throws(PersistenceError) {
            try await store.save([workspace])
        } catch {
            if case .unsupportedSchemaVersion = error { persistenceBlocked = true }
            post(.error, error.userDescription)
        }
    }

    // MARK: Notices

    public func post(_ severity: CoordinatorNotice.Severity, _ message: String, error: WindowEngineError? = nil) {
        let notice = CoordinatorNotice(severity: severity, message: message, engineError: error)
        trace("notice", ["severity": "\(severity)", "error": error.map { "\($0)" } ?? "-"])
        notices.append(notice)
        if notices.count > Self.maxNotices { notices.removeFirst(notices.count - Self.maxNotices) }
        onNotice(notice)
    }

    /// Reports an engine failure for a window and records side effects (unresponsive, permission).
    func report(_ error: WindowEngineError, window: WindowIdentifier?, action: String) {
        switch error {
        case .timeout(let pid): unresponsivePIDs.insert(pid)
        case .permissionDenied: isPermissionGranted = false
        default: break
        }
        let subject = window.map(subject(for:)) ?? "The window"
        post(error == .permissionDenied ? .error : .warning, "Could not \(action): \(error.userDescription(subject: subject))", error: error)
    }

    func subject(for window: WindowIdentifier) -> String {
        if let descriptor = windows[window] { return descriptor.appName }
        if let tab = tab(boundTo: window) { return tab.reference.appDisplayName }
        return "The window"
    }

    // MARK: Queries

    public func binding(of tabID: GroupTab.ID) -> BindingState? { bindings[tabID] }

    public func boundWindow(of tabID: GroupTab.ID) -> WindowIdentifier? {
        if case let .bound(id) = bindings[tabID] { return id }
        return nil
    }

    public func tabID(boundTo window: WindowIdentifier) -> GroupTab.ID? {
        bindings.first { $0.value == .bound(window) }?.key
    }

    func tab(boundTo window: WindowIdentifier) -> GroupTab? {
        tabID(boundTo: window).flatMap { id in workspace.allTabs.first { $0.id == id } }
    }

    public func group(_ id: WindowGroup.ID) -> WindowGroup? { workspace.group(withID: id) }

    /// The group the user is working in: the one containing the focused window, else the most
    /// recently used one, else the last group.
    public var currentGroupID: WindowGroup.ID? {
        if let focused = focusedWindow, let tabID = tabID(boundTo: focused),
           let group = workspace.group(containing: tabID) {
            return group.id
        }
        if let recent = mostRecentGroupID, workspace.group(withID: recent) != nil { return recent }
        return workspace.groups.last?.id
    }

    /// Bound members whose frame the coordinator manages: not minimized, not fullscreen, and not
    /// a hidden native tab.
    func frameManagedMembers(of group: WindowGroup) -> [WindowIdentifier] {
        group.tabs.compactMap { tab in
            guard let id = boundWindow(of: tab.id) else { return nil }
            let descriptor = windows[id]
            if descriptor?.isMinimized == true || descriptor?.isFullscreen == true { return nil }
            if hiddenNativeTabs.contains(id) { return nil }
            return id
        }
    }

    /// The UI status of every tab of a group.
    public func statuses(for group: WindowGroup) -> [GroupTab.ID: TabStatus] {
        var result: [GroupTab.ID: TabStatus] = [:]
        for tab in group.tabs {
            let binding = bindings[tab.id] ?? .searching
            var status = TabStatus(
                binding: binding,
                isUnresponsive: boundWindow(of: tab.id).map { unresponsivePIDs.contains($0.pid) } ?? false,
                window: boundWindow(of: tab.id).flatMap { windows[$0] }
            )
            if let id = boundWindow(of: tab.id), status == .bound || status == .minimized, hiddenNativeTabs.contains(id) {
                status = .hiddenNativeTab
            }
            // ADR-0012: in a group that minimizes background tabs, that is their normal state.
            if status == .minimized, tab.id != group.activeTabID, let id = boundWindow(of: tab.id),
               !minimizeFallback.contains(id), minimizesBackgroundTabs(group) || autoMinimized.contains(id) {
                status = .bound
            }
            if status == .bound, let id = boundWindow(of: tab.id), pipWindows.contains(id) { status = .pictureInPicture }
            if status != .bound { result[tab.id] = status }
        }
        return result
    }
}
