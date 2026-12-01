import ApplicationServices
import CoreGraphics
import Foundation
import TandemCore
import Testing
@testable import WindowEngine

// Engine logic that does not need real windows: echo suppression, frame tolerance and
// planning, classification (ADR-0009), token assignment, event mapping, focus dedupe and
// permission monitoring.

/// Reference wrapper so mutating calls can sit inside `#expect`.
final class Suppressor {
    var value = EchoSuppressor<UInt64>()
    var expectations: [UInt64: EchoSuppressor<UInt64>.Expectation] { value.expectations }
    func expect(_ f: CGRect, for k: UInt64, now: UInt64, ttl: UInt64 = EchoSuppressor<UInt64>.defaultTTL) {
        value.expect(f, for: k, now: now, ttl: ttl)
    }
    func isEcho(_ kind: EchoSuppressor<UInt64>.Kind, observed: CGRect, for k: UInt64, now: UInt64) -> Bool {
        value.isEcho(kind, observed: observed, for: k, now: now)
    }
    func forget(_ k: UInt64) { value.forget(k) }
}

@Suite struct EchoSuppressorTests {
    let ms: UInt64 = 1_000_000

    @Test func matchesEchoesOfAnEngineMoveWithinTheDeadline() {
        let s = Suppressor()
        let target = CGRect(x: 100, y: 100, width: 800, height: 600)
        s.expect(target, for: 1, now: 0)
        #expect(s.isEcho(.moved, observed: target, for: 1, now: 10 * ms))
        #expect(s.isEcho(.resized, observed: target, for: 1, now: 20 * ms))
        // Not consumed: size → position → size produces several notifications.
        #expect(s.isEcho(.moved, observed: target, for: 1, now: 30 * ms))
    }

    @Test func toleratesOnePointAndRejectsMore() {
        let s = Suppressor()
        s.expect(CGRect(x: 100, y: 100, width: 800, height: 600), for: 1, now: 0)
        #expect(s.isEcho(.moved, observed: CGRect(x: 101, y: 99, width: 1, height: 1), for: 1, now: 1))
        #expect(!s.isEcho(.moved, observed: CGRect(x: 102, y: 100, width: 800, height: 600), for: 1, now: 1))
        #expect(s.isEcho(.resized, observed: CGRect(x: 0, y: 0, width: 799, height: 601), for: 1, now: 1))
        #expect(!s.isEcho(.resized, observed: CGRect(x: 100, y: 100, width: 790, height: 600), for: 1, now: 1))
    }

    @Test func intermediateFramesOfSizePositionSizeAreEchoes() {
        let s = Suppressor()
        let old = CGRect(x: 10, y: 10, width: 400, height: 300)
        let target = CGRect(x: 500, y: 200, width: 900, height: 700)
        s.expect(target, for: 7, now: 0)
        // After the first size write the window is at the old origin with the new size.
        #expect(s.isEcho(.resized, observed: CGRect(origin: old.origin, size: target.size), for: 7, now: 1))
        // A moved notification for the old origin is a user move, not an echo.
        #expect(!s.isEcho(.moved, observed: old, for: 7, now: 1))
    }

    @Test func expiresAfterTheDeadline() {
        let s = Suppressor()
        let target = CGRect(x: 0, y: 0, width: 10, height: 10)
        s.expect(target, for: 1, now: 0, ttl: 250 * ms)
        #expect(s.isEcho(.moved, observed: target, for: 1, now: 250 * ms))
        #expect(!s.isEcho(.moved, observed: target, for: 1, now: 251 * ms))
        #expect(s.expectations[1] == nil)
    }

    @Test func keysAreIndependentAndRejectedFramesCanBeAdded() {
        let s = Suppressor()
        let target = CGRect(x: 0, y: 0, width: 300, height: 200)
        let clamped = CGRect(x: 0, y: 0, width: 600, height: 400)
        s.expect(target, for: 1, now: 0)
        s.expect(clamped, for: 1, now: 5)
        #expect(s.isEcho(.resized, observed: clamped, for: 1, now: 6))
        #expect(!s.isEcho(.resized, observed: clamped, for: 2, now: 6))
        s.forget(1)
        #expect(!s.isEcho(.resized, observed: clamped, for: 1, now: 6))
    }

