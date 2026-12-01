import Foundation
import TandemCore

/// Thread-safe fan-in for engine events. Sessions and the engine yield here; it owns the
/// single `AsyncStream` continuation and the little bit of global state that dedupes events:
/// which app is active (only its focused window is reported) and the last focused window.
final class EventSink: @unchecked Sendable {
    private let lock = NSLock()
    private let continuation: AsyncStream<WindowEvent>.Continuation
    private var activePID: pid_t?
    private var lastFocused: WindowIdentifier??
    private var finished = false
    /// Optional tap for diagnostics and tests.
    private let tap: (@Sendable (WindowEvent) -> Void)?

    init(continuation: AsyncStream<WindowEvent>.Continuation, tap: (@Sendable (WindowEvent) -> Void)? = nil) {
        self.continuation = continuation
        self.tap = tap
    }

    func emit(_ event: WindowEvent) {
        let send = lock.withLock { () -> Bool in
            guard !finished else { return false }
            if case .disappeared(let id) = event, case .some(.some(let focused)) = lastFocused, focused == id {
                lastFocused = .none  // unknown: the next report goes out
            }
            return true
        }
        guard send else { return }
        tap?(event)
        continuation.yield(event)
    }

    var currentActivePID: pid_t? { lock.withLock { activePID } }

    func setActivePID(_ pid: pid_t?) {
        lock.withLock { activePID = pid }
    }

    /// Reports `id` (a window of `pid`, or `nil` for "no tracked window") as focused when
    /// `pid` is the active app and it differs from the last report.
    func focusCandidate(pid: pid_t, window id: WindowIdentifier?) {
        let send = lock.withLock { () -> Bool in
            guard !finished, activePID == pid else { return false }
            if case .some(let last) = lastFocused, last == id { return false }
            lastFocused = .some(id)
            return true
        }
        guard send else { return }
        let event = WindowEvent.focused(id)
        tap?(event)
        continuation.yield(event)
    }

    /// Emits `.focused(id)` unconditionally (initial state after discovery) and makes it the
    /// dedupe baseline.
    func reportInitialFocus(_ id: WindowIdentifier?) {
        let send = lock.withLock { () -> Bool in
            guard !finished else { return false }
            lastFocused = .some(id)
            return true
        }
        guard send else { return }
        let event = WindowEvent.focused(id)
        tap?(event)
        continuation.yield(event)
    }

    /// Clears the focus baseline for windows of a terminated app.
    func appTerminated(_ pid: pid_t) {
        lock.withLock {
            if case .some(.some(let focused)) = lastFocused, focused.pid == pid { lastFocused = .none }
            if activePID == pid { activePID = nil }
        }
    }

    func finish() {
        lock.withLock { finished = true }
        continuation.finish()
    }
}
