import CoreGraphics
import TandemCore
import Testing
@testable import TandemTesting

@Suite struct FakeWindowEngineTests {
    let chromeDocs = FakeWindowEngine.mockID(1)
    let terminal = FakeWindowEngine.mockID(3)

    @Test func seededWithMockApps() async throws {
        let engine = FakeWindowEngine()
        let windows = try await engine.discoverWindows()
        #expect(Set(windows.compactMap(\.bundleIdentifier)) == [
            "com.google.Chrome", "com.apple.Terminal", "com.microsoft.VSCode",
            "com.apple.finder", "com.tinyspeck.slackmacgap",
        ])
        #expect(windows.allSatisfy { $0.isStandardWindow })
        #expect(Set(windows.map(\.id)).count == windows.count)
    }

    @Test func recordsCallsInOrder() async throws {
        let engine = FakeWindowEngine()
        let frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        _ = try await engine.discoverWindows()
        try await engine.setFrame(frame, for: terminal)
        try await engine.focus(terminal)
        try await engine.setVisibility(.hidden, for: chromeDocs, strategy: .occlusion)
        #expect(await engine.calls == [
            .discoverWindows,
            .setFrame(frame, terminal),
            .focus(terminal),
            .setVisibility(.hidden, chromeDocs, .occlusion),
        ])
        #expect(await engine.calls(of: .focus).count == 1)
        #expect(await engine.focusedWindow == terminal)
        #expect(await engine.visibility[chromeDocs] == .hidden)
        await engine.resetCalls()
        #expect(await engine.calls.isEmpty)
    }

    @Test func setFrameAppliesAndReturnsFrame() async throws {
        let engine = FakeWindowEngine()
        let frame = CGRect(x: 10, y: 20, width: 700, height: 500)
        let applied = try await engine.setFrame(frame, for: terminal)
        #expect(applied == frame)
        #expect(try await engine.descriptor(for: terminal)?.frame == frame)
    }

    @Test func scriptedRejectFrameAppliesActualAndThrows() async throws {
        let engine = FakeWindowEngine()
        let requested = CGRect(x: 0, y: 0, width: 300, height: 200)
        let actual = CGRect(x: 0, y: 0, width: 500, height: 400)
        await engine.script(.rejectFrame(actual: actual), on: .setFrame, window: terminal)
        await #expect(throws: WindowEngineError.rejected(terminal, requested: requested, actual: actual)) {
            try await engine.setFrame(requested, for: terminal)
        }
        #expect(try await engine.descriptor(for: terminal)?.frame == actual)
        // One-shot: the next call succeeds.
        #expect(try await engine.setFrame(requested, for: terminal) == requested)
    }

    @Test func minimumSizeClampsAndThrowsRejected() async throws {
        let engine = FakeWindowEngine()
        await engine.setMinimumSize(CGSize(width: 600, height: 400), for: terminal)
        let requested = CGRect(x: 0, y: 0, width: 300, height: 500)
        let expected = CGRect(x: 0, y: 0, width: 600, height: 500)
        await #expect(throws: WindowEngineError.rejected(terminal, requested: requested, actual: expected)) {
            try await engine.setFrame(requested, for: terminal)
        }
    }

    @Test func scriptedWindowGoneRemovesWindowAndEmits() async throws {
        let engine = FakeWindowEngine()
        var iterator = engine.events.makeAsyncIterator()
        await engine.script(.windowGone, on: .focus, window: terminal)
        await #expect(throws: WindowEngineError.windowGone(terminal)) { try await engine.focus(terminal) }
        #expect(await iterator.next() == .disappeared(terminal))
        #expect(try await engine.descriptor(for: terminal) == nil)
        await #expect(throws: WindowEngineError.windowGone(terminal)) { try await engine.focus(terminal) }
    }

    @Test func scriptedTimeoutOnlyAffectsTargetWindowAndCount() async throws {
        let engine = FakeWindowEngine()
        await engine.script(.timeout(), on: .focus, window: terminal, times: 2)
        try await engine.focus(chromeDocs)
        await #expect(throws: WindowEngineError.timeout(terminal.pid)) { try await engine.focus(terminal) }
        await #expect(throws: WindowEngineError.timeout(terminal.pid)) { try await engine.focus(terminal) }
        try await engine.focus(terminal)
    }

    @Test func persistentFailureUntilCleared() async throws {
        let engine = FakeWindowEngine()
        await engine.script(.error(.unsupported(terminal, operation: "close")), on: .close, times: nil)
        for _ in 0..<3 {
            await #expect(throws: WindowEngineError.unsupported(terminal, operation: "close")) {
                try await engine.close(terminal)
            }
        }
        await engine.clearScriptedFailures()
        try await engine.close(terminal)
        #expect(try await engine.descriptor(for: terminal) == nil)
    }

    @Test func unresponsiveAppTimesOutAndEmits() async throws {
        let engine = FakeWindowEngine()
        var iterator = engine.events.makeAsyncIterator()
        await engine.simulateAppUnresponsive(terminal.pid)
        #expect(await iterator.next() == .appUnresponsive(terminal.pid))
        await #expect(throws: WindowEngineError.timeout(terminal.pid)) { try await engine.focus(terminal) }
        await engine.simulateAppUnresponsive(terminal.pid, false)
        try await engine.focus(terminal)
    }

    @Test func permissionDeniedBlocksCalls() async throws {
        let engine = FakeWindowEngine()
        await engine.simulatePermissionChange(granted: false)
        await #expect(throws: WindowEngineError.permissionDenied) { try await engine.discoverWindows() }
        await #expect(throws: WindowEngineError.permissionDenied) { try await engine.focus(terminal) }
    }

    @Test func simulatedChangesEmitEvents() async throws {
        let engine = FakeWindowEngine(windows: [])
        var iterator = engine.events.makeAsyncIterator()
        let opened = await engine.simulateWindowOpened(
            pid: 42, bundleIdentifier: "com.example", appName: "Example", title: "One"
        )
        #expect(await iterator.next() == .appeared(opened))
        await engine.simulateTitleChange(opened.id, to: "Two")
        var renamed = opened
        renamed.title = "Two"
        #expect(await iterator.next() == .changed(renamed, .titleChanged))
        await engine.simulateAppTerminated(42)
        #expect(await iterator.next() == .disappeared(opened.id))
        #expect(await iterator.next() == .appTerminated(42))
        await engine.finishEvents()
        #expect(await iterator.next() == nil)
    }

    @Test func closeRemovesWindowAndEmitsDisappeared() async throws {
        let engine = FakeWindowEngine()
        var iterator = engine.events.makeAsyncIterator()
        try await engine.close(chromeDocs)
        #expect(await iterator.next() == .disappeared(chromeDocs))
        #expect(try await engine.discoverWindows().contains { $0.id == chromeDocs } == false)
    }

    @Test func simulateChangeAndHiddenNativeTabs() async throws {
        let engine = FakeWindowEngine()
        var iterator = engine.events.makeAsyncIterator()
        let changed = await engine.simulateChange(terminal, .minimized) { $0.isMinimized = true }
        #expect(changed?.isMinimized == true)
        #expect(await iterator.next() == .changed(try #require(changed), .minimized))

        try await engine.setVisibility(.visible, for: terminal, strategy: .minimize)
        #expect(await engine.windows.first { $0.id == terminal }?.isMinimized == false)

        await engine.simulateNativeTabHidden(chromeDocs)
        #expect(try await engine.discoverWindows().contains { $0.id == chromeDocs } == false)
        #expect(try await engine.descriptor(for: chromeDocs) != nil)
        try await engine.focus(chromeDocs)
        #expect(try await engine.discoverWindows().contains { $0.id == chromeDocs })
    }
}