    @Test func refreshingAnExpectationExtendsItsDeadline() {
        let s = Suppressor()
        let f = CGRect(x: 1, y: 2, width: 3, height: 4)
        s.expect(f, for: 1, now: 0, ttl: 100)
        s.expect(f, for: 1, now: 90, ttl: 100)
        #expect(s.expectations[1]?.frames.count == 1)
        #expect(s.isEcho(.moved, observed: f, for: 1, now: 180))
    }
}

@Suite struct FrameMathTests {
    let requested = CGRect(x: 100, y: 100, width: 800, height: 600)

    @Test func withinOnePointIsAccepted() {
        let actual = CGRect(x: 100, y: 100, width: 800, height: 599)   // E3: 1 pt height clamp
        #expect(FrameMath.verdict(requested: requested, actual: actual) == .accepted(actual))
        let edge = CGRect(x: 101, y: 99, width: 799, height: 601)
        #expect(FrameMath.verdict(requested: requested, actual: edge) == .accepted(edge))
    }

    @Test func moreThanOnePointIsRejected() {
        let terminalGrid = CGRect(x: 100, y: 100, width: 803, height: 605)
        #expect(FrameMath.verdict(requested: requested, actual: terminalGrid) == .rejected(actual: terminalGrid))
        let minSize = CGRect(x: 100, y: 100, width: 101, height: 42)
        #expect(FrameMath.verdict(requested: CGRect(x: 100, y: 100, width: 20, height: 20), actual: minSize)
            == .rejected(actual: minSize))
    }

    @Test func planSkipsUnchangedParts() {
        #expect(FrameMath.plan(current: requested, target: requested, crossesDisplays: false).isEmpty)
        #expect(FrameMath.plan(current: requested, target: requested.offsetBy(dx: 10, dy: 0), crossesDisplays: false)
            == [.position(CGPoint(x: 110, y: 100))])
        let bigger = CGRect(x: 100, y: 100, width: 900, height: 600)
        #expect(FrameMath.plan(current: requested, target: bigger, crossesDisplays: false) == [.size(bigger.size)])
    }

    /// Move + resize is always size → position → size, so a large window never hangs off-screen
    /// between the writes (apps then ignore the shrink).
    @Test func planMoveAndResizeIsSizePositionSize() {
        let target = CGRect(x: 50, y: 60, width: 1000, height: 700)
        #expect(FrameMath.plan(current: requested, target: target, crossesDisplays: false)
            == [.size(target.size), .position(target.origin), .size(target.size)])
        // The bar-room case: a full-height window moved down and shrunk.
        let full = CGRect(x: 0, y: 25, width: 1440, height: 798)
        let content = CGRect(x: 0, y: 59, width: 1440, height: 764)
        #expect(FrameMath.plan(current: full, target: content, crossesDisplays: false).first == .size(content.size))
    }

    @Test func planUsesSizePositionSizeAcrossDisplaysOrWhenUnknown() {
        let target = CGRect(x: 2000, y: 60, width: 1000, height: 700)
        let expected: [FrameMath.Step] = [.size(target.size), .position(target.origin), .size(target.size)]
        #expect(FrameMath.plan(current: requested, target: target, crossesDisplays: true) == expected)
        #expect(FrameMath.plan(current: nil, target: target, crossesDisplays: false) == expected)
    }

    @Test func displayDetection() {
        let displays = [CGRect(x: 0, y: 0, width: 1440, height: 900), CGRect(x: 1440, y: 0, width: 1920, height: 1080)]
        #expect(FrameMath.displayIndex(for: requested, in: displays) == 0)
        #expect(FrameMath.displayIndex(for: CGRect(x: 1400, y: 0, width: 400, height: 300), in: displays) == 1)
        #expect(FrameMath.crossesDisplays(current: requested, target: CGRect(x: 1500, y: 0, width: 10, height: 10), displays: displays))
        #expect(!FrameMath.crossesDisplays(current: requested, target: requested.offsetBy(dx: 300, dy: 0), displays: displays))
        #expect(!FrameMath.crossesDisplays(current: requested, target: CGRect(x: 1500, y: 0, width: 10, height: 10), displays: [displays[0]]))
    }

    @Test func parkFrameLeavesASliverAndIsRecognized() {
        let display = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let parked = FrameMath.parkFrame(for: requested, on: display)
        #expect(parked.origin == CGPoint(x: 1439, y: 899))
        #expect(parked.size == requested.size)
        #expect(FrameMath.isParked(parked, displays: [display]))
        #expect(!FrameMath.isParked(requested, displays: [display]))
        // Clamped by macOS so a 100 pt strip stays visible: not parked.
        #expect(!FrameMath.isParked(CGRect(x: 1340, y: 800, width: 800, height: 600), displays: [display]))
    }
}

