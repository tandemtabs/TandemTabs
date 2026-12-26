import CoreGraphics
import Darwin
import Foundation
import TandemCore

/// An in-memory `WindowManaging` implementation for tests, previews and the debug UI playground.
///
/// - Seeded with mock windows (see `FakeWindowEngine.mockWindows`).
/// - Records every protocol call in `calls`.
/// - Failures can be scripted per operation and per window (`script(_:on:window:times:)`).
/// - Engine-initiated changes (`setFrame`, `setVisibility`) do not emit events, matching the
///   real engine's echo suppression. External changes are simulated with the `simulate…` methods.
public actor FakeWindowEngine: WindowManaging {
    // MARK: Types

    /// The protocol operations that can be recorded and scripted.
    public enum Operation: String, Sendable, Hashable, CaseIterable {
        case discoverWindows, descriptor, setFrame, focus, setVisibility, close, setFullscreen
    }

    /// One recorded protocol call, in call order.
    public enum Call: Sendable, Equatable {
        case discoverWindows
        case descriptor(WindowIdentifier)
        case setFrame(CGRect, WindowIdentifier)
        case focus(WindowIdentifier)
        case setVisibility(WindowVisibility, WindowIdentifier, VisibilityStrategyKind)
        case close(WindowIdentifier)
        case setFullscreen(Bool, WindowIdentifier)

        public var operation: Operation {
            switch self {
            case .discoverWindows: .discoverWindows
            case .descriptor: .descriptor
            case .setFrame: .setFrame
            case .focus: .focus
            case .setVisibility: .setVisibility
            case .close: .close
            case .setFullscreen: .setFullscreen
            }
        }
    }

    /// A scripted failure.
    public enum Failure: Sendable, Equatable {
        /// `setFrame` only: the app applies `actual` instead of the request and the call throws `.rejected`.
        case rejectFrame(actual: CGRect)
        /// Throws `.windowGone`. The window is also removed and `.disappeared` is emitted.
        case windowGone
        /// Throws `.timeout(pid)` after the optional delay (simulates a hung app).
        case timeout(after: Duration = .zero)
        /// Throws the given error verbatim.
        case error(WindowEngineError)
    }

    private struct Rule {
        let operation: Operation
        let window: WindowIdentifier?
        let failure: Failure
        /// `nil` means "forever".
        var remaining: Int?
    }

    // MARK: State

    public nonisolated let events: AsyncStream<WindowEvent>
    private nonisolated let continuation: AsyncStream<WindowEvent>.Continuation

    /// Live windows in z-order-independent insertion order.
    public private(set) var windows: [WindowDescriptor]
    public private(set) var calls: [Call] = []
    public private(set) var focusedWindow: WindowIdentifier?
    public private(set) var visibility: [WindowIdentifier: WindowVisibility] = [:]
    /// Calls touching these PIDs throw `.timeout`.
    public private(set) var unresponsivePIDs: Set<pid_t> = []
    public var isPermissionGranted: Bool = true
    /// Per-window minimum size. `setFrame` clamps to it and throws `.rejected`, like a real app.
    public private(set) var minimumSizes: [WindowIdentifier: CGSize] = [:]

    /// Windows hidden as background native tabs (ADR-0009): left out of `discoverWindows`, but
    /// `descriptor(for:)` still answers.
    public private(set) var hiddenNativeTabs: Set<WindowIdentifier> = []

    private var rules: [Rule] = []
    private var nextToken: UInt64

    public init(windows: [WindowDescriptor] = FakeWindowEngine.mockWindows) {
        let (stream, continuation) = AsyncStream<WindowEvent>.makeStream(bufferingPolicy: .unbounded)
        self.events = stream
        self.continuation = continuation
        self.windows = windows
        self.nextToken = (windows.map(\.id.token).max() ?? 0) + 1
    }

    deinit { continuation.finish() }

    // MARK: WindowManaging

    public func discoverWindows() async throws(WindowEngineError) -> [WindowDescriptor] {
        calls.append(.discoverWindows)
        try await applyRules(.discoverWindows, window: nil)
        guard isPermissionGranted else { throw .permissionDenied }
        return windows.filter { !hiddenNativeTabs.contains($0.id) }
    }

    public func descriptor(for id: WindowIdentifier) async throws(WindowEngineError) -> WindowDescriptor? {
        calls.append(.descriptor(id))
        try await preflight(.descriptor, id)
        return windows.first { $0.id == id }
    }

    @discardableResult
    public func setFrame(_ frame: CGRect, for id: WindowIdentifier) async throws(WindowEngineError) -> CGRect {
        calls.append(.setFrame(frame, id))
        if let rejected = consumeRejectRule(for: id) {
            try requireWindow(id)
            update(id) { $0.frame = rejected }
            throw .rejected(id, requested: frame, actual: rejected)
        }
        try await preflight(.setFrame, id)
        let index = try requireWindow(id)
        guard windows[index].capabilities.contains(.move) || windows[index].capabilities.contains(.resize) else {
            throw .unsupported(id, operation: "setFrame")
        }
        var applied = frame
        if let minimum = minimumSizes[id] {
            applied.size.width = max(applied.size.width, minimum.width)
            applied.size.height = max(applied.size.height, minimum.height)
        }
        windows[index].frame = applied
        if applied != frame {
            throw .rejected(id, requested: frame, actual: applied)
        }
        return applied
    }

    /// Apps hidden with the `.hideApp` strategy (⌘H).
    public private(set) var hiddenPIDs: Set<pid_t> = []

    public func focus(_ id: WindowIdentifier) async throws(WindowEngineError) {
        calls.append(.focus(id))
        try await preflight(.focus, id)
        try requireWindow(id)
        focusedWindow = id
        hiddenPIDs.remove(id.pid) // activating an app unhides it
        hiddenNativeTabs.remove(id) // raising a background native tab selects it
        continuation.yield(.focused(id))
    }

    public func setVisibility(
        _ visibility: WindowVisibility,
        for id: WindowIdentifier,
        strategy: VisibilityStrategyKind
    ) async throws(WindowEngineError) {
        calls.append(.setVisibility(visibility, id, strategy))
        try await preflight(.setVisibility, id)
        try requireWindow(id)
        self.visibility[id] = visibility
        if strategy == .minimize {
            update(id) { $0.isMinimized = visibility == .hidden }
        }
        if strategy == .hideApp {
            if visibility == .hidden { hiddenPIDs.insert(id.pid) } else { hiddenPIDs.remove(id.pid) }
        }
    }

    public func close(_ id: WindowIdentifier) async throws(WindowEngineError) {
        calls.append(.close(id))
        try await preflight(.close, id)
        let index = try requireWindow(id)
        guard windows[index].capabilities.contains(.close) else {
            throw .unsupported(id, operation: "close")
        }
        removeWindow(id)
    }

    /// Applies at once and emits `.fullscreenChanged`, like a finished transition. With
    /// `ignoresFullscreenExit` set, the first `count` exit requests are ignored (mid-transition).
    public func setFullscreen(_ fullscreen: Bool, for id: WindowIdentifier) async throws(WindowEngineError) {
        calls.append(.setFullscreen(fullscreen, id))
        try await preflight(.setFullscreen, id)
        _ = try requireWindow(id)
        if !fullscreen, ignoredFullscreenExits > 0 {
            ignoredFullscreenExits -= 1
            return
        }
        let restored = fullscreenRestoreFrames.removeValue(forKey: id)
        simulateChange(id, .fullscreenChanged) {
            $0.isFullscreen = fullscreen
            if !fullscreen, let restored { $0.frame = restored }
        }
    }

    /// Exit requests to ignore (an app still animating into full screen).
    public var ignoredFullscreenExits = 0
    /// Frames windows return to when leaving full screen (set by `simulateEnterFullscreen`).
    private var fullscreenRestoreFrames: [WindowIdentifier: CGRect] = [:]

    /// The user presses the green button: the window goes full screen on `screen`.
    public func simulateEnterFullscreen(_ id: WindowIdentifier, screen: CGRect) {
        guard let current = windows.first(where: { $0.id == id }) else { return }
        fullscreenRestoreFrames[id] = current.frame
        simulateChange(id, .fullscreenChanged) { $0.isFullscreen = true; $0.frame = screen }
    }

    public func setIgnoredFullscreenExits(_ count: Int) { ignoredFullscreenExits = count }

    // MARK: Scripting

    /// Makes the next `times` calls of `operation` (optionally only for `window`) fail.
    /// Pass `times: nil` to fail until `clearScriptedFailures()`.
    public func script(_ failure: Failure, on operation: Operation, window: WindowIdentifier? = nil, times: Int? = 1) {
        rules.append(Rule(operation: operation, window: window, failure: failure, remaining: times))
    }

    public func clearScriptedFailures() { rules.removeAll() }

    public func resetCalls() { calls.removeAll() }

    public func calls(of operation: Operation) -> [Call] {
        calls.filter { $0.operation == operation }
    }

    public func setMinimumSize(_ size: CGSize?, for id: WindowIdentifier) {
        minimumSizes[id] = size
    }

    // MARK: Simulating external changes (these emit events)

    /// Adds a window as if an app opened it. A token is assigned when `token` is nil.
    @discardableResult
    public func simulateWindowOpened(
        pid: pid_t,
        bundleIdentifier: String?,
        appName: String,
        title: String,
        frame: CGRect = CGRect(x: 200, y: 200, width: 900, height: 600)
    ) -> WindowDescriptor {
        let id = WindowIdentifier(pid: pid, token: nextToken)
        nextToken += 1
        let descriptor = WindowDescriptor(
            id: id, bundleIdentifier: bundleIdentifier, appName: appName, title: title, frame: frame
        )
        windows.append(descriptor)
        continuation.yield(.appeared(descriptor))
        return descriptor
    }

    /// Removes a window as if the user closed it.
    public func simulateWindowClosed(_ id: WindowIdentifier) {
        removeWindow(id)
    }

    public func simulateTitleChange(_ id: WindowIdentifier, to title: String) {
        guard let descriptor = update(id, { $0.title = title }) else { return }
        continuation.yield(.changed(descriptor, .titleChanged))
    }

    public func simulateUserMove(_ id: WindowIdentifier, to frame: CGRect) {
        guard let descriptor = update(id, { $0.frame = frame }) else { return }
        continuation.yield(.changed(descriptor, .moved))
    }

    /// Changes a window as the user or the app would (minimize, fullscreen, resize…) and emits
    /// `.changed(descriptor, kind)`.
    @discardableResult
    public func simulateChange(
        _ id: WindowIdentifier,
        _ kind: WindowChangeKind,
        _ change: @Sendable (inout WindowDescriptor) -> Void
    ) -> WindowDescriptor? {
        guard let descriptor = update(id, change) else { return nil }
        continuation.yield(.changed(descriptor, kind))
        return descriptor
    }

    /// Hides or shows a window as a background native tab (ADR-0009). Emits nothing, like the
    /// real engine; the coordinator notices on reconciliation.
    public func simulateNativeTabHidden(_ id: WindowIdentifier, _ hidden: Bool = true) {
        if hidden { hiddenNativeTabs.insert(id) } else { hiddenNativeTabs.remove(id) }
    }

    public func simulateFocus(_ id: WindowIdentifier?) {
        focusedWindow = id
        continuation.yield(.focused(id))
    }

    /// Terminates the app: its windows disappear, then `.appTerminated` is emitted.
    public func simulateAppTerminated(_ pid: pid_t) {
        for window in windows where window.id.pid == pid {
            removeWindow(window.id)
        }
        unresponsivePIDs.remove(pid)
        continuation.yield(.appTerminated(pid))
    }

    /// Marks the app hung: subsequent calls for its windows throw `.timeout`.
    public func simulateAppUnresponsive(_ pid: pid_t, _ unresponsive: Bool = true) {
        if unresponsive {
            unresponsivePIDs.insert(pid)
            continuation.yield(.appUnresponsive(pid))
        } else {
            unresponsivePIDs.remove(pid)
        }
    }

    public func simulatePermissionChange(granted: Bool) {
        isPermissionGranted = granted
        continuation.yield(.permissionChanged(granted: granted))
    }

    /// Emits an arbitrary event without changing state.
    public func emit(_ event: WindowEvent) {
        continuation.yield(event)
    }

    /// Ends the event stream.
    public func finishEvents() {
        continuation.finish()
    }

    // MARK: Private

    private func preflight(_ operation: Operation, _ id: WindowIdentifier) async throws(WindowEngineError) {
        try await applyRules(operation, window: id)
        guard isPermissionGranted else { throw .permissionDenied }
        if unresponsivePIDs.contains(id.pid) { throw .timeout(id.pid) }
    }

    private func applyRules(_ operation: Operation, window: WindowIdentifier?) async throws(WindowEngineError) {
        guard let index = rules.firstIndex(where: { rule in
            rule.operation == operation && (rule.window == nil || rule.window == window)
                && !isRejectRule(rule)
        }) else { return }
        let failure = rules[index].failure
        consume(at: index)
        switch failure {
        case .rejectFrame:
            return
        case .windowGone:
            guard let window else { throw .axFailure(code: -25202, operation: operation.rawValue) }
            removeWindow(window)
            throw .windowGone(window)
        case let .timeout(delay):
            if delay > .zero { try? await Task.sleep(for: delay) }
            throw .timeout(window?.pid ?? 0)
        case let .error(error):
            throw error
        }
    }

    private func isRejectRule(_ rule: Rule) -> Bool {
        if case .rejectFrame = rule.failure { return true }
        return false
    }

    private func consumeRejectRule(for id: WindowIdentifier) -> CGRect? {
        guard let index = rules.firstIndex(where: { rule in
            rule.operation == .setFrame && (rule.window == nil || rule.window == id) && isRejectRule(rule)
        }), case let .rejectFrame(actual) = rules[index].failure else { return nil }
        consume(at: index)
        return actual
    }

    private func consume(at index: Int) {
        guard let remaining = rules[index].remaining else { return }
        if remaining <= 1 {
            rules.remove(at: index)
        } else {
            rules[index].remaining = remaining - 1
        }
    }

    @discardableResult
    private func requireWindow(_ id: WindowIdentifier) throws(WindowEngineError) -> Int {
        guard let index = windows.firstIndex(where: { $0.id == id }) else { throw .windowGone(id) }
        return index
    }

    @discardableResult
    private func update(_ id: WindowIdentifier, _ change: (inout WindowDescriptor) -> Void) -> WindowDescriptor? {
        guard let index = windows.firstIndex(where: { $0.id == id }) else { return nil }
        change(&windows[index])
        return windows[index]
    }

    private func removeWindow(_ id: WindowIdentifier) {
        guard let index = windows.firstIndex(where: { $0.id == id }) else { return }
        windows.remove(at: index)
        visibility[id] = nil
        minimumSizes[id] = nil
        hiddenNativeTabs.remove(id)
        if focusedWindow == id { focusedWindow = nil }
        continuation.yield(.disappeared(id))
    }
}

