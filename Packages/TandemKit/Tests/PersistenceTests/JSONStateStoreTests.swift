import CoreGraphics
import Foundation
import TandemCore
import Testing
@testable import Persistence

/// A fresh temporary directory per test, removed afterwards.
final class TempDir: Sendable {
    let url: URL
    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("TandemTabsTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: url) }

    var stateURL: URL { url.appendingPathComponent("state.json") }

    func write(_ string: String) throws {
        try Data(string.utf8).write(to: stateURL)
    }

    func files() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: url.path).sorted()
    }
}

func fixture(_ name: String) throws -> Data {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
    return try Data(contentsOf: url)
}

func sampleWorkspaces() -> [Workspace] {
    let a = GroupTab(
        reference: WindowReference(
            bundleIdentifier: "com.apple.TextEdit", appDisplayName: "TextEdit", lastKnownTitle: "Notes — Edited",
            lastKnownFrame: CGRect(x: 10.5, y: -20, width: 800, height: 600), subrole: "AXStandardWindow", windowIndexHint: 2
        ),
        preGroupFrame: CGRect(x: 1, y: 2, width: 3, height: 4)
    )
    let b = GroupTab(reference: WindowReference(bundleIdentifier: "com.apple.Safari", appDisplayName: "Safari", lastKnownTitle: "Ünïcödé 🚀"))
    let group = WindowGroup(
        name: "Work", tabs: [a, b], activeTabID: b.id,
        contentFrame: CGRect(x: 0, y: 25, width: 1200, height: 800),
        displayHint: DisplayHint(localizedName: "LG UltraFine", frame: CGRect(x: -1920, y: 0, width: 1920, height: 1080))
    )
    let solo = WindowGroup(tabs: [GroupTab(reference: WindowReference(bundleIdentifier: "x", appDisplayName: "X", lastKnownTitle: ""))])
    return [Workspace(name: "Default", groups: [group, solo]), Workspace(name: "Empty")]
}

/// The fake legacy schema used to prove the migration mechanism: v0 stored groups at the
/// top level (no workspaces) and called the title `title`.
let fakeV0Migration = Migration(from: 0) { object in
    guard let groups = object["groups"] as? [JSONObject] else {
        struct MissingGroups: Error {}
        throw MissingGroups()
    }
    let migratedGroups: [JSONObject] = groups.map { group in
        var group = group
        group["tabs"] = (group["tabs"] as? [JSONObject] ?? []).map { tab in
            var tab = tab
            if var ref = tab["reference"] as? JSONObject {
                ref["lastKnownTitle"] = ref.removeValue(forKey: "title") ?? ""
                tab["reference"] = ref
            }
            return tab
        }
        return group
    }
    var out = object
    out.removeValue(forKey: "groups")
    out["workspaces"] = [[
        "id": "00000000-0000-0000-0000-000000000000",
        "name": "Default",
        "groups": migratedGroups,
    ] as JSONObject]
    return out
}

let fixedDate = Date(timeIntervalSince1970: 1_796_000_000) // 2026-11-30T00:53:20Z

@Suite("JSON state store")
struct JSONStateStoreTests {

    @Test func missingFileIsFreshStart() async throws {
        let dir = try TempDir()
        let result = try await JSONStateStore(directory: dir.url).load()
        #expect(result == StateLoadResult(workspaces: [], source: .noFile))
    }

    @Test func roundTrip() async throws {
        let dir = try TempDir()
        let store = JSONStateStore(directory: dir.url)
        let workspaces = sampleWorkspaces()
        try await store.save(workspaces)
        let loaded = try await JSONStateStore(directory: dir.url).load()
        #expect(loaded.workspaces == workspaces)
        #expect(loaded.source == .loaded(migratedFrom: nil))
        #expect(try dir.files() == ["state.json"])
    }

    @Test func saveCreatesMissingDirectory() async throws {
        let dir = try TempDir()
        let nested = dir.url.appendingPathComponent("a/b/TandemTabs")
        let store = JSONStateStore(directory: nested)
        try await store.save(sampleWorkspaces())
        #expect(FileManager.default.fileExists(atPath: nested.appendingPathComponent("state.json").path))
    }