@Suite struct WindowClassifierTests {
    func state(role: String? = "AXWindow", subrole: String?, minimized: Bool = false) -> RawWindowState {
        RawWindowState(role: role, subrole: subrole, title: "T", frame: CGRect(x: 0, y: 0, width: 10, height: 10),
                       isMinimized: minimized)
    }

    func classify(_ s: RawWindowState, hidden: Bool = false, seen: Bool = false, bundle: String? = "x") -> WindowClassifier.Classification {
        WindowClassifier.classify(s, appIsHidden: hidden, previouslyStandard: seen, bundleIdentifier: bundle)
    }

    @Test func standardWindowsAreGroupable() {
        #expect(classify(state(subrole: "AXStandardWindow")) == .groupable(stateMasked: false))
    }

    @Test func finderDesktopIsSkipped() {
        let desktop = RawWindowState(role: "AXScrollArea", subrole: nil, title: nil, frame: CGRect(x: 0, y: 0, width: 1440, height: 900))
        #expect(classify(desktop, bundle: "com.apple.finder") == .excluded(.finderDesktop))
        #expect(classify(desktop, bundle: "other") == .excluded(.notAWindow))
    }

    @Test func lockedScreenPlaceholdersAreNotWindows() {
        // While the screen is locked AXWindows returns elements whose role is AXApplication.
        #expect(classify(state(role: "AXApplication", subrole: nil)) == .excluded(.notAWindow))
        #expect(classify(state(role: nil, subrole: nil)) == .excluded(.notAWindow))
    }

    @Test func minimizedAndHiddenAppWindowsAreClassifiedBeforeSubroleFilter() {
        // ADR-0009: both report AXDialog.
        #expect(classify(state(subrole: "AXDialog", minimized: true)) == .groupable(stateMasked: true))
        #expect(classify(state(subrole: "AXDialog"), hidden: true) == .groupable(stateMasked: true))
        #expect(classify(state(subrole: "AXFloatingWindow"), hidden: true, seen: true) == .groupable(stateMasked: true))
    }

    @Test func realDialogsAndPanelsAreExcluded() {
        #expect(classify(state(subrole: "AXDialog")) == .excluded(.nonStandardSubrole))
        #expect(classify(state(subrole: "AXFloatingWindow")) == .excluded(.nonStandardSubrole))
        #expect(classify(state(subrole: "AXUnknown")) == .excluded(.nonStandardSubrole))
        #expect(classify(state(subrole: "AXFloatingWindow"), hidden: true) == .excluded(.nonStandardSubrole))
    }

    @Test func maskedWindowsAreReportedAsStandard() {
        let app = AppInfo(pid: 9, name: "App", bundleIdentifier: "b")
        let s = state(subrole: "AXDialog", minimized: true)
        let d = WindowClassifier.descriptor(
            id: WindowIdentifier(pid: 9, token: 3, cgWindowID: 77), state: s,
            classification: .groupable(stateMasked: true), app: app, capabilities: [.move], windowIndex: 2)
        #expect(d.isStandardWindow)
        #expect(d.isMinimized)
        #expect(d.windowIndex == 2)
        #expect(d.id.cgWindowID == 77)
        #expect(d.bundleIdentifier == "b")
        let dialog = WindowClassifier.descriptor(
            id: WindowIdentifier(pid: 9, token: 4), state: state(subrole: "AXDialog"),
            classification: .groupable(stateMasked: false), app: app, capabilities: [], windowIndex: nil)
        #expect(dialog.subrole == "AXDialog")
    }
}

@Suite struct WindowRegistryTests {
    @Test func tokensAreStablePerElementAndMonotonic() {
        let allocator = TokenAllocator()
        var registry = WindowRegistry<String>()
        let a = registry.register("a", allocate: allocator.allocate)
        let b = registry.register("b", allocate: allocator.allocate)
        let a2 = registry.register("a", allocate: allocator.allocate)
        #expect(a == (1, true))
        #expect(b == (2, true))
        #expect(a2 == (1, false))
        #expect(registry.element(for: 2) == "b")
        registry.remove(token: 1)
        #expect(registry.token(for: "a") == nil)
        // Never reused, even for the same element.
        let again = registry.register("a", allocate: allocator.allocate)
        #expect(again == (3, true))
        #expect(registry.count == 2)
    }

