import CoreGraphics
import Darwin
import Foundation
import TandemControl
import TandemCore
import TandemTesting
import TandemUI
import Testing
@testable import ControlServer
@testable import Coordinator

private enum W {
    static let chromeDocs = FakeWindowEngine.mockID(1)
    static let terminal = FakeWindowEngine.mockID(3)
}

@MainActor
private final class Bar: TabBarHosting {
    var intents = TabBarIntents()
    private(set) var isShown = false
    func update(group: WindowGroup, statuses: [GroupTab.ID: TabStatus]) {}
    func show(aboveContentFrame contentFrame: CGRect) { isShown = true }
    func hide() { isShown = false }
    func close() { isShown = false }
}

@MainActor
private struct NoOrdering: TabBarOrdering {
    func orderBar(_ bar: any TabBarHosting, above window: WindowIdentifier) {}
}

@MainActor
private func makeHandler() async -> (ControlHandler, GroupCoordinator, FakeWindowEngine) {
    let engine = FakeWindowEngine()
    let screens = [CGRect(x: 0, y: 25, width: 1440, height: 875), CGRect(x: 1440, y: 0, width: 1920, height: 1055)]
    let environment = CoordinatorEnvironment(
        makeTabBar: { _ in Bar() },
        ordering: NoOrdering(),
        screenFrame: { rect in screens.max { $0.intersection(rect).width * $0.intersection(rect).height < $1.intersection(rect).width * $1.intersection(rect).height } },
        sleep: { try await Task.sleep(for: $0 / 50) },
        launchGracePeriod: .seconds(30),
        isAppRunning: { _ in true },
        barHideDelay: .zero,
        isMouseButtonDown: { false },
        saveDelay: .milliseconds(20),
        sessionID: nil,
        backgroundMinimizeDelay: nil,
        isAppHidden: { _ in false }
    )
    let coordinator = GroupCoordinator(engine: engine, store: nil, environment: environment)
    await coordinator.start()
    var diagnosticsOn = false
    let handler = ControlHandler(coordinator: coordinator, appVersion: "test", displays: { screens }, setDiagnostics: { on in
        diagnosticsOn = on
        coordinator.diagnostics = on ? DiagnosticsRecorder(fileURL: nil) : nil
    })
    _ = diagnosticsOn
    return (handler, coordinator, engine)
}

private func id(_ w: WindowIdentifier) -> JSONValue { .string(w.shortID) }

@MainActor
@Suite struct ControlHandlerTests {
    @Test func listsWindowsAndCreatesAGroup() async throws {
        let (handler, coordinator, _) = await makeHandler()
        defer { coordinator.stop() }
        let windows = await handler.handle(.init(id: 1, method: "windows.list"))
        #expect(windows.error == nil)
        #expect(windows.result?.array?.count == FakeWindowEngine.mockWindows.count)

        let created = await handler.handle(.init(id: 2, method: "groups.create", params: ["windows": [id(W.terminal), id(W.chromeDocs)], "name": "Work"]))
        #expect(created.error == nil, "\(String(describing: created.error))")
        #expect(created.result?["name"]?.string == "Work")
        #expect(created.result?["tabs"]?.array?.count == 2)
        #expect(coordinator.workspace.groups.count == 1)
    }

    @Test func selectsTabsByPrefixAndMovesToAnotherDisplay() async throws {
        let (handler, coordinator, engine) = await makeHandler()
        defer { coordinator.stop() }
        let created = await handler.handle(.init(id: 1, method: "groups.create", params: ["windows": [id(W.terminal), id(W.chromeDocs)]]))
        let group = try #require(created.result?["id"]?.string)
        let firstTab = try #require(created.result?["tabs"]?.array?.first?["id"]?.string)

        let selected = await handler.handle(.init(id: 2, method: "tabs.select", params: ["tab": .string(String(firstTab.prefix(6)))]))
        #expect(selected.error == nil, "\(String(describing: selected.error))")
        #expect(selected.result?["window"]?.string == W.terminal.shortID)

        let moved = await handler.handle(.init(id: 3, method: "groups.moveToDisplay", params: ["group": .string(group), "display": 1]))
        #expect(moved.error == nil, "\(String(describing: moved.error))")
        let x = try #require(moved.result?["frame"]?["x"]?.double)
        #expect(x >= 1440)
        #expect((await engine.windows.first { $0.id == W.terminal }?.frame.minX ?? 0) >= 1440)
    }