    @Test func envelopeShapeAndNoPIDs() async throws {
        let dir = try TempDir()
        try await JSONStateStore(directory: dir.url).save(sampleWorkspaces())
        let data = try Data(contentsOf: dir.stateURL)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(object.keys) == ["schemaVersion", "workspaces"])
        #expect(object["schemaVersion"] as? Int == 1)
        let text = String(decoding: data, as: UTF8.self)
        #expect(!text.contains("pid"))
        #expect(!text.contains("token"))
    }

    @Test func saveOverwritesPreviousState() async throws {
        let dir = try TempDir()
        let store = JSONStateStore(directory: dir.url)
        try await store.save(sampleWorkspaces())
        try await store.save([])
        #expect(try await store.load().workspaces == [])
    }

    @Test func v1FixtureDecodes() async throws {
        let dir = try TempDir()
        try fixture("state-v1").write(to: dir.stateURL)
        let result = try await JSONStateStore(directory: dir.url).load()
        #expect(result.source == .loaded(migratedFrom: nil))
        let group = try #require(result.workspaces.first?.groups.first)
        #expect(group.name == "Writing")
        #expect(group.tabs.count == 2)
        #expect(group.activeTabID == UUID(uuidString: "33333333-3333-3333-3333-333333333333"))
        #expect(group.contentFrame == CGRect(x: 10, y: 20, width: 800, height: 600))
        #expect(group.displayHint?.localizedName == "Built-in Retina Display")
        #expect(group.tabs[0].preGroupFrame == CGRect(x: 100, y: 100, width: 640, height: 480))
        #expect(group.tabs[0].reference.windowIndexHint == 0)
        #expect(group.tabs[1].reference.lastKnownFrame == nil)
    }

    // MARK: corruption

    @Test(arguments: [
        "this is not json",
        "",
        "[1, 2, 3]",
        #"{"workspaces": []}"#,
        #"{"schemaVersion": "1", "workspaces": []}"#,
        #"{"schemaVersion": 1.5, "workspaces": []}"#,
        #"{"schemaVersion": true, "workspaces": []}"#,
        #"{"schemaVersion": 1}"#,
        #"{"schemaVersion": 1, "workspaces": [{"name": "missing id"}]}"#,
        #"{"schemaVersion": 1, "workspaces": [ {"#,
    ])
    func corruptFileIsMovedAsideAndStateIsEmpty(contents: String) async throws {
        let dir = try TempDir()
        try dir.write(contents)
        let store = JSONStateStore(directory: dir.url, now: { fixedDate })
        let result = try await store.load()
        #expect(result.workspaces.isEmpty)
        guard case .recoveredFromCorruption(let backup, _) = result.source else {
            Issue.record("expected recovery, got \(result.source)")
            return
        }
        #expect(backup.lastPathComponent == "state.corrupt-20261130T005320Z.json")
        #expect(try dir.files() == ["state.corrupt-20261130T005320Z.json"])
        #expect(try String(contentsOf: backup, encoding: .utf8) == contents, "the corrupt bytes are preserved")

        // The app keeps working: a save afterwards writes a fresh file.
        let workspaces = sampleWorkspaces()
        try await store.save(workspaces)
        #expect(try await store.load().workspaces == workspaces)
    }

    @Test func repeatedCorruptionDoesNotClobberEarlierBackups() async throws {
        let dir = try TempDir()
        let store = JSONStateStore(directory: dir.url, now: { fixedDate })
        try dir.write("garbage 1")
        _ = try await store.load()
        try dir.write("garbage 2")
        _ = try await store.load()
        #expect(try dir.files() == ["state.corrupt-20261130T005320Z-1.json", "state.corrupt-20261130T005320Z.json"])
    }

    // MARK: newer schema

    @Test func newerSchemaThrowsAndFileIsNeverOverwritten() async throws {
        let dir = try TempDir()
        let newer = #"{"schemaVersion": 7, "workspaces": [], "futureField": {"x": 1}}"#
        try dir.write(newer)
        let store = JSONStateStore(directory: dir.url)
        await #expect(throws: PersistenceError.unsupportedSchemaVersion(found: 7, supported: 1)) {
            try await store.load()
        }
        await #expect(throws: PersistenceError.unsupportedSchemaVersion(found: 7, supported: 1)) {
            try await store.save(sampleWorkspaces())
        }
        #expect(try String(contentsOf: dir.stateURL, encoding: .utf8) == newer)
        #expect(try dir.files() == ["state.json"])
    }

    @Test func saveWithoutLoadStillRefusesToOverwriteNewerSchema() async throws {
        let dir = try TempDir()
        let newer = #"{"schemaVersion": 2, "workspaces": []}"#
        try dir.write(newer)
        let store = JSONStateStore(directory: dir.url)
        await #expect(throws: PersistenceError.unsupportedSchemaVersion(found: 2, supported: 1)) {
            try await store.save([])
        }
        #expect(try String(contentsOf: dir.stateURL, encoding: .utf8) == newer)
    }

    // MARK: migration through the store

    @Test func v0FixtureIsMigratedOnLoad() async throws {
        let dir = try TempDir()
        try fixture("state-v0").write(to: dir.stateURL)
        let pipeline = MigrationPipeline(currentVersion: 1, migrations: [fakeV0Migration])
        let store = JSONStateStore(directory: dir.url, pipeline: pipeline)
        let result = try await store.load()
        #expect(result.source == .loaded(migratedFrom: 0))
        let ws = try #require(result.workspaces.first)
        #expect(ws.name == "Default")
        #expect(ws.groups.count == 1)
        #expect(ws.groups[0].tabs.map(\.reference.lastKnownTitle) == ["Notes.txt", "Apple"])
        #expect(ws.groups[0].tabs[0].reference.lastKnownFrame == CGRect(x: 10, y: 20, width: 800, height: 600))

        // Load does not rewrite; the next save writes the current schema.
        #expect(try String(contentsOf: dir.stateURL, encoding: .utf8).contains(#""schemaVersion": 0"#))
        try await store.save(result.workspaces)
        let reloaded = try await JSONStateStore(directory: dir.url).load()
        #expect(reloaded.source == .loaded(migratedFrom: nil))
        #expect(reloaded.workspaces == result.workspaces)
    }

    @Test func oldSchemaWithoutMigrationIsTreatedAsCorrupt() async throws {
        let dir = try TempDir()
        try fixture("state-v0").write(to: dir.stateURL)
        let result = try await JSONStateStore(directory: dir.url).load() // standard pipeline has no v0 step
        guard case .recoveredFromCorruption(_, let reason) = result.source else {
            Issue.record("expected recovery, got \(result.source)")
            return
        }
        #expect(reason.contains("migration failed"))
        #expect(result.workspaces.isEmpty)
    }

    @Test func defaultDirectoryIsApplicationSupport() {
        let path = JSONStateStore.defaultDirectory.path
        #expect(path.hasSuffix("Library/Application Support/TandemTabs"))
    }
}