// MARK: - Mock data

extension FakeWindowEngine {
    /// Stable PIDs for the mock apps.
    public enum MockPID {
        public static let chrome: pid_t = 1001
        public static let terminal: pid_t = 1002
        public static let vsCode: pid_t = 1003
        public static let finder: pid_t = 1004
        public static let slack: pid_t = 1005
    }

    /// Six windows across Chrome, Terminal, VS Code, Finder and Slack.
    public static let mockWindows: [WindowDescriptor] = {
        let frame = CGRect(x: 240, y: 180, width: 1100, height: 720)
        func window(_ pid: pid_t, _ token: UInt64, _ bundle: String, _ app: String, _ title: String) -> WindowDescriptor {
            WindowDescriptor(
                id: WindowIdentifier(pid: pid, token: token),
                bundleIdentifier: bundle, appName: app, title: title, frame: frame
            )
        }
        return [
            window(MockPID.chrome, 1, "com.google.Chrome", "Google Chrome", "TandemTabs – Project Plan – Google Docs"),
            window(MockPID.chrome, 2, "com.google.Chrome", "Google Chrome", "Pull Request #12 · tandemtabs/TandemTabs"),
            window(MockPID.terminal, 3, "com.apple.Terminal", "Terminal", "~/TandemTabs — zsh — 120×40"),
            window(MockPID.vsCode, 4, "com.microsoft.VSCode", "Code", "TabBarViewModel.swift — TandemTabs"),
            window(MockPID.finder, 5, "com.apple.finder", "Finder", "Downloads"),
            window(MockPID.slack, 6, "com.tinyspeck.slackmacgap", "Slack", "#tandemtabs-dev — Slack"),
        ]
    }()

    /// Convenience lookup of a mock window ID by token.
    public static func mockID(_ token: UInt64) -> WindowIdentifier {
        mockWindows.first { $0.id.token == token }!.id
    }
}
