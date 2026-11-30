import Foundation

/// Coalesces bursts of values and runs `action` once with the latest value after
/// `delay` of quiet. Used to save state about 500 ms after the last change.
///
/// ```swift
/// let saver = Debouncer<[Workspace]>(delay: .milliseconds(500)) { workspaces in
///     try? await store.save(workspaces)
/// }
/// await saver.submit([workspace])
/// await saver.flush()   // on app termination
/// ```
public actor Debouncer<Value: Sendable> {
    public typealias Sleep = @Sendable (Duration) async throws -> Void

    private let delay: Duration
    private let sleep: Sleep
    private let action: @Sendable (Value) async -> Void

    private var pending: Value?
    private var generation: UInt64 = 0
    private var timer: Task<Void, Never>?

    /// - Parameter sleep: injectable for tests; defaults to `Task.sleep(for:)`.
    public init(
        delay: Duration = .milliseconds(500),
        sleep: @escaping Sleep = { try await Task.sleep(for: $0) },
        action: @escaping @Sendable (Value) async -> Void
    ) {
        self.delay = delay
        self.sleep = sleep
        self.action = action
    }

    /// Replaces any pending value and restarts the quiet period.
    public func submit(_ value: Value) {
        pending = value
        generation &+= 1
        let gen = generation
        timer?.cancel()
        timer = Task { [delay, sleep] in
            do { try await sleep(delay) } catch { return }
            await self.fire(generation: gen)
        }
    }

    /// Runs the action now with the pending value, if any. Call before quitting.
    public func flush() async {
        timer?.cancel()
        timer = nil
        guard let value = pending else { return }
        pending = nil
        generation &+= 1
        await action(value)
    }

    /// Drops the pending value without running the action.
    public func cancel() {
        timer?.cancel()
        timer = nil
        pending = nil
        generation &+= 1
    }

    public var hasPending: Bool { pending != nil }

    private func fire(generation gen: UInt64) async {
        guard gen == generation, let value = pending else { return }
        pending = nil
        timer = nil
        await action(value)
    }
}