    @Test func allocatorIsSharedAcrossRegistries() async {
        let allocator = TokenAllocator()
        let tokens = await withTaskGroup(of: UInt64.self) { group in
            for _ in 0..<200 { group.addTask { allocator.allocate() } }
            var all: [UInt64] = []
            for await t in group { all.append(t) }
            return all
        }
        #expect(Set(tokens).count == 200)
    }

    @Test func axElementIdentityUsesCFEqual() {
        // Two separately created refs for the same app are CFEqual, so they map to one token.
        let allocator = TokenAllocator()
        var registry = WindowRegistry<AXElement>()
        let first = registry.register(.application(pid: 4242), allocate: allocator.allocate)
        let second = registry.register(.application(pid: 4242), allocate: allocator.allocate)
        let other = registry.register(.application(pid: 4243), allocate: allocator.allocate)
        #expect(first.token == second.token)
        #expect(!second.isNew)
        #expect(other.token != first.token)
    }
}

@Suite struct WindowChangeMapperTests {
    @Test func notificationMeaning() {
        #expect(WindowChangeMapper.meaning(of: kAXMovedNotification) == .change(.moved))
        #expect(WindowChangeMapper.meaning(of: kAXResizedNotification) == .change(.resized))
        #expect(WindowChangeMapper.meaning(of: kAXTitleChangedNotification) == .change(.titleChanged))
        #expect(WindowChangeMapper.meaning(of: kAXWindowMiniaturizedNotification) == .change(.minimized))
        #expect(WindowChangeMapper.meaning(of: kAXWindowDeminiaturizedNotification) == .change(.deminimized))
        #expect(WindowChangeMapper.meaning(of: kAXUIElementDestroyedNotification) == .destroyed)
        #expect(WindowChangeMapper.meaning(of: kAXWindowCreatedNotification) == .created)
        #expect(WindowChangeMapper.meaning(of: kAXFocusedWindowChangedNotification) == .focusChanged)
        #expect(WindowChangeMapper.meaning(of: kAXApplicationHiddenNotification) == .appVisibilityChanged)
        #expect(WindowChangeMapper.meaning(of: "AXSomethingElse") == .unknown)
    }

    @Test func everyRegisteredNotificationHasAMeaning() {
        for name in WindowChangeMapper.windowNotifications + WindowChangeMapper.appNotifications {
            #expect(WindowChangeMapper.meaning(of: name) != .unknown, "\(name)")
        }
    }

    @Test func descriptorDiffs() {
        let base = WindowDescriptor(id: WindowIdentifier(pid: 1, token: 1), bundleIdentifier: nil, appName: "A",
                                    title: "T", frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        var moved = base
        moved.frame.origin.x = 10
        #expect(WindowChangeMapper.changes(from: base, to: moved) == [.moved])
        var all = moved
        all.frame.size.width = 300
        all.title = "U"
        all.isMinimized = true
        all.isFullscreen = true
        #expect(WindowChangeMapper.changes(from: base, to: all) == [.moved, .resized, .titleChanged, .minimized, .fullscreenChanged])
        var back = all
        back.isMinimized = false
        #expect(WindowChangeMapper.changes(from: all, to: back) == [.deminimized])
        var noise = base
        noise.frame.origin.x = 0.3
        #expect(WindowChangeMapper.changes(from: base, to: noise).isEmpty)
    }
}

@Suite struct EventSinkTests {
    final class Box: @unchecked Sendable {
        let lock = NSLock()
        var events: [WindowEvent] = []
        func append(_ e: WindowEvent) { lock.withLock { events.append(e) } }
        var all: [WindowEvent] { lock.withLock { events } }
    }

    @Test func focusIsReportedOnlyForTheActiveAppAndDeduped() {
        let (_, continuation) = AsyncStream<WindowEvent>.makeStream()
        let box = Box()
        let sink = EventSink(continuation: continuation, tap: { box.append($0) })
        let w1 = WindowIdentifier(pid: 10, token: 1)
        let w2 = WindowIdentifier(pid: 20, token: 2)
        sink.focusCandidate(pid: 10, window: w1)        // no active app yet
        sink.setActivePID(10)
        sink.focusCandidate(pid: 10, window: w1)
        sink.focusCandidate(pid: 10, window: w1)        // duplicate
        sink.focusCandidate(pid: 20, window: w2)        // not active
        sink.setActivePID(20)
        sink.focusCandidate(pid: 20, window: w2)
        sink.focusCandidate(pid: 20, window: nil)
        #expect(box.all == [.focused(w1), .focused(w2), .focused(nil)])
    }

