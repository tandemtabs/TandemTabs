import ApplicationServices
import Foundation

/// A dedicated thread running its own `CFRunLoop`, used to deliver one app's `AXObserver`
/// callbacks (PROJECT_PLAN §3.4). Never the main thread, so a hung app cannot stall the UI
/// or other apps' observers.
final class RunLoopThread: @unchecked Sendable {
    private let lock = NSLock()
    private var runLoop: CFRunLoop?
    private var thread: Thread?
    private var stopped = false

    /// Starts the thread and returns once its run loop exists. `anchor` is kept alive until
    /// the thread exits, so a callback still running during teardown never sees a freed refcon.
    init(name: String, anchor: (any Sendable)? = nil) {
        let ready = DispatchSemaphore(value: 0)
        let thread = Thread { [self] in
            withExtendedLifetime(anchor) {
                let current = CFRunLoopGetCurrent()!
                // A run loop with no sources exits immediately; keep a no-op source attached.
                var context = CFRunLoopSourceContext()
                let keepAlive = CFRunLoopSourceCreate(nil, 0, &context)
                CFRunLoopAddSource(current, keepAlive, .defaultMode)
                self.lock.withLock { self.runLoop = current }
                ready.signal()
                while !(self.lock.withLock { self.stopped }) {
                    CFRunLoopRunInMode(.defaultMode, 1, false)
                }
                CFRunLoopRemoveSource(current, keepAlive, .defaultMode)
            }
        }
        thread.name = name
        thread.qualityOfService = .userInteractive
        self.thread = thread
        thread.start()
        ready.wait()
    }

    func add(_ source: CFRunLoopSource) {
        guard let runLoop = lock.withLock({ runLoop }) else { return }
        CFRunLoopAddSource(runLoop, source, .defaultMode)
        CFRunLoopWakeUp(runLoop)
    }

    func remove(_ source: CFRunLoopSource) {
        guard let runLoop = lock.withLock({ runLoop }) else { return }
        CFRunLoopRemoveSource(runLoop, source, .defaultMode)
    }

    func stop() {
        let runLoop = lock.withLock { () -> CFRunLoop? in
            stopped = true
            return self.runLoop
        }
        if let runLoop {
            CFRunLoopStop(runLoop)
            CFRunLoopWakeUp(runLoop)
        }
    }
}

/// One AX notification as delivered to an observer callback.
struct AXNotificationEvent: @unchecked Sendable {
    let name: String
    let element: AXElement
}

/// The refcon passed to `AXObserverAddNotification`. It forwards callbacks (observer thread)
/// into an `AsyncStream` consumed in order by the owning `AppSession`.
final class AXNotificationRelay: @unchecked Sendable {
    let continuation: AsyncStream<AXNotificationEvent>.Continuation

    init(continuation: AsyncStream<AXNotificationEvent>.Continuation) {
        self.continuation = continuation
    }

    var refcon: UnsafeMutableRawPointer { Unmanaged.passUnretained(self).toOpaque() }
}

private let observerCallback: AXObserverCallback = { _, element, notification, refcon in
    guard let refcon else { return }
    let relay = Unmanaged<AXNotificationRelay>.fromOpaque(refcon).takeUnretainedValue()
    relay.continuation.yield(AXNotificationEvent(name: notification as String, element: AXElement(element)))
}

/// Owns one app's `AXObserver`, its run-loop thread and the relay. All registration calls are
/// IPC into the target app; callers run them off the main thread (on the session executor).
final class AXObserverBridge: @unchecked Sendable {
    let pid: pid_t
    private let observer: AXObserver
    private let thread: RunLoopThread
    private let relay: AXNotificationRelay
    private let lock = NSLock()
    private var invalidated = false

    let notifications: AsyncStream<AXNotificationEvent>

    init(pid: pid_t) throws(AXFailure) {
        var created: AXObserver?
        let err = AXObserverCreate(pid, observerCallback, &created)
        guard err == .success, let created else { throw AXFailure(err, operation: "AXObserverCreate") }
        observer = created
        self.pid = pid
        let (stream, continuation) = AsyncStream<AXNotificationEvent>.makeStream(bufferingPolicy: .unbounded)
        notifications = stream
        relay = AXNotificationRelay(continuation: continuation)
        thread = RunLoopThread(name: "TandemTabs.AXObserver.\(pid)", anchor: relay)
        thread.add(AXObserverGetRunLoopSource(observer))
    }

    /// Registers `notifications` on `element`. Already-registered is not an error. Returns the
    /// first real failure (unsupported notifications are ignored).
    func register(_ notifications: [String], on element: AXElement) throws(AXFailure) {
        for name in notifications {
            let err = AXObserverAddNotification(observer, element.raw, name as CFString, relay.refcon)
            switch err {
            case .success, .notificationAlreadyRegistered, .notificationUnsupported, .actionUnsupported:
                continue
            default:
                throw AXFailure(err, operation: "observe \(name)")
            }
        }
    }

    func unregister(_ notifications: [String], on element: AXElement) {
        for name in notifications {
            _ = AXObserverRemoveNotification(observer, element.raw, name as CFString)
        }
    }

    /// Stops delivery and ends the stream. Idempotent.
    func invalidate() {
        let first = lock.withLock { () -> Bool in
            defer { invalidated = true }
            return !invalidated
        }
        guard first else { return }
        thread.remove(AXObserverGetRunLoopSource(observer))
        thread.stop()
        relay.continuation.finish()
    }

    deinit { invalidate() }
}