    @Test func splitsAndUnsplitsAGroup() async throws {
        let (handler, coordinator, engine) = await makeHandler()
        defer { coordinator.stop() }
        let created = await handler.handle(.init(id: 1, method: "groups.create", params: ["windows": [id(W.terminal), id(W.chromeDocs)]]))
        let group = try #require(created.result?["id"]?.string)
        let tabs = try #require(created.result?["tabs"]?.array)
        let left = try #require(tabs[0]["id"]?.string), right = try #require(tabs[1]["id"]?.string)

        let split = await handler.handle(.init(id: 2, method: "groups.split", params: ["tab": .string(right), "with": .string(left), "ratio": 0.3]))
        #expect(split.error == nil, "\(String(describing: split.error))")
        #expect(split.result?["split"]?["left"]?.string == left)
        #expect(split.result?["split"]?["ratio"]?.double == 0.3)
        let groupID = try #require(UUID(uuidString: group))
        let content = try #require(coordinator.group(groupID)?.contentFrame)
        let leftFrame = try #require(await engine.windows.first { $0.id == W.terminal }?.frame)
        #expect(abs(leftFrame.width - (content.width * 0.3).rounded()) < 1)

        let unsplit = await handler.handle(.init(id: 3, method: "groups.unsplit", params: ["group": .string(group)]))
        #expect(unsplit.result?["split"] == .null)
        #expect(await engine.windows.first { $0.id == W.terminal }?.frame == content)
    }

    @Test func reportsErrorsClearly() async throws {
        let (handler, coordinator, _) = await makeHandler()
        defer { coordinator.stop() }
        #expect(await handler.handle(.init(id: 1, method: "nope")).error?.code == "unknown_method")
        #expect(await handler.handle(.init(id: 2, method: "groups.create", params: ["windows": []])).error?.code == "bad_params")
        #expect(await handler.handle(.init(id: 3, method: "groups.create", params: ["windows": ["1:999"]])).error?.code == "not_found")
        #expect(await handler.handle(.init(id: 4, method: "diagnostics.tail")).error?.code == "diagnostics_off")
        _ = await handler.handle(.init(id: 5, method: "diagnostics.set", params: ["on": true]))
        let tail = await handler.handle(.init(id: 6, method: "diagnostics.tail", params: ["count": 5]))
        #expect(tail.error == nil)
        #expect((tail.result?.array?.count ?? 0) >= 1)
    }

    @Test func helpListsEveryMethod() async throws {
        let (handler, coordinator, _) = await makeHandler()
        defer { coordinator.stop() }
        let help = await handler.handle(.init(id: 1, method: "help"))
        #expect(help.result?.array?.count == ControlProtocol.methods.count)
    }
}

@Suite struct ControlSocketTests {
    static func socketURL() -> URL {
        URL(fileURLWithPath: "/tmp/tt-test-\(UUID().uuidString.prefix(8)).sock")
    }

    @Test func roundTripsRequestsAndProtectsTheSocket() async throws {
        let url = Self.socketURL()
        let server = ControlSocketServer(url: url) { request in
            .init(id: request.id, result: ["echo": .string(request.method)])
        }
        try server.start()
        defer { server.stop() }
        var info = stat()
        #expect(stat(url.path, &info) == 0)
        #expect(info.st_mode & 0o777 == 0o600)

        let response = try await Task.detached {
            let client = try ControlClient(socketURL: url)
            let first = try client.call("status")
            let second = try client.call("groups.list")
            return [first, second]
        }.value
        #expect(response[0].result?["echo"]?.string == "status")
        #expect(response[1].id == 2)

        server.stop()
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(throws: ControlClient.ClientError.self) { _ = try ControlClient(socketURL: url) }
    }

    @Test func rejectsMalformedLines() async throws {
        let url = Self.socketURL()
        let server = ControlSocketServer(url: url) { .init(id: $0.id, result: .null) }
        try server.start()
        defer { server.stop() }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            let bytes = Array(url.path.utf8)
            buffer.copyBytes(from: bytes)
            buffer[bytes.count] = 0
        }
        _ = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        defer { close(fd) }
        let junk = Array("not json\n".utf8)
        _ = write(fd, junk, junk.count)
        var buffer = [UInt8](repeating: 0, count: 4096)
        var timeout = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        let count = read(fd, &buffer, buffer.count)
        #expect(count > 0)
        let text = String(decoding: buffer[0..<max(count, 0)], as: UTF8.self)
        #expect(text.contains("bad_params"))
    }
}
