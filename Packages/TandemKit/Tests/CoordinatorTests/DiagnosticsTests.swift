import CoreGraphics
import Foundation
import TandemCore
import TandemTesting
import Testing
@testable import Coordinator

private typealias W = FakeWindowEngine

@MainActor
@Suite struct DiagnosticsTests {
    @Test func recordsFlowsWithoutTitles() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        let recorder = DiagnosticsRecorder(fileURL: nil)
        h.coordinator.diagnostics = recorder
        let groupID = try await h.startWithGroup(front: W.terminal)
        let chromeTab = try #require(await h.coordinator.addWindow(W.chromeDocs, to: groupID))
        await h.coordinator.selectTab(chromeTab)
        try await h.userFocus(W.finder)
        try await eventually { recorder.entries.contains { $0.k == "bar.hide" } }

        let kinds = Set(recorder.entries.map(\.k))
        for expected in ["diagnostics.start", "event.focused", "select.end", "sync.end", "bar.show", "bar.hide"] {
            #expect(kinds.contains(expected), "missing \(expected)")
        }
        let titles = FakeWindowEngine.mockWindows.map(\.title).filter { !$0.isEmpty }
        let dump = String(decoding: try JSONEncoder().encode(recorder.entries), as: UTF8.self)
        for title in titles { #expect(!dump.contains(title), "title leaked: \(title)") }
    }

    @Test func writesJSONLines() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("diag-\(UUID().uuidString)/d.jsonl")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let recorder = DiagnosticsRecorder(fileURL: url)
        recorder.log("a", ["x": "1"])
        recorder.log("b")
        try await Task.sleep(for: .milliseconds(50))
        await recorder.flush()
        let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n")
        #expect(lines.count == 2)
        let first = try JSONDecoder().decode(DiagnosticsRecorder.Entry.self, from: Data(lines[0].utf8))
        #expect(first.k == "a" && first.f["x"] == "1")
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
    }

    @Test func offByDefault() {
        let h = Harness()
        defer { h.cleanUp() }
        #expect(h.coordinator.diagnostics == nil)
    }
}
