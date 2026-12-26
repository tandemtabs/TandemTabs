import AppKit
import CoreGraphics
import Foundation
import TandemCore
import Testing
import WindowEngine

/// Drives FixtureApp through the real `AXWindowEngine`. Each test launches its own fixture
/// process(es) and the engine observes only those pids, so the user's windows are never touched.
@Suite(
    .serialized, .timeLimit(.minutes(1)),
    .enabled(if: !ScreenSession.isLocked, "The screen is locked: AX returns placeholder windows until it is unlocked")
)
struct AXWindowEngineIntegrationTests {
    init() throws {
        try #require(AccessibilityPermission.isTrusted, "Grant Accessibility to the process running swift test")
    }

    /// Discovery can race the fixture's window creation; retry briefly.
    private func windows(_ engine: AXWindowEngine, pid: pid_t, count: Int) async throws -> [WindowDescriptor] {
        let deadline = Date().addingTimeInterval(5)
        var last: [WindowDescriptor] = []
        while Date() < deadline {
            last = try await engine.discoverWindows().filter { $0.id.pid == pid }
            if last.count == count { return last }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw HarnessError.timeout("expected \(count) windows, got \(last.map(\.title))")
    }

    @Test func discoverReportsFixtureWindows() async throws {
        let fixture = try await Fixture.launch(windows: 2)
        defer { fixture.terminate() }
        let (engine, _) = await makeEngine(for: fixture)
        defer { Task { await engine.stop() } }

        let found = try await windows(engine, pid: fixture.pid, count: 2)
        #expect(Set(found.map(\.title)) == ["IT w1", "IT w2"])
        for window in found {
            #expect(window.isStandardWindow)
            #expect(window.bundleIdentifier == "io.github.tandemtabs.TandemTabs.FixtureApp")
            #expect(window.capabilities.isSuperset(of: [.move, .resize, .raise, .close]))
            #expect(window.windowIndex != nil)
            #expect(window.id.cgWindowID != nil, "PrivateBridge should resolve a CGWindowID")
            let state = try #require(try fixture.window(titled: window.title))
            #expect(framesClose(window.frame, state.frame))
        }
        // Tokens are stable across discoveries.
        let again = try await windows(engine, pid: fixture.pid, count: 2)
        #expect(Set(again.map(\.id)) == Set(found.map(\.id)))
        #expect(Set(found.map(\.id.token)).count == 2)
    }

    @Test func setFrameAppliesAndSuppressesEchoes() async throws {
        let fixture = try await Fixture.launch(windows: 1)
        defer { fixture.terminate() }
        let (engine, log) = await makeEngine(for: fixture)
        defer { Task { await engine.stop() } }
        let window = try #require(try await windows(engine, pid: fixture.pid, count: 1).first)

        await log.clear()
        let target = CGRect(x: 140, y: 130, width: 720, height: 460)
        let applied = try await engine.setFrame(target, for: window.id)
        #expect(framesClose(applied, target))
        let state = try #require(try fixture.window(titled: window.title))
        #expect(framesClose(state.frame, target))
        // Our own move must not come back as a user change.
        try await Task.sleep(for: .milliseconds(400))
        let echoes = await log.matching {
            if case .changed(let d, let kind) = $0, d.id == window.id, kind == .moved || kind == .resized { return true }
            return false
        }
        #expect(echoes.isEmpty, "echo suppression leaked: \(echoes)")

        // A change made by the app itself (like a user drag) is reported.
        await log.clear()
        try fixture.command("frame w1 200 180 720 460")
        let moved = try await log.waitFor("moved") {
            if case .changed(let d, .moved) = $0, d.id == window.id { return true }
            return false
        }
        if case .changed(let d, _) = moved { #expect(framesClose(d.frame, CGRect(x: 200, y: 180, width: 720, height: 460))) }
    }

    @Test func setFrameBelowMinimumSizeIsRejected() async throws {
        let fixture = try await Fixture.launch(windows: 1, extra: ["--min-size", "600x400"])
        defer { fixture.terminate() }
        let (engine, _) = await makeEngine(for: fixture)
        defer { Task { await engine.stop() } }
        let window = try #require(try await windows(engine, pid: fixture.pid, count: 1).first)

        let target = CGRect(x: 150, y: 150, width: 300, height: 200)
        do {
            try await engine.setFrame(target, for: window.id)
            Issue.record("expected .rejected")
        } catch let error {
            guard case .rejected(let id, let requested, let actual) = error else {
                Issue.record("expected .rejected, got \(error)")
                return
            }
            #expect(id == window.id)
            #expect(requested == target)
            #expect(actual.width >= 600 && actual.height >= 400)
            let state = try #require(try fixture.window(titled: window.title))
            #expect(framesClose(state.frame, actual))
        }
    }

    @Test func focusSelectsTheRequestedWindow() async throws {
        let previous = await MainActor.run { NSWorkspace.shared.frontmostApplication?.processIdentifier }
        let fixture = try await Fixture.launch(windows: 2)
        defer {
            fixture.terminate()
            if let previous { Task { @MainActor in NSRunningApplication(processIdentifier: previous)?.activate() } }
        }
        let (engine, log) = await makeEngine(for: fixture)
        defer { Task { await engine.stop() } }
        let found = try await windows(engine, pid: fixture.pid, count: 2)
        let w1 = try #require(found.first { $0.title == "IT w1" })
        let w2 = try #require(found.first { $0.title == "IT w2" })

        for target in [w1, w2, w1, w2, w1] {
            await log.clear()
            let start = Date()
            try await engine.focus(target.id)
            let latency = Date().timeIntervalSince(start)
            #expect(latency < 1)
            let key = try await poll("\(target.title) key", timeout: 1) { () -> Bool? in
                try fixture.list().windows.first { $0.key }?.title == target.title ? true : nil
            }
            #expect(key)
            _ = try await log.waitFor("focused \(target.title)") { $0 == .focused(target.id) }
        }
    }

    @Test func closeEmitsDisappearedAndNewWindowsAppear() async throws {
        let fixture = try await Fixture.launch(windows: 2)
        defer { fixture.terminate() }
        let (engine, log) = await makeEngine(for: fixture)
        defer { Task { await engine.stop() } }
        let found = try await windows(engine, pid: fixture.pid, count: 2)
        let w2 = try #require(found.first { $0.title == "IT w2" })

        await log.clear()
        try await engine.close(w2.id)
        _ = try await log.waitFor("disappeared") { $0 == .disappeared(w2.id) }
        #expect(try fixture.window(titled: "IT w2") == nil)
        #expect(try await engine.descriptor(for: w2.id) == nil)

        await log.clear()
        try fixture.command("open 1")
        let appeared = try await log.waitFor("appeared") {
            if case .appeared(let d) = $0, d.title == "IT w3" { return true }
            return false
        }
        if case .appeared(let d) = appeared { #expect(!found.map(\.id).contains(d.id)) }

        await log.clear()
        let w1 = try #require(found.first { $0.title == "IT w1" })
        try fixture.command("rename w1 Renamed One")
        _ = try await log.waitFor("title changed") {
            if case .changed(let d, .titleChanged) = $0, d.id == w1.id, d.title == "Renamed One" { return true }
            return false
        }
    }

    @Test func minimizeAndParkVisibilityStrategies() async throws {
        let fixture = try await Fixture.launch(windows: 2)
        defer { fixture.terminate() }
        let (engine, log) = await makeEngine(for: fixture)
        defer { Task { await engine.stop() } }
        let found = try await windows(engine, pid: fixture.pid, count: 2)
        let w1 = try #require(found.first { $0.title == "IT w1" })

        // Minimize: verified by the fixture; the window stays reported as a standard window (ADR-0009).
        await log.clear()
        try await engine.setVisibility(.hidden, for: w1.id, strategy: .minimize)
        #expect(try fixture.window(titled: "IT w1")?.minimized == true)
        let minimized = try #require(try await engine.descriptor(for: w1.id))
        #expect(minimized.isMinimized)
        #expect(minimized.isStandardWindow)
        let rediscovered = try await windows(engine, pid: fixture.pid, count: 2)
        #expect(rediscovered.contains { $0.id == w1.id && $0.isMinimized })
        try await engine.setVisibility(.visible, for: w1.id, strategy: .minimize)
        #expect(try fixture.window(titled: "IT w1")?.minimized == false)
        try await Task.sleep(for: .milliseconds(300))
        let minimizeEvents = await log.matching {
            if case .changed(_, let kind) = $0 { return kind == .minimized || kind == .deminimized }
            return false
        }
        #expect(minimizeEvents.isEmpty, "engine-initiated minimize should not echo: \(minimizeEvents)")

        // Park: moved to the corner and restored exactly.
        let original = try #require(try fixture.window(titled: "IT w1")).frame
        try await engine.setVisibility(.hidden, for: w1.id, strategy: .park)
        let parked = try #require(try fixture.window(titled: "IT w1")).frame
        #expect(FrameMath.isParked(parked, displays: FrameMath.activeDisplayBounds()), "parked at \(parked)")
        try await engine.setVisibility(.visible, for: w1.id, strategy: .park)
        let restored = try #require(try fixture.window(titled: "IT w1")).frame
        #expect(framesClose(restored, original))

        // Occlusion is a no-op; hideApp refuses an app with two windows.
        try await engine.setVisibility(.hidden, for: w1.id, strategy: .occlusion)
        await #expect(throws: WindowEngineError.self) {
            try await engine.setVisibility(.hidden, for: w1.id, strategy: .hideApp)
        }
    }

    @Test func hungAppTimesOutAndIsReportedUnresponsive() async throws {
        let fixture = try await Fixture.launch(windows: 1)
        defer { fixture.terminate() }
        let (engine, log) = await makeEngine(for: fixture)
        defer { Task { await engine.stop() } }
        let window = try #require(try await windows(engine, pid: fixture.pid, count: 1).first)

        await log.clear()
        try fixture.command("hang 4")
        try await Task.sleep(for: .milliseconds(100))
        let start = Date()
        do {
            try await engine.setFrame(CGRect(x: 160, y: 160, width: 640, height: 420), for: window.id)
            Issue.record("expected .timeout")
        } catch let error {
            #expect(error == .timeout(fixture.pid))
        }
        let elapsed = Date().timeIntervalSince(start)
        #expect(elapsed < 1.0, "a hung app must cost about one 0.25 s timeout, took \(elapsed)")
        // Reported only after the confirmation pause (AppSession.unresponsiveConfirmDelay).
        _ = try await log.waitFor("unresponsive", timeout: 4) { $0 == .appUnresponsive(fixture.pid) }
        // Discovery keeps working and returns the last known window while the app hangs.
        let during = try await engine.discoverWindows().filter { $0.id.pid == fixture.pid }
        #expect(during.map(\.id) == [window.id])
        // After the hang the window answers again.
        _ = try await poll("recovered", timeout: 6, interval: 0.2) { () -> Bool? in
            (try? fixture.command("ping", timeout: 0.5)) != nil ? true : nil
        }
        #expect(try await engine.descriptor(for: window.id) != nil)
    }

    @Test func quitEmitsOnlyAppTerminated() async throws {
        let fixture = try await Fixture.launch(windows: 2)
        defer { fixture.terminate() }
        let (engine, log) = await makeEngine(for: fixture)
        defer { Task { await engine.stop() } }
        let found = try await windows(engine, pid: fixture.pid, count: 2)

        await log.clear()
        try fixture.command("quit")
        _ = try await log.waitFor("appTerminated", timeout: 5) { $0 == .appTerminated(fixture.pid) }
        try await Task.sleep(for: .milliseconds(300))
        // Contract (coordinator integration): appTerminated stands for all of the app's windows.
        let perWindow = await log.matching {
            if case .disappeared(let id) = $0 { return id.pid == fixture.pid }
            return false
        }
        #expect(perWindow.isEmpty, "no per-window disappeared on termination: \(perWindow)")
        #expect(await log.matching { $0 == .appTerminated(fixture.pid) }.count == 1)
        await #expect(throws: WindowEngineError.self) { try await engine.focus(found[0].id) }
    }

    @Test func firstDiscoveryReportsTheFocusedWindow() async throws {
        let fixture = try await Fixture.launch(windows: 1)
        defer { fixture.terminate() }
        let (engine, log) = await makeEngine(for: fixture)
        defer { Task { await engine.stop() } }
        _ = try await windows(engine, pid: fixture.pid, count: 1)
        // The fixture was launched in the background, so the front app is not observed: nil.
        _ = try await log.waitFor("initial focused") {
            if case .focused = $0 { return true }
            return false
        }
    }

    @Test func launchedAppIsDiscoveredThroughEvents() async throws {
        // An engine started before the app exists: it must pick the app up from NSWorkspace.
        let engine = AXWindowEngine(configuration: .init(appFilter: { $0.bundleIdentifier == "io.github.tandemtabs.TandemTabs.FixtureApp" && $0.name == "FixtureApp" }))
        let log = EventLog()
        await log.attach(engine.events)
        await engine.start()
        defer { Task { await engine.stop() } }
        let known = Set(await engine.observedPIDs)

        let fixture = try await Fixture.launch(windows: 1)
        defer { fixture.terminate() }
        #expect(!known.contains(fixture.pid))
        _ = try await log.waitFor("appLaunched", timeout: 5) {
            if case .appLaunched(let pid, _) = $0 { return pid == fixture.pid }
            return false
        }
        _ = try await log.waitFor("appeared", timeout: 5) {
            if case .appeared(let d) = $0 { return d.id.pid == fixture.pid && d.title == "IT w1" }
            return false
        }
    }
}
