import AppKit
import ApplicationServices
import Dispatch
import PrivateBridge
import TandemCore

/// Owns one running app's AX application element, its `AXObserver` (on a dedicated run-loop
/// thread) and the windows the engine tracks for it (PROJECT_PLAN §3.4).
///
/// The actor runs on its own serial dispatch queue (custom executor), so blocking AX IPC into
/// a slow or hung app occupies that queue only: never the main thread, never the Swift
/// cooperative pool, never another app's session. Every element gets the messaging timeout.
actor AppSession {
    struct Tracked {
        var element: AXElement
        var descriptor: WindowDescriptor
        /// `false` while the window is missing from `AXWindows` but its element is valid
        /// (a non-selected native tab, ADR-0009 §2).
        var listed: Bool
        /// Frame before `setVisibility(.hidden, .park)`, restored on `.visible`.
        var parkedFrom: CGRect?
    }

    nonisolated let app: AppInfo
    nonisolated let appElement: AXElement
    private let queue: DispatchSerialQueue
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private let sink: EventSink
    private let tokens: TokenAllocator
    private let timeout: Float
    private let onPermissionDenied: @Sendable () -> Void

    private var bridge: AXObserverBridge?
    private var consumer: Task<Void, Never>?
    private var registry = WindowRegistry<AXElement>()
    private var tracked: [UInt64: Tracked] = [:]
    private var echoes = EchoSuppressor<UInt64>()
    /// Engine-initiated minimize/deminimize: token → (expected minimized state, deadline).
    private var minimizeEchoes: [UInt64: (minimized: Bool, deadline: UInt64)] = [:]
    private var isUnresponsive = false
    /// A timeout starts a check instead of an immediate `.appUnresponsive`: busy apps (Chrome,
    /// Electron) often miss one 0.25 s reply while being fine. Only an app that still does not
    /// answer after `unresponsiveConfirmDelay` is reported (owner saw false "not responding"
    /// warnings for Chrome, Claude and System Settings, 2026-12-26).
    private var unresponsiveCheck: Task<Void, Never>?
    static let unresponsiveConfirmDelay: Duration = .milliseconds(1500)
    private var appHidden = false
    private var terminated = false

    init(
        app: AppInfo, sink: EventSink, tokens: TokenAllocator, timeout: Float,
        onPermissionDenied: @escaping @Sendable () -> Void
    ) {
        self.app = app
        self.appElement = AXElement.application(pid: app.pid)
        self.queue = DispatchSerialQueue(label: "TandemTabs.AppSession.\(app.pid)", qos: .userInitiated)
        self.sink = sink
        self.tokens = tokens
        self.timeout = timeout
        self.onPermissionDenied = onPermissionDenied
        try? appElement.setMessagingTimeout(timeout)
    }

    var isTerminated: Bool { terminated }
    var unresponsive: Bool { isUnresponsive }
    var observerInstalled: Bool { bridge != nil }

    // MARK: - AX call wrapper

    private func identifier(_ token: UInt64) -> WindowIdentifier {
        tracked[token]?.descriptor.id ?? WindowIdentifier(pid: app.pid, token: token)
    }

    /// Runs one AX interaction, mapping failures to `WindowEngineError` and maintaining the
    /// app's responsiveness state (one `.appUnresponsive` per episode).
    private func ax<T>(_ window: WindowIdentifier?, _ body: () throws(AXFailure) -> T) throws(WindowEngineError) -> T {
        do {
            let value = try body()
            markResponsive()
            return value
        } catch {
            throw map(error, window: window)
        }
    }

    private func map(_ failure: AXFailure, window: WindowIdentifier?) -> WindowEngineError {
        if failure.isTimeoutLike {
            if !isUnresponsive, unresponsiveCheck == nil {
                unresponsiveCheck = Task { await self.confirmUnresponsive() }
            }
        } else {
            markResponsive()
        }
        if failure.isPermissionDenied { onPermissionDenied() }
        return failure.engineError(pid: app.pid, window: window)
    }

    private func markResponsive() {
        isUnresponsive = false
        unresponsiveCheck?.cancel()
        unresponsiveCheck = nil
    }

    /// Asks the app once more after a pause; reports it only if it still does not answer.
    private func confirmUnresponsive() async {
        try? await Task.sleep(for: Self.unresponsiveConfirmDelay)
        guard !Task.isCancelled, !terminated else { return }
        unresponsiveCheck = nil
        do {
            _ = try appElement.string(kAXRoleAttribute)
            isUnresponsive = false
        } catch {
            guard error.isTimeoutLike, !isUnresponsive else { return }
            isUnresponsive = true
            sink.emit(.appUnresponsive(app.pid))
        }
    }

    // MARK: - Lifecycle

    /// Creates the observer if it does not exist yet. Apps that just launched often refuse
    /// observers for a moment; callers retry through reconciliation.
    func ensureObserver() {
        guard !terminated, bridge == nil else { return }
        let bridge: AXObserverBridge
        do {
            bridge = try AXObserverBridge(pid: app.pid)
            try bridge.register(WindowChangeMapper.appNotifications, on: appElement)
        } catch {
            if error.isTimeoutLike || error.isPermissionDenied { _ = map(error, window: nil) }
            return
        }
        self.bridge = bridge
        for item in tracked.values {
            try? bridge.register(WindowChangeMapper.windowNotifications, on: item.element)
        }
        let stream = bridge.notifications
        consumer = Task { [weak self] in
            for await note in stream {
                guard let self else { return }
                await self.handle(note)
            }
        }
    }

    /// The app terminated: observation stops and tracked windows are dropped. No per-window
    /// `disappeared` is emitted; the engine's `appTerminated(pid)` covers all of them (the
    /// coordinator treats it as "every window of this pid is gone").
    func terminate() {
        guard !terminated else { return }
        terminated = true
        unresponsiveCheck?.cancel()
        tracked.removeAll()
        shutdown()
    }

    /// Stops observing without emitting events (engine shutdown).
    func shutdown() {
        consumer?.cancel()
        consumer = nil
        bridge?.invalidate()
        bridge = nil
    }

    // MARK: - Discovery and reconciliation

    /// Tracked windows, in AX window-list order (hidden native tabs last).
    var descriptors: [WindowDescriptor] {
        tracked.values.map(\.descriptor).sorted {
            ($0.windowIndex ?? .max, $0.id.token) < ($1.windowIndex ?? .max, $1.id.token)
        }
    }

    /// Re-reads the app's window list and emits whatever changed since the last look:
    /// `appeared` for new groupable windows, `changed` for differences notifications missed,
    /// `disappeared` for elements that became invalid. Returns the tracked windows.
    @discardableResult
    func reconcile() throws(WindowEngineError) -> [WindowDescriptor] {
        guard !terminated else { return [] }
        ensureObserver()
        // While the screen is locked AX returns placeholder windows (ScreenSession); keep the
        // last known state instead of reporting every window as gone.
        if ScreenSession.isLocked { return descriptors }
        let list = try ax(nil) { () throws(AXFailure) in try appElement.elements(kAXWindowsAttribute) }
        appHidden = (try? WindowStateReader.optional { () throws(AXFailure) in
            try appElement.bool(kAXHiddenAttribute)
        }) ?? appHidden

        var seen: Set<UInt64> = []
        for (index, element) in list.enumerated() {
            // One window failing to read (common while an app is still creating its windows)
            // must not hide the rest: before, the first failure aborted the whole pass and the
            // later windows only appeared on the next activation (owner session 2026-12-26).
            // A missing permission or a hung app still ends the pass.
            do {
                if let token = registry.token(for: element) {
                    seen.insert(token)
                    try refresh(token: token, index: index, listed: true)
                } else if let token = try track(element, index: index) {
                    seen.insert(token)
                }
            } catch {
                switch error {
                case .permissionDenied, .timeout: throw error
                default:
                    if let token = registry.token(for: element) { seen.insert(token) }
                    continue
                }
            }
        }
        for token in tracked.keys.sorted() where !seen.contains(token) {
            guard let item = tracked[token] else { continue }
            let id = item.descriptor.id
            let valid = try ax(id) { () throws(AXFailure) in try WindowStateReader.isValid(item.element) }
            if valid {
                // ADR-0009 §2: absent from AXWindows but alive → hidden native tab (or a window
                // on another Space). Keep it; refresh what can still be read.
                try refresh(token: token, index: item.descriptor.windowIndex, listed: false)
            } else {
                untrack(token, emit: true)
            }
        }
        return descriptors
    }

    /// Starts tracking `element` if it is groupable. Returns its token, or `nil` if excluded.
    private func track(_ element: AXElement, index: Int?) throws(WindowEngineError) -> UInt64? {
        try? element.setMessagingTimeout(timeout)
        let state = try ax(nil) { () throws(AXFailure) in
            try WindowStateReader.read(element, includeCapabilities: true)
        }
        let classification = WindowClassifier.classify(
            state, appIsHidden: appHidden, previouslyStandard: false, bundleIdentifier: app.bundleIdentifier)
        guard classification.isGroupable else { return nil }
        let (token, _) = registry.register(element, allocate: tokens.allocate)
        let id = WindowIdentifier(pid: app.pid, token: token, cgWindowID: PrivateBridge.windowID(for: element.raw))
        let descriptor = WindowClassifier.descriptor(
            id: id, state: state, classification: classification, app: app,
            capabilities: state.capabilities ?? [], windowIndex: index)
        tracked[token] = Tracked(element: element, descriptor: descriptor, listed: index != nil)
        if let bridge {
            do {
                try bridge.register(WindowChangeMapper.windowNotifications, on: element)
            } catch {
                if error.isElementGone {
                    untrack(token, emit: false)
                    return nil
                }
                _ = map(error, window: id)
            }
        }
        sink.emit(.appeared(descriptor))
        return token
    }

    /// Re-reads a tracked window and emits `changed` for every difference.
    private func refresh(token: UInt64, index: Int?, listed: Bool) throws(WindowEngineError) {
        guard var item = tracked[token] else { return }
        let id = item.descriptor.id
        let state: RawWindowState
        do {
            state = try WindowStateReader.read(item.element, includeCapabilities: false)
            isUnresponsive = false
        } catch {
            if error.isElementGone {
                untrack(token, emit: true)
                return
            }
            throw map(error, window: id)
        }
        var updated = item.descriptor
        if let frame = state.frame { updated.frame = frame }
        if let title = state.title { updated.title = title }
        updated.isMinimized = state.isMinimized
        updated.isFullscreen = state.isFullscreen
        updated.windowIndex = index
        let kinds = WindowChangeMapper.changes(from: item.descriptor, to: updated)
        item.descriptor = updated
        item.listed = listed
        tracked[token] = item
        for kind in kinds { sink.emit(.changed(updated, kind)) }
    }

    private func untrack(_ token: UInt64, emit: Bool) {
        guard let item = tracked.removeValue(forKey: token) else { return }
        registry.remove(token: token)
        echoes.forget(token)
        minimizeEchoes[token] = nil
        bridge?.unregister(WindowChangeMapper.windowNotifications, on: item.element)
        if emit { sink.emit(.disappeared(item.descriptor.id)) }
    }

    /// Fresh descriptor, or `nil` when the window is gone (which also emits `disappeared`).
    func descriptor(token: UInt64) throws(WindowEngineError) -> WindowDescriptor? {
        guard let item = tracked[token] else { return nil }
        try refresh(token: token, index: item.descriptor.windowIndex, listed: item.listed)
        return tracked[token]?.descriptor
    }

    /// The tracked window AX reports as this app's focused window, if any.
    func focusedWindow() throws(WindowEngineError) -> WindowIdentifier? {
        let element = try ax(nil) { () throws(AXFailure) in
            try WindowStateReader.optional { () throws(AXFailure) in try appElement.element(kAXFocusedWindowAttribute) }
        }
        guard let element else { return nil }
        if let token = registry.token(for: element) { return identifier(token) }
        // A focused window we have not seen yet (its created notification may be pending).
        if let token = try track(element, index: nil) { return identifier(token) }
        return nil
    }

    // MARK: - Notifications

    private func handle(_ note: AXNotificationEvent) async {
        guard !terminated else { return }
        do {
            switch WindowChangeMapper.meaning(of: note.name) {
            case .created:
                try handleCreated(note.element, attempt: 0)
            case .destroyed:
                guard let token = registry.token(for: note.element), let item = tracked[token] else { return }
                let valid = try ax(item.descriptor.id) { () throws(AXFailure) in try WindowStateReader.isValid(item.element) }
                if !valid { untrack(token, emit: true) }
            case .change(let kind):
                guard let token = registry.token(for: note.element) else { return }
                try handleChange(kind, token: token)
            case .focusChanged:
                if note.name == kAXFocusedWindowChangedNotification as String || note.name == kAXMainWindowChangedNotification as String {
                    sink.focusCandidate(pid: app.pid, window: try focusedWindow())
                }
            case .appVisibilityChanged:
                appHidden = note.name == kAXApplicationHiddenNotification as String
            case .unknown:
                return
            }
        } catch {
            // Errors were already mapped (unresponsive / permission events emitted). Missed
            // changes are picked up by the next reconciliation.
        }
    }

    private static let createdRetryDelays: [Duration] = [.milliseconds(100), .milliseconds(300), .milliseconds(1000)]

    /// New windows often report `AXUnknown` or no title for a moment after creation.
    private func handleCreated(_ element: AXElement, attempt: Int) throws(WindowEngineError) {
        guard !terminated, registry.token(for: element) == nil else { return }
        let index = (try? appElement.elements(kAXWindowsAttribute))?.firstIndex(of: element)
        if try track(element, index: index) != nil { return }
        guard attempt < Self.createdRetryDelays.count else { return }
        let delay = Self.createdRetryDelays[attempt]
        Task { [weak self] in
            try? await Task.sleep(for: delay)
            try? await self?.handleCreated(element, attempt: attempt + 1)
        }
    }

    private func handleChange(_ kind: WindowChangeKind, token: UInt64) throws(WindowEngineError) {
        guard var item = tracked[token] else { return }
        let id = item.descriptor.id
        let before = item.descriptor
        switch kind {
        case .moved, .resized:
            guard let frame = try ax(id, { () throws(AXFailure) in try item.element.frame() }) else { return }
            item.descriptor.frame = frame
            let echo = echoes.isEcho(kind == .moved ? .moved : .resized, observed: frame, for: token, now: monotonicNanos())
            var fullscreenChanged = false
            if kind == .resized {
                let fullscreen = try ax(id) { () throws(AXFailure) in
                    try WindowStateReader.optional { () throws(AXFailure) in try item.element.bool(AXAttributeName.fullScreen) }
                } ?? item.descriptor.isFullscreen
                fullscreenChanged = fullscreen != before.isFullscreen
                item.descriptor.isFullscreen = fullscreen
            }
            tracked[token] = item
            if fullscreenChanged { sink.emit(.changed(item.descriptor, .fullscreenChanged)) }
            guard !echo else { return }
            let changed = kind == .moved
                ? !FrameMath.originsMatch(before.frame.origin, frame.origin, tolerance: 0.5)
                : !FrameMath.sizesMatch(before.frame.size, frame.size, tolerance: 0.5)
            if changed { sink.emit(.changed(item.descriptor, kind)) }
        case .titleChanged:
            let title = try ax(id) { () throws(AXFailure) in
                try WindowStateReader.optional { () throws(AXFailure) in try item.element.string(kAXTitleAttribute) }
            } ?? before.title
            guard title != before.title else { return }
            item.descriptor.title = title
            tracked[token] = item
            sink.emit(.changed(item.descriptor, .titleChanged))
        case .minimized, .deminimized:
            let minimized = try ax(id) { () throws(AXFailure) in
                try WindowStateReader.optional { () throws(AXFailure) in try item.element.bool(kAXMinimizedAttribute) }
            } ?? (kind == .minimized)
            item.descriptor.isMinimized = minimized
            tracked[token] = item
            if let pending = minimizeEchoes[token], pending.minimized == minimized, monotonicNanos() <= pending.deadline {
                minimizeEchoes[token] = nil
                return
            }
            guard minimized != before.isMinimized else { return }
            sink.emit(.changed(item.descriptor, minimized ? .minimized : .deminimized))
        case .fullscreenChanged:
            try refresh(token: token, index: before.windowIndex, listed: item.listed)
        }
    }

    // MARK: - Operations

    private func require(_ token: UInt64) throws(WindowEngineError) -> Tracked {
        guard let item = tracked[token] else { throw .windowGone(identifier(token)) }
        return item
    }

    /// ADR-0007: EUI off during the move, size → position → size across displays, read back,
    /// ±1 pt → success, otherwise `.rejected(actual)`.
    func setFrame(_ target: CGRect, token: UInt64) async throws(WindowEngineError) -> CGRect {
        var item = try require(token)
        let id = item.descriptor.id
        guard !item.descriptor.capabilities.isDisjoint(with: [.move, .resize]) else {
            throw .unsupported(id, operation: "setFrame")
        }
        let current = try ax(id) { () throws(AXFailure) in try item.element.frame() }
        let steps = FrameMath.plan(
            current: current, target: target,
            crossesDisplays: FrameMath.crossesDisplays(current: current, target: target,
                                                       displays: FrameMath.activeDisplayBounds()))
        if steps.isEmpty, let current {
            item.descriptor.frame = current
            tracked[token] = item
            return current
        }

        echoes.expect(target, for: token, now: monotonicNanos())
        let euiWasOn = try withEnhancedUIOff(id)
        var setFailure: AXFailure?
        for step in steps {
            do {
                switch step {
                case .size(let size): try item.element.setSize(size, for: kAXSizeAttribute)
                case .position(let origin): try item.element.setPoint(origin, for: kAXPositionAttribute)
                }
            } catch {
                // E10: error codes lie in both directions. Stop only when the app is gone or
                // hung; otherwise keep going and let the read-back decide.
                if WindowStateReader.isFatal(error) {
                    restoreEnhancedUI(euiWasOn)
                    throw map(error, window: id)
                }
                if setFailure == nil { setFailure = error }
            }
        }
        var actual = try await readBackFrame(item.element, id: id, target: target)
        // Snap-back: some apps (Chrome with a full-height window) ignore a small shrink and keep the
        // larger size, but accept the same size when approached from below (owner test 2026-12-01).
        // Retry once: undershoot by 10%, then the target.
        if case .rejected = FrameMath.verdict(requested: target, actual: actual),
           actual.width > target.width + 1 || actual.height > target.height + 1 {
            let under = CGSize(width: (target.width * 0.9).rounded(), height: (target.height * 0.9).rounded())
            for size in [under, target.size] {
                do { try item.element.setSize(size, for: kAXSizeAttribute) } catch {
                    if WindowStateReader.isFatal(error) { restoreEnhancedUI(euiWasOn); throw map(error, window: id) }
                }
            }
            if !FrameMath.originsMatch(actual.origin, target.origin, tolerance: 0.5) {
                try? item.element.setPoint(target.origin, for: kAXPositionAttribute)
            }
            actual = try await readBackFrame(item.element, id: id, target: target)
        }
        restoreEnhancedUI(euiWasOn)
        let now = monotonicNanos()
        echoes.expect(target, for: token, now: now)
        echoes.expect(actual, for: token, now: now)
        item.descriptor.frame = actual
        tracked[token] = item

        switch FrameMath.verdict(requested: target, actual: actual) {
        case .accepted(let frame):
            return frame
        case .rejected(let frame):
            if let setFailure, setFailure.isUnsupported {
                throw .unsupported(id, operation: setFailure.operation)
            }
            throw .rejected(id, requested: target, actual: frame)
        }
    }

    /// Reads the frame back, polling briefly for apps that apply it asynchronously.
    private func readBackFrame(_ element: AXElement, id: WindowIdentifier, target: CGRect) async throws(WindowEngineError) -> CGRect {
        let deadline = monotonicNanos() + 120_000_000
        var last: CGRect?
        while true {
            last = try ax(id) { () throws(AXFailure) in try element.frame() }
            if let last, FrameMath.edgesMatch(last, target) { return last }
            if monotonicNanos() >= deadline { break }
            try? await Task.sleep(for: .milliseconds(15))
        }
        guard let last else { throw .axFailure(code: AXError.noValue.rawValue, operation: "read back frame") }
        return last
    }

    /// Turns `AXEnhancedUserInterface` off when it is on (E10: position sets are silently
    /// ignored with it on). Returns whether it was on. Verified by read-back, not error code.
    private func withEnhancedUIOff(_ id: WindowIdentifier) throws(WindowEngineError) -> Bool {
        let on = try ax(id) { () throws(AXFailure) in
            try WindowStateReader.optional { () throws(AXFailure) in
                try appElement.bool(AXAttributeName.enhancedUserInterface)
            }
        } ?? false
        guard on else { return false }
        try? appElement.setBool(false, for: AXAttributeName.enhancedUserInterface)
        return true
    }

    private func restoreEnhancedUI(_ wasOn: Bool) {
        guard wasOn else { return }
        try? appElement.setBool(true, for: AXAttributeName.enhancedUserInterface)
    }

    /// ADR-0007 focus path: `AXFrontmost` on the app, `AXMain` + `AXRaise` on the window, then
    /// confirmation through the system-wide focused application and its focused window.
    func focus(token: UInt64) async throws(WindowEngineError) {
        let item = try require(token)
        let id = item.descriptor.id
        var lastFailure: AXFailure?
        func attempt(_ body: () throws(AXFailure) -> Void) throws(WindowEngineError) {
            do { try body() } catch {
                if WindowStateReader.isFatal(error) { throw map(error, window: id) }
                lastFailure = error
            }
        }
        try attempt { () throws(AXFailure) in try appElement.setBool(true, for: kAXFrontmostAttribute) }
        try attempt { () throws(AXFailure) in try item.element.setBool(true, for: kAXMainAttribute) }
        try attempt { () throws(AXFailure) in try item.element.perform(kAXRaiseAction) }

        if try await waitForFocus(item.element, id: id, within: 400_000_000) { return confirmFocus(id) }
        // Reinforce with app activation (optional per ADR-0007), then raise again.
        await activateApp()
        try attempt { () throws(AXFailure) in try item.element.perform(kAXRaiseAction) }
        if try await waitForFocus(item.element, id: id, within: 400_000_000) { return confirmFocus(id) }
        let detail = lastFailure.map { " (last AX error: \($0))" } ?? ""
        throw .axFailure(code: AXError.failure.rawValue, operation: "focus not confirmed\(detail)")
    }

    private func confirmFocus(_ id: WindowIdentifier) {
        sink.setActivePID(app.pid)
        sink.focusCandidate(pid: app.pid, window: id)
    }

    private func activateApp() async {
        let pid = app.pid
        await MainActor.run {
            _ = NSRunningApplication(processIdentifier: pid)?.activate(options: [])
        }
    }

    private func waitForFocus(_ element: AXElement, id: WindowIdentifier, within nanos: UInt64) async throws(WindowEngineError) -> Bool {
        let system = AXElement.systemWide
        try? system.setMessagingTimeout(timeout)
        let deadline = monotonicNanos() + nanos
        repeat {
            if let focusedApp = try? system.element(kAXFocusedApplicationAttribute),
               (try? focusedApp.pid()) == app.pid {
                let window = try ax(id) { () throws(AXFailure) in
                    try WindowStateReader.optional { () throws(AXFailure) in try appElement.element(kAXFocusedWindowAttribute) }
                }
                if window == element { return true }
            }
            try? await Task.sleep(for: .milliseconds(5))
        } while monotonicNanos() < deadline
        return false
    }

    func setVisibility(_ visibility: WindowVisibility, token: UInt64, strategy: VisibilityStrategyKind) async throws(WindowEngineError) {
        var item = try require(token)
        let id = item.descriptor.id
        switch (strategy, visibility) {
        case (.occlusion, _):
            // Occlusion hides a window by raising the active member above it (focus); there is
            // nothing to do to the inactive window itself. Make sure it still exists.
            let valid = try ax(id) { () throws(AXFailure) in try WindowStateReader.isValid(item.element) }
            if !valid {
                untrack(token, emit: true)
                throw .windowGone(id)
            }

        case (.park, .hidden):
            guard item.descriptor.capabilities.contains(.move) else { throw .unsupported(id, operation: "park") }
            guard let current = try ax(id, { () throws(AXFailure) in try item.element.frame() }) else {
                throw .axFailure(code: AXError.noValue.rawValue, operation: "read frame for park")
            }
            let displays = FrameMath.activeDisplayBounds()
            if FrameMath.isParked(current, displays: displays) { return }
            let display = FrameMath.displayIndex(for: current, in: displays).map { displays[$0] } ?? displays.first ?? current
            let target = FrameMath.parkFrame(for: current, on: display)
            item.parkedFrom = current
            tracked[token] = item
            echoes.expect(target, for: token, now: monotonicNanos())
            let euiWasOn = try withEnhancedUIOff(id)
            do { try item.element.setPoint(target.origin, for: kAXPositionAttribute) } catch {
                if WindowStateReader.isFatal(error) {
                    restoreEnhancedUI(euiWasOn)
                    throw map(error, window: id)
                }
            }
            restoreEnhancedUI(euiWasOn)
            guard let actual = try ax(id, { () throws(AXFailure) in try item.element.frame() }) else {
                throw .axFailure(code: AXError.noValue.rawValue, operation: "read back park")
            }
            echoes.expect(actual, for: token, now: monotonicNanos())
            item.descriptor.frame = actual
            tracked[token] = item
            guard FrameMath.isParked(actual, displays: displays) else {
                throw .rejected(id, requested: target, actual: actual)
            }

        case (.park, .visible):
            guard let restore = item.parkedFrom else { return }
            _ = try await setFrame(restore, token: token)
            tracked[token]?.parkedFrom = nil

        case (.minimize, _):
            guard item.descriptor.capabilities.contains(.minimize) else { throw .unsupported(id, operation: "minimize") }
            let wantMinimized = visibility == .hidden
            minimizeEchoes[token] = (wantMinimized, monotonicNanos() + 2_000_000_000)
            // The (de)minimize animation keeps the app's main thread busy, so AX requests can time
            // out while it runs. That is expected here: a timeout during this window is "not yet",
            // not "unresponsive". Only element-gone / permission errors are fatal.
            do { try item.element.setBool(wantMinimized, for: kAXMinimizedAttribute) } catch {
                if WindowStateReader.isFatal(error), !error.isTimeoutLike { throw map(error, window: id) }
            }
            // E12: the set returns at once but the animation is asynchronous. Poll.
            let deadline = monotonicNanos() + 1_500_000_000
            var lastTimedOut = false
            while true {
                do {
                    let state = try WindowStateReader.optional { () throws(AXFailure) in
                        try item.element.bool(kAXMinimizedAttribute)
                    }
                    lastTimedOut = false
                    if state == wantMinimized {
                        isUnresponsive = false
                        tracked[token]?.descriptor.isMinimized = wantMinimized
                        return
                    }
                } catch {
                    guard error.isTimeoutLike else { throw map(error, window: id) }
                    lastTimedOut = true
                }
                if monotonicNanos() >= deadline { break }
                try? await Task.sleep(for: .milliseconds(20))
            }
            minimizeEchoes[token] = nil
            if lastTimedOut { throw map(AXFailure(code: AXError.cannotComplete.rawValue, operation: "get \(kAXMinimizedAttribute)"), window: id) }
            throw .axFailure(code: AXError.failure.rawValue,
                             operation: wantMinimized ? "minimize not confirmed" : "deminimize not confirmed")

        case (.hideApp, _):
            let wantHidden = visibility == .hidden
            if wantHidden {
                let count = try ax(id) { () throws(AXFailure) in try appElement.elements(kAXWindowsAttribute) }.count
                guard count == 1 else {
                    throw .unsupported(id, operation: "hideApp requires the app to have exactly one window (has \(count))")
                }
            }
            do { try appElement.setBool(wantHidden, for: kAXHiddenAttribute) } catch {
                if WindowStateReader.isFatal(error) { throw map(error, window: id) }
            }
            if try await waitForAppHidden(wantHidden, id: id) { return }
            // Fallback: NSRunningApplication. Its return value is unreliable (E12), so verify.
            let pid = app.pid
            await MainActor.run {
                guard let running = NSRunningApplication(processIdentifier: pid) else { return }
                _ = wantHidden ? running.hide() : running.unhide()
            }
            if try await waitForAppHidden(wantHidden, id: id) { return }
            throw .axFailure(code: AXError.failure.rawValue,
                             operation: wantHidden ? "hide app not confirmed" : "unhide app not confirmed")
        }
    }

    private func waitForAppHidden(_ hidden: Bool, id: WindowIdentifier) async throws(WindowEngineError) -> Bool {
        let deadline = monotonicNanos() + 1_000_000_000
        repeat {
            let state = try ax(id) { () throws(AXFailure) in
                try WindowStateReader.optional { () throws(AXFailure) in try appElement.bool(kAXHiddenAttribute) }
            }
            if state == hidden {
                appHidden = hidden
                return true
            }
            try? await Task.sleep(for: .milliseconds(20))
        } while monotonicNanos() < deadline
        return false
    }

    /// Sets `AXFullScreen` (ADR-0014). Apps ignore it mid-transition; the caller verifies.
    func setFullscreen(_ fullscreen: Bool, token: UInt64) throws(WindowEngineError) {
        let item = try require(token)
        let id = item.descriptor.id
        try ax(id) { () throws(AXFailure) in try item.element.setBool(fullscreen, for: AXAttributeName.fullScreen) }
    }

    /// Presses the close button. Success means the press was delivered; the window may stay
    /// (save prompt, L-26). `disappeared` follows when the element is actually destroyed.
    func close(token: UInt64) throws(WindowEngineError) {
        let item = try require(token)
        let id = item.descriptor.id
        let button = try ax(id) { () throws(AXFailure) in
            try WindowStateReader.optional { () throws(AXFailure) in try item.element.element(kAXCloseButtonAttribute) }
        }
        guard let button else { throw .unsupported(id, operation: "close (no close button)") }
        try? button.setMessagingTimeout(timeout)
        try ax(id) { () throws(AXFailure) in try button.perform(kAXPressAction) }
    }
}
