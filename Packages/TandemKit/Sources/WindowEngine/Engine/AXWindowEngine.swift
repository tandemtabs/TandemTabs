import AppKit
import ApplicationServices
import Dispatch
import TandemCore

/// The production `WindowManaging` engine (M2): real windows through the Accessibility API.
///
/// Architecture (PROJECT_PLAN §3.4, docs/agents/window-platform.md):
/// - One `AppSession` actor per running app, each on its own serial queue, owning the app's
///   AX element and `AXObserver` (callbacks on a per-app run-loop thread). A hung app blocks
///   only its own session, for at most the 0.25 s messaging timeout per call (E11).
/// - This actor aggregates: it routes operations by pid, tracks app lifecycle (NSWorkspace +
///   a process-exit dispatch source), reconciles on activation / wake / display / Space
///   changes, and monitors the Accessibility grant.
/// - Events go through one `AsyncStream` with a single consumer (the GroupCoordinator).
///
/// Call `start()` once (discovery also starts the engine lazily) and `stop()` when done.
public actor AXWindowEngine: WindowManaging {
    public struct Configuration: Sendable {
        /// Per-element AX messaging timeout in seconds (E11).
        public var messagingTimeout: Float
        /// Which apps the engine observes. Integration tests restrict this to FixtureApp.
        public var appFilter: @Sendable (AppInfo) -> Bool
        /// Poll interval for `AXIsProcessTrusted` while the grant is missing.
        public var permissionPollInterval: Duration
        /// Trust check, injectable for tests.
        public var isTrusted: @Sendable () -> Bool
        /// Follow-up reconciliations after an app launches (it may not answer AX right away).
        public var launchReconcileDelays: [Duration]
        /// Delays after activation before re-reading the focused window (the activation
        /// notification precedes the raise, E6).
        public var activationFocusDelays: [Duration]

        public init(
            messagingTimeout: Float = AXWindowInspector.defaultTimeout,
            appFilter: @escaping @Sendable (AppInfo) -> Bool = { _ in true },
            permissionPollInterval: Duration = .seconds(2),
            isTrusted: @escaping @Sendable () -> Bool = { AccessibilityPermission.isTrusted },
            launchReconcileDelays: [Duration] = [.milliseconds(300), .seconds(1), .seconds(3)],
            activationFocusDelays: [Duration] = [.milliseconds(50), .milliseconds(150)]
        ) {
            self.messagingTimeout = messagingTimeout
            self.appFilter = appFilter
            self.permissionPollInterval = permissionPollInterval
            self.isTrusted = isTrusted
            self.launchReconcileDelays = launchReconcileDelays
            self.activationFocusDelays = activationFocusDelays
        }
    }

    /// External triggers, funneled through one stream so they are handled in order.
    enum Signal: Sendable {
        case launched(AppInfo, isRegular: Bool)
        case terminated(pid_t)
        case activated(AppInfo, isRegular: Bool)
        case reconcileAll(reason: String)
        case permissionSuspect
    }

    public nonisolated let events: AsyncStream<WindowEvent>
    private nonisolated let sink: EventSink
    private nonisolated let signals: AsyncStream<Signal>.Continuation
    private let signalStream: AsyncStream<Signal>
    private let configuration: Configuration
    private let tokens = TokenAllocator()

    private var sessions: [pid_t: AppSession] = [:]
    private var exitSources: [pid_t: any DispatchSourceProcess] = [:]
    private var started = false
    private var initialFocusReported = false
    private var stopped = false
    private var trusted: Bool
    private var observerTokens: [any NSObjectProtocol] = []
    private var distributedTokens: [any NSObjectProtocol] = []
    private var signalTask: Task<Void, Never>?
    private var permissionTask: Task<Void, Never>?

    public init(configuration: Configuration = Configuration()) {
        let (stream, continuation) = AsyncStream<WindowEvent>.makeStream(bufferingPolicy: .unbounded)
        events = stream
        sink = EventSink(continuation: continuation)
        let (signalStream, signals) = AsyncStream<Signal>.makeStream(bufferingPolicy: .unbounded)
        self.signalStream = signalStream
        self.signals = signals
        self.configuration = configuration
        trusted = configuration.isTrusted()
    }

    /// Current Accessibility trust as last observed by the engine.
    public var isTrusted: Bool { trusted }

    /// pids the engine currently observes.
    public var observedPIDs: [pid_t] { sessions.keys.sorted() }

    // MARK: - Lifecycle

    /// Registers lifecycle observers and creates sessions for running apps. Idempotent.
    public func start() async {
        guard !started, !stopped else { return }
        started = true
        let stream = signalStream
        signalTask = Task { [weak self] in
            for await signal in stream {
                guard let self else { return }
                await self.handle(signal)
            }
        }
        registerWorkspaceObservers()
        if trusted {
            for app in Self.runningApps() { await addSession(app.info, isRegular: app.isRegular, reconcile: false) }
        } else {
            startPermissionPolling()
        }
        if let front = await MainActor.run(body: { NSWorkspace.shared.frontmostApplication?.processIdentifier }) {
            sink.setActivePID(front)
        }
    }

    /// Removes observers, stops every session and finishes the event stream.
    public func stop() async {
        guard !stopped else { return }
        stopped = true
        let center = NSWorkspace.shared.notificationCenter
        for token in observerTokens {
            center.removeObserver(token)
            NotificationCenter.default.removeObserver(token)
        }
        observerTokens.removeAll()
        for token in distributedTokens { DistributedNotificationCenter.default().removeObserver(token) }
        distributedTokens.removeAll()
        signalTask?.cancel()
        permissionTask?.cancel()
        signals.finish()
        for source in exitSources.values { source.cancel() }
        exitSources.removeAll()
        for session in sessions.values { await session.shutdown() }
        sessions.removeAll()
        sink.finish()
    }

    private struct RunningApp: Sendable {
        var info: AppInfo
        var isRegular: Bool
    }

    private static func runningApps() -> [RunningApp] {
        let me = ProcessInfo.processInfo.processIdentifier
        return NSWorkspace.shared.runningApplications
            .filter { !$0.isTerminated && $0.processIdentifier != me }
            .map { RunningApp(info: appInfo($0), isRegular: $0.activationPolicy == .regular) }
    }

    private nonisolated static func appInfo(_ app: NSRunningApplication) -> AppInfo {
        AppInfo(pid: app.processIdentifier, name: app.localizedName ?? "pid \(app.processIdentifier)",
                bundleIdentifier: app.bundleIdentifier)
    }

    private nonisolated static func runningApp(from note: Notification) -> RunningApp? {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return nil }
        return RunningApp(info: appInfo(app), isRegular: app.activationPolicy == .regular)
    }

    private func registerWorkspaceObservers() {
        let center = NSWorkspace.shared.notificationCenter
        let signals = self.signals
        let appFrom = Self.runningApp(from:)
        observerTokens.append(center.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: nil) { note in
            if let app = appFrom(note) { signals.yield(.launched(app.info, isRegular: app.isRegular)) }
        })
        observerTokens.append(center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: nil) { note in
            if let app = appFrom(note) { signals.yield(.terminated(app.info.pid)) }
        })
        observerTokens.append(center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: nil) { note in
            if let app = appFrom(note) { signals.yield(.activated(app.info, isRegular: app.isRegular)) }
        })
        observerTokens.append(center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: nil) { _ in
            signals.yield(.reconcileAll(reason: "wake"))
        })
        observerTokens.append(center.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: nil) { _ in
            signals.yield(.reconcileAll(reason: "space"))
        })
        observerTokens.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: nil
        ) { _ in
            signals.yield(.reconcileAll(reason: "screen parameters"))
        })
        let distributed = DistributedNotificationCenter.default()
        let unlockToken = distributed.addObserver(
            forName: Notification.Name(ScreenSession.unlockedNotification), object: nil, queue: nil
        ) { _ in
            signals.yield(.reconcileAll(reason: "screen unlocked"))
        }
        distributedTokens.append(unlockToken)
    }

    // MARK: - Signals

    private func handle(_ signal: Signal) async {
        guard !stopped else { return }
        switch signal {
        case let .launched(info, isRegular):
            guard isRegular, configuration.appFilter(info) else { return }
            sink.emit(.appLaunched(info.pid, bundleIdentifier: info.bundleIdentifier))
            guard trusted, sessions[info.pid] == nil else { return }
            await addSession(info, isRegular: isRegular, reconcile: true)
            scheduleLaunchReconciles(info.pid)
        case let .terminated(pid):
            await removeSession(pid)
        case let .activated(info, isRegular):
            sink.setActivePID(info.pid)
            checkPermission()
            guard trusted else { return }
            if sessions[info.pid] == nil {
                await addSession(info, isRegular: isRegular, reconcile: true)
            } else if let session = sessions[info.pid] {
                _ = try? await session.reconcile()
            }
            await reportFocus(pid: info.pid)
            for delay in configuration.activationFocusDelays {
                let pid = info.pid
                Task { [weak self] in
                    try? await Task.sleep(for: delay)
                    await self?.reportFocus(pid: pid)
                }
            }
        case let .reconcileAll(reason):
            _ = reason
            checkPermission()
            guard trusted else { return }
            await reconcileAll()
        case .permissionSuspect:
            checkPermission()
        }
    }

    /// After the first discovery: `.focused(front window or nil)` so the coordinator knows the
    /// front window at startup. The frontmost app is read from AX (system-wide focused app).
    private func reportInitialFocus() async {
        let timeout = configuration.messagingTimeout
        let pid: pid_t? = await Task.detached {
            let system = AXElement.systemWide
            try? system.setMessagingTimeout(timeout)
            return try? system.element(kAXFocusedApplicationAttribute)?.pid()
        }.value ?? sink.currentActivePID
        var focused: WindowIdentifier?
        if let pid, let session = sessions[pid] {
            sink.setActivePID(pid)
            focused = try? await session.focusedWindow()
        }
        sink.reportInitialFocus(focused)
    }

    private func reportFocus(pid: pid_t) async {
        guard let session = sessions[pid], sink.currentActivePID == pid else { return }
        if let focused = try? await session.focusedWindow() {
            sink.focusCandidate(pid: pid, window: focused)
        } else {
            sink.focusCandidate(pid: pid, window: nil)
        }
    }

    private func scheduleLaunchReconciles(_ pid: pid_t) {
        for delay in configuration.launchReconcileDelays {
            Task { [weak self] in
                try? await Task.sleep(for: delay)
                await self?.reconcile(pid: pid)
            }
        }
    }

    private func reconcile(pid: pid_t) async {
        guard !stopped, let session = sessions[pid] else { return }
        _ = try? await session.reconcile()
    }

    private func addSession(_ info: AppInfo, isRegular: Bool, reconcile: Bool) async {
        guard !stopped, sessions[info.pid] == nil, isRegular, configuration.appFilter(info) else { return }
        let signals = self.signals
        let session = AppSession(
            app: info, sink: sink, tokens: tokens, timeout: configuration.messagingTimeout,
            onPermissionDenied: { signals.yield(.permissionSuspect) })
        sessions[info.pid] = session
        // Process exit is the authoritative termination signal: it needs no run loop, so it
        // also works where NSWorkspace notifications are late (or absent, e.g. in tests).
        let source = DispatchSource.makeProcessSource(identifier: info.pid, eventMask: .exit, queue: .global(qos: .userInitiated))
        let pid = info.pid
        source.setEventHandler { signals.yield(.terminated(pid)) }
        source.resume()
        exitSources[info.pid] = source
        if kill(info.pid, 0) != 0, errno == ESRCH {
            // Exited before the source was armed.
            signals.yield(.terminated(pid))
            return
        }
        await session.ensureObserver()
        if reconcile { _ = try? await session.reconcile() }
    }

    private func removeSession(_ pid: pid_t) async {
        exitSources.removeValue(forKey: pid)?.cancel()
        guard let session = sessions.removeValue(forKey: pid) else { return }
        await session.terminate()
        sink.appTerminated(pid)
        sink.emit(.appTerminated(pid))
    }

    /// Re-reads every app (wake, display change, Space change, permission granted).
    public func reconcileAll() async {
        if trusted {
            for app in Self.runningApps() where sessions[app.info.pid] == nil {
                await addSession(app.info, isRegular: app.isRegular, reconcile: false)
            }
        }
        let all = Array(sessions.values)
        await withTaskGroup(of: Void.self) { group in
            for session in all {
                group.addTask { _ = try? await session.reconcile() }
            }
        }
    }

    // MARK: - Permission

    /// Re-checks `AXIsProcessTrusted` and emits `.permissionChanged` on a transition.
    public func checkPermission() {
        let now = configuration.isTrusted()
        guard now != trusted else {
            if !now { startPermissionPolling() }
            return
        }
        trusted = now
        sink.emit(.permissionChanged(granted: now))
        if now {
            permissionTask?.cancel()
            permissionTask = nil
            if started { Task { await self.reconcileAll() } }
        } else {
            startPermissionPolling()
        }
    }

    private func startPermissionPolling() {
        guard permissionTask == nil, !stopped else { return }
        let interval = configuration.permissionPollInterval
        permissionTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                guard let self, !Task.isCancelled else { return }
                if await self.pollPermissionOnce() { return }
            }
        }
    }

    /// Returns true when polling can stop (trusted).
    private func pollPermissionOnce() -> Bool {
        checkPermission()
        if trusted { permissionTask = nil }
        return trusted
    }

    // MARK: - WindowManaging

    public func discoverWindows() async throws(WindowEngineError) -> [WindowDescriptor] {
        checkPermission()
        guard trusted else { throw .permissionDenied }
        await start()
        for app in Self.runningApps() where sessions[app.info.pid] == nil {
            await addSession(app.info, isRegular: app.isRegular, reconcile: false)
        }
        let all = Array(sessions.values)
        let results = await withTaskGroup(of: (pid_t, Result<[WindowDescriptor], WindowEngineError>).self) { group in
            for session in all {
                group.addTask {
                    do throws(WindowEngineError) {
                        return (session.app.pid, .success(try await session.reconcile()))
                    } catch {
                        // A hung app keeps its last known windows; `.appUnresponsive` was emitted.
                        return (session.app.pid, .failure(error))
                    }
                }
            }
            var collected: [(pid_t, Result<[WindowDescriptor], WindowEngineError>)] = []
            for await result in group { collected.append(result) }
            return collected
        }
        var descriptors: [WindowDescriptor] = []
        for (pid, result) in results.sorted(by: { $0.0 < $1.0 }) {
            switch result {
            case .success(let windows):
                descriptors += windows
            case .failure(.permissionDenied):
                checkPermission()
                throw .permissionDenied
            case .failure:
                if let session = sessions[pid] { descriptors += await session.descriptors }
            }
        }
        if !initialFocusReported {
            initialFocusReported = true
            await reportInitialFocus()
        }
        return descriptors
    }

    private func session(for id: WindowIdentifier) throws(WindowEngineError) -> AppSession {
        guard trusted || configuration.isTrusted() else { throw .permissionDenied }
        guard let session = sessions[id.pid] else { throw .windowGone(id) }
        return session
    }

    public func descriptor(for id: WindowIdentifier) async throws(WindowEngineError) -> WindowDescriptor? {
        guard let session = sessions[id.pid] else { return nil }
        return try await session.descriptor(token: id.token)
    }

    @discardableResult
    public func setFrame(_ frame: CGRect, for id: WindowIdentifier) async throws(WindowEngineError) -> CGRect {
        try await session(for: id).setFrame(frame, token: id.token)
    }

    public func focus(_ id: WindowIdentifier) async throws(WindowEngineError) {
        try await session(for: id).focus(token: id.token)
    }

    public func setVisibility(
        _ visibility: WindowVisibility, for id: WindowIdentifier, strategy: VisibilityStrategyKind
    ) async throws(WindowEngineError) {
        try await session(for: id).setVisibility(visibility, token: id.token, strategy: strategy)
    }

    public func close(_ id: WindowIdentifier) async throws(WindowEngineError) {
        try await session(for: id).close(token: id.token)
    }

    public func setFullscreen(_ fullscreen: Bool, for id: WindowIdentifier) async throws(WindowEngineError) {
        try await session(for: id).setFullscreen(fullscreen, token: id.token)
    }
}