    @Test func disappearingFocusedWindowResetsDedupe() {
        let (_, continuation) = AsyncStream<WindowEvent>.makeStream()
        let box = Box()
        let sink = EventSink(continuation: continuation, tap: { box.append($0) })
        let w = WindowIdentifier(pid: 10, token: 1)
        sink.setActivePID(10)
        sink.focusCandidate(pid: 10, window: w)
        sink.emit(.disappeared(w))
        sink.focusCandidate(pid: 10, window: nil)
        sink.finish()
        sink.emit(.appTerminated(10))
        #expect(box.all == [.focused(w), .disappeared(w), .focused(nil)])
    }
}

@Suite struct InitialFocusAndTerminationTests {
    @Test func initialFocusIsAlwaysReportedAndBecomesTheBaseline() {
        let (_, continuation) = AsyncStream<WindowEvent>.makeStream()
        let box = EventSinkTests.Box()
        let sink = EventSink(continuation: continuation, tap: { box.append($0) })
        let w = WindowIdentifier(pid: 10, token: 1)
        sink.reportInitialFocus(nil)
        sink.setActivePID(10)
        sink.focusCandidate(pid: 10, window: nil)       // same as baseline: deduped
        sink.focusCandidate(pid: 10, window: w)
        sink.appTerminated(10)
        sink.focusCandidate(pid: 10, window: w)         // pid no longer active
        #expect(box.all == [.focused(nil), .focused(w)])
    }

    @Test func firstDiscoveryEmitsFocusedOnce() async throws {
        let engine = AXWindowEngine(configuration: .init(appFilter: { _ in false }, isTrusted: { true }))
        var events = engine.events.makeAsyncIterator()
        #expect(try await engine.discoverWindows().isEmpty)
        #expect(await events.next() == .focused(nil))
        _ = try await engine.discoverWindows()
        await engine.stop()
        #expect(await events.next() == nil)             // no second initial focus
    }
}

@Suite struct PermissionMonitoringTests {
    final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Bool
        init(_ value: Bool) { self.value = value }
        func get() -> Bool { lock.withLock { value } }
        func set(_ v: Bool) { lock.withLock { value = v } }
    }

    func engine(_ flag: Flag) -> AXWindowEngine {
        AXWindowEngine(configuration: .init(
            appFilter: { _ in false },                 // never touch real apps in unit tests
            permissionPollInterval: .milliseconds(20),
            isTrusted: { flag.get() }))
    }

    func next(_ iterator: inout AsyncStream<WindowEvent>.Iterator) async -> WindowEvent? {
        await iterator.next()
    }

    @Test func pollsWhileUntrustedAndReportsTheGrant() async throws {
        let flag = Flag(false)
        let engine = engine(flag)
        await engine.start()
        await #expect(throws: WindowEngineError.permissionDenied) { try await engine.discoverWindows() }
        var events = engine.events.makeAsyncIterator()
        flag.set(true)
        let event = await next(&events)
        #expect(event == .permissionChanged(granted: true))
        #expect(await engine.isTrusted)
        // Revocation is detected on the next check (activation / AX apiDisabled trigger one).
        flag.set(false)
        await engine.checkPermission()
        #expect(await next(&events) == .permissionChanged(granted: false))
        flag.set(true)
        #expect(await next(&events) == .permissionChanged(granted: true))
        await engine.stop()
    }

    @Test func operationsOnUnknownWindowsFailHonestly() async throws {
        let engine = engine(Flag(true))
        await engine.start()
        let ghost = WindowIdentifier(pid: 999_999, token: 1)
        await #expect(throws: WindowEngineError.windowGone(ghost)) { try await engine.focus(ghost) }
        await #expect(throws: WindowEngineError.windowGone(ghost)) { try await engine.setFrame(.zero, for: ghost) }
        await #expect(throws: WindowEngineError.windowGone(ghost)) { try await engine.close(ghost) }
        #expect(try await engine.descriptor(for: ghost) == nil)
        #expect(try await engine.discoverWindows().isEmpty)
        await engine.stop()
        let untrusted = self.engine(Flag(false))
        await #expect(throws: WindowEngineError.permissionDenied) { try await untrusted.focus(ghost) }
    }
}
