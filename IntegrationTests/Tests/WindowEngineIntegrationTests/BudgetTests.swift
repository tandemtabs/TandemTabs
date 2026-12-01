import AppKit
import Coordinator
import Darwin
import Foundation
import TandemCore
import Testing
import WindowEngine

/// M5, PROJECT_PLAN §11: 10 groups × 5 tabs of real FixtureApp windows through the production
/// engine, coordinator and AppKit tab bars. Measures memory, idle CPU and tab-switch latency.
/// Only fixture windows are observed and touched (the engine is filtered to their pids).
@MainActor
@Suite(
    .serialized, .timeLimit(.minutes(3)),
    .enabled(if: !ScreenSession.isLocked, "The screen is locked")
)
struct BudgetTests {
    init() throws {
        try #require(AccessibilityPermission.isTrusted, "Grant Accessibility to the process running swift test")
    }

    static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
    }

    static func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func seconds(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1_000_000 }
        return seconds(usage.ru_utime) + seconds(usage.ru_stime)
    }

    @Test func tenGroupsOfFiveTabsStayWithinBudget() async throws {
        _ = NSApplication.shared
        var fixtures: [Fixture] = []
        defer { fixtures.forEach { $0.terminate() } }
        for _ in 0..<5 { fixtures.append(try await Fixture.launch(windows: 10, extra: ["--size", "700x450"])) }
        let pids = Set(fixtures.map(\.pid))

        let baseline = Self.footprintMB()
        let engine = AXWindowEngine(configuration: .init(appFilter: { pids.contains($0.pid) }))
        let coordinator = GroupCoordinator(engine: engine, store: nil, environment: CoordinatorEnvironment(backgroundMinimizeDelay: nil))
        await coordinator.start()
        defer { coordinator.stop(); Task { await engine.stop() } }

        let deadline = Date().addingTimeInterval(10)
        var windows: [WindowDescriptor] = []
        while Date() < deadline {
            windows = try await engine.discoverWindows().filter { pids.contains($0.id.pid) }.sorted { ($0.id.pid, $0.title) < ($1.id.pid, $1.title) }
            if windows.count == 50 { break }
            try await Task.sleep(for: .milliseconds(200))
        }
        try #require(windows.count == 50, "expected 50 fixture windows, got \(windows.count)")
        try await Task.sleep(for: .milliseconds(500)) // let the coordinator see them

        let buildStart = ContinuousClock.now
        var groups: [WindowGroup.ID] = []
        for g in 0..<10 {
            // Mix apps inside each group: window g*5+k comes from fixture k.
            let members = (0..<5).map { k in windows[k * 10 + g] }
            let groupID = try #require(await coordinator.createGroup(with: members[0].id))
            for member in members.dropFirst() {
                _ = try #require(await coordinator.addWindow(member.id, to: groupID))
            }
            groups.append(groupID)
        }
        let buildTime = ContinuousClock.now - buildStart
        #expect(coordinator.workspace.groups.count == 10)
        #expect(coordinator.workspace.allTabs.count == 50)

        try await Task.sleep(for: .seconds(1))
        let loaded = Self.footprintMB()

        // Idle CPU over 5 s with 10 groups present.
        let cpuStart = Self.cpuSeconds()
        let idleStart = ContinuousClock.now
        try await Task.sleep(for: .seconds(5))
        let idleCPU = (Self.cpuSeconds() - cpuStart) / Double((ContinuousClock.now - idleStart).components.seconds) * 100

        // Tab switch latency: 20 switches inside one group.
        let tabs = try #require(coordinator.group(groups[0])?.tabs.map(\.id))
        var latencies: [Double] = []
        for i in 0..<20 {
            let start = ContinuousClock.now
            await coordinator.selectTab(tabs[i % tabs.count])
            let elapsed = ContinuousClock.now - start
            latencies.append(Double(elapsed.components.attoseconds) / 1e15 + Double(elapsed.components.seconds) * 1000)
        }
        latencies.sort()
        let p95 = latencies[Int(Double(latencies.count - 1) * 0.95)]
        let switchFailures = coordinator.notices.filter { $0.severity != .info }.count

        let report = String(format: """
            BUDGET 10 groups / 50 tabs: footprint baseline %.1f MB → loaded %.1f MB (Δ %.1f MB); \
            build %@; idle CPU %.2f %%; switch p50 %.0f ms p95 %.0f ms; warnings %d
            """, baseline, loaded, loaded - baseline, "\(buildTime)", idleCPU,
            latencies[latencies.count / 2], p95, switchFailures)
        print(report)
        try? report.write(toFile: NSTemporaryDirectory() + "tt-budget.txt", atomically: true, encoding: .utf8)

        #expect(loaded < 80, "§11: resident memory < 80 MB with 10 groups and 50 tabs")
        #expect(idleCPU < 0.5, "§11: idle CPU < 0.5 %")
        #expect(p95 < 100, "§11: tab switch p95 < 100 ms")
        #expect(switchFailures == 0)
    }
}
