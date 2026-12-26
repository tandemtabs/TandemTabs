import CoreGraphics
import Foundation
import Persistence
import TandemCore
import TandemTesting
import TandemUI
import Testing
@testable import Coordinator

// MARK: - Fakes

@MainActor
final class FakeTabBar: TabBarHosting {
    let groupID: WindowGroup.ID
    var intents = TabBarIntents()
    private(set) var isShown = false
    private(set) var isClosed = false
    private(set) var lastGroup: WindowGroup
    private(set) var lastStatuses: [GroupTab.ID: TabStatus] = [:]
    private(set) var shownFrames: [CGRect] = []
    private(set) var keyboardNavigationRequests = 0
    private(set) var hideCount = 0
    private(set) var lowerCount = 0

    init(group: WindowGroup) {
        groupID = group.id
        lastGroup = group
    }

    func update(group: WindowGroup, statuses: [GroupTab.ID: TabStatus]) {
        lastGroup = group
        lastStatuses = statuses
    }

    func show(aboveContentFrame contentFrame: CGRect) {
        isShown = true
        if shownFrames.last != contentFrame { shownFrames.append(contentFrame) }
    }

    func hide() {
        if isShown { hideCount += 1 }
        isShown = false
    }
    func beginKeyboardNavigation() { keyboardNavigationRequests += 1 }
    func lowerLevel() { lowerCount += 1 }
    func close() { isShown = false; isClosed = true }
}

@MainActor
final class FakeOrdering: TabBarOrdering {
    struct Call: Equatable {
        let groupID: WindowGroup.ID
        let window: WindowIdentifier
    }

    private(set) var calls: [Call] = []

    func orderBar(_ bar: any TabBarHosting, above window: WindowIdentifier) {
        guard let bar = bar as? FakeTabBar else { return }
        calls.append(Call(groupID: bar.groupID, window: window))
    }

    func reset() { calls.removeAll() }
}

/// Records every requested sleep. The harness then sleeps 1/50 of it for real.
actor SleepRecorder {
    private(set) var requests: [Duration] = []
    func record(_ duration: Duration) { requests.append(duration) }
    func reset() { requests.removeAll() }
}

@MainActor
final class FakeHotkeys: HotkeyRegistering {
    var handler: (@MainActor (HotkeyAction) -> Void)?
    var registered: [HotkeyBinding] = []
    var refuse: Set<HotkeyAction> = []

    func register(_ bindings: [HotkeyBinding], handler: @escaping @MainActor (HotkeyAction) -> Void) -> [HotkeyBinding] {
        self.handler = handler
        registered = bindings.filter { !refuse.contains($0.action) }
        return bindings.filter { refuse.contains($0.action) }
    }

    func unregisterAll() { registered.removeAll(); handler = nil }

    func press(_ action: HotkeyAction) { handler?(action) }
}

// MARK: - Harness

@MainActor
final class Harness {
    let engine: FakeWindowEngine
    let ordering = FakeOrdering()
    let sleeps = SleepRecorder()
    let directory: URL
    let store: JSONStateStore
    private(set) var bars: [FakeTabBar] = []
    var coordinator: GroupCoordinator!
    var screen: CGRect?
    /// Off by default so other tests never see background tabs minimize (ADR-0012).
    let backgroundMinimizeDelay: Duration?
    /// Bundle identifiers of running apps for the ADR-0013 launch sweep; nil = every app runs.
    var runningApps: Set<String>?
    /// The primary mouse button (ADR-0014 live drag).
    var mouseDown = false

    static let frame = CGRect(x: 240, y: 180, width: 1100, height: 720)
    static let barHeight = TabBarGeometry.barHeight
    /// The content frame a group made from a mock window gets.
    static let content = CGRect(x: 240, y: 180 + barHeight, width: 1100, height: 720 - barHeight)

    init(
        windows: [WindowDescriptor] = FakeWindowEngine.mockWindows,
        directory: URL? = nil,
        launchGrace: Duration = .seconds(30),
        barHideDelay: Duration = .zero,
        backgroundMinimizeDelay: Duration? = nil
    ) {
        self.backgroundMinimizeDelay = backgroundMinimizeDelay
        engine = FakeWindowEngine(windows: windows)
        self.directory = directory ?? FileManager.default.temporaryDirectory
            .appendingPathComponent("CoordinatorTests-\(UUID().uuidString)", isDirectory: true)
        store = JSONStateStore(directory: self.directory)
        coordinator = makeCoordinator(launchGrace: launchGrace, barHideDelay: barHideDelay)
    }

    func makeCoordinator(launchGrace: Duration, barHideDelay: Duration) -> GroupCoordinator {
        let sleeps = sleeps
        let environment = CoordinatorEnvironment(
            // `weak`, not `unowned`: coordinator tasks (grace timers, retries) can outlive the harness
            // at the end of a test, and an unowned read then crashes the whole test process.
            makeTabBar: { [weak self] group in
                let bar = FakeTabBar(group: group)
                self?.bars.append(bar)
                return bar
            },
            ordering: ordering,
            screenFrame: { [weak self] _ in self?.screen },
            sleep: { duration in
                await sleeps.record(duration)
                try await Task.sleep(for: duration / 50)
            },
            launchGracePeriod: launchGrace,
            isAppRunning: { [weak self] bundleID in self?.runningApps?.contains(bundleID) ?? true },
            barHideDelay: barHideDelay,
            isMouseButtonDown: { [weak self] in self?.mouseDown ?? false },
            saveDelay: .milliseconds(20),
            backgroundMinimizeDelay: backgroundMinimizeDelay,
            isAppHidden: { _ in false } // mock pids may belong to real processes
        )
        return GroupCoordinator(engine: engine, store: store, environment: environment)
    }

    func bar(for groupID: WindowGroup.ID) -> FakeTabBar? {
        bars.last { $0.groupID == groupID && !$0.isClosed }
    }

    func start() async {
        await coordinator.start()
    }

    /// Focuses a window as the user would and waits for the coordinator to see it.
    func userFocus(_ id: WindowIdentifier) async throws {
        await engine.simulateFocus(id)
        try await eventually { self.coordinator.focusedWindow == id }
    }

    /// Starts, focuses `front` and creates a group from it.
    func startWithGroup(front: WindowIdentifier) async throws -> WindowGroup.ID {
        await start()
        try await userFocus(front)
        return try #require(await coordinator.createGroupFromFrontWindow())
    }

    func cleanUp() {
        coordinator.stop()
        try? FileManager.default.removeItem(at: directory)
    }
}

/// Polls `condition` until it holds (default timeout 2 s).
@MainActor
func eventually(
    timeout: Duration = .seconds(2),
    _ condition: @MainActor () async -> Bool,
    sourceLocation: SourceLocation = #_sourceLocation
) async throws {
    let clock = ContinuousClock()
    let deadline = clock.now + timeout
    while clock.now < deadline {
        if await condition() { return }
        try await Task.sleep(for: .milliseconds(5))
    }
    Issue.record("condition not met within \(timeout)", sourceLocation: sourceLocation)
    throw CancellationError()
}

/// Lets queued main-actor work and the event loop run.
@MainActor
func settle(_ duration: Duration = .milliseconds(60)) async throws {
    try await Task.sleep(for: duration)
}

extension FakeWindowEngine {
    static let chromeDocs = mockID(1)
    static let chromePR = mockID(2)
    static let terminal = mockID(3)
    static let vsCode = mockID(4)
    static let finder = mockID(5)
    static let slack = mockID(6)
}
