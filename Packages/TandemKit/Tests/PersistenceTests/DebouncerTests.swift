import Foundation
import TandemCore
import Testing
@testable import Persistence

actor Recorder<Value: Sendable> {
    private(set) var values: [Value] = []
    func record(_ value: Value) { values.append(value) }
}

/// Waits (polling) until `condition` holds, up to `timeout`.
func eventually(timeout: Duration = .seconds(3), _ condition: @Sendable () async -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return await condition()
}

/// A sleep that never finishes on its own; only cancellation ends it.
@Sendable func sleepForever(_: Duration) async throws {
    while true { try await Task.sleep(for: .seconds(3600)) }
}

@Suite("Debouncer")
struct DebouncerTests {

    @Test func coalescesBurstIntoLatestValue() async {
        let recorder = Recorder<Int>()
        let debouncer = Debouncer<Int>(delay: .milliseconds(30)) { await recorder.record($0) }
        for i in 1...10 { await debouncer.submit(i) }
        #expect(await eventually { await recorder.values == [10] })
        // Nothing else fires afterwards.
        try? await Task.sleep(for: .milliseconds(100))
        #expect(await recorder.values == [10])
        #expect(await !debouncer.hasPending)
    }

    @Test func passesDelayToSleep() async {
        let seen = Recorder<Duration>()
        let debouncer = Debouncer<Int>(delay: .milliseconds(500), sleep: { await seen.record($0) }) { _ in }
        await debouncer.submit(1)
        #expect(await eventually { await seen.values == [.milliseconds(500)] })
    }

    @Test func defaultDelayIs500ms() async {
        let seen = Recorder<Duration>()
        let debouncer = Debouncer<Int>(sleep: { await seen.record($0) }) { _ in }
        await debouncer.submit(1)
        #expect(await eventually { await seen.values == [.milliseconds(500)] })
    }

    @Test func doesNotFireBeforeDelay() async {
        let recorder = Recorder<Int>()
        let debouncer = Debouncer<Int>(sleep: sleepForever) { await recorder.record($0) }
        await debouncer.submit(1)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(await recorder.values.isEmpty)
        #expect(await debouncer.hasPending)
    }

    @Test func flushRunsImmediatelyWithLatestValue() async {
        let recorder = Recorder<String>()
        let debouncer = Debouncer<String>(sleep: sleepForever) { await recorder.record($0) }
        await debouncer.submit("a")
        await debouncer.submit("b")
        await debouncer.flush()
        #expect(await recorder.values == ["b"])
        await debouncer.flush() // nothing pending → no-op
        #expect(await recorder.values == ["b"])
    }

    @Test func cancelDropsPending() async {
        let recorder = Recorder<Int>()
        let debouncer = Debouncer<Int>(delay: .milliseconds(10)) { await recorder.record($0) }
        await debouncer.submit(1)
        await debouncer.cancel()
        try? await Task.sleep(for: .milliseconds(80))
        #expect(await recorder.values.isEmpty)
    }

    @Test func staleTimerIsIgnoredEvenIfSleepIgnoresCancellation() async {
        // The injected sleep returns immediately and ignores cancellation, so every
        // submitted timer fires. The generation guard must still run each value at most once.
        let recorder = Recorder<Int>()
        let debouncer = Debouncer<Int>(sleep: { _ in }) { await recorder.record($0) }
        for i in 1...5 { await debouncer.submit(i) }
        try? await Task.sleep(for: .milliseconds(50))
        let values = await recorder.values
        #expect(values.last == 5)
        #expect(Set(values).count == values.count)
    }

    @Test func savesThroughStore() async throws {
        let dir = try TempDir()
        let store = JSONStateStore(directory: dir.url)
        let saver = Debouncer<[Workspace]>(delay: .milliseconds(10)) { try? await store.save($0) }
        let workspaces = sampleWorkspaces()
        await saver.submit(workspaces)
        let path = dir.stateURL.path
        #expect(await eventually { FileManager.default.fileExists(atPath: path) })
        #expect(try await store.load().workspaces == workspaces)
    }
}
