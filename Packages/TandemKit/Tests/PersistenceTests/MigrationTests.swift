import Foundation
import Testing
@testable import Persistence

@Suite("Migration pipeline")
struct MigrationTests {

    @Test func standardPipelineIsV1WithNoSteps() throws {
        #expect(MigrationPipeline.standard.currentVersion == 1)
        let object: JSONObject = ["schemaVersion": 1, "workspaces": [Any]()]
        let out = try MigrationPipeline.standard.migrate(object, from: 1)
        #expect(out["schemaVersion"] as? Int == 1)
    }

    @Test func fakeV0FixtureMigratesToV1() throws {
        let object = try #require(try JSONSerialization.jsonObject(with: fixture("state-v0")) as? JSONObject)
        let pipeline = MigrationPipeline(currentVersion: 1, migrations: [fakeV0Migration])
        let out = try pipeline.migrate(object, from: 0)
        #expect(out["schemaVersion"] as? Int == 1)
        #expect(out["groups"] == nil)
        let workspaces = try #require(out["workspaces"] as? [JSONObject])
        let groups = try #require(workspaces.first?["groups"] as? [JSONObject])
        let tabs = try #require(groups.first?["tabs"] as? [JSONObject])
        let ref = try #require(tabs.first?["reference"] as? JSONObject)
        #expect(ref["lastKnownTitle"] as? String == "Notes.txt")
        #expect(ref["title"] == nil)
    }

    @Test func stepsRunInOrderAndSetVersion() throws {
        func appendStep(_ from: Int) -> Migration {
            Migration(from: from) { object in
                var object = object
                object["trail"] = (object["trail"] as? [Int] ?? []) + [from]
                #expect(object["schemaVersion"] as? Int == from, "each step sees its own source version")
                return object
            }
        }
        // Registered out of order on purpose.
        let pipeline = MigrationPipeline(currentVersion: 3, migrations: [appendStep(2), appendStep(0), appendStep(1)])
        let out = try pipeline.migrate(["schemaVersion": 0], from: 0)
        #expect(out["trail"] as? [Int] == [0, 1, 2])
        #expect(out["schemaVersion"] as? Int == 3)

        let partial = try pipeline.migrate(["schemaVersion": 2], from: 2)
        #expect(partial["trail"] as? [Int] == [2])
    }

    @Test func missingStepFails() {
        let pipeline = MigrationPipeline(currentVersion: 3, migrations: [Migration(from: 0) { $0 }])
        #expect(throws: PersistenceError.migrationFailed(from: 1, reason: "no migration from v1")) {
            try pipeline.migrate(["schemaVersion": 0], from: 0)
        }
    }

    @Test func throwingStepFails() {
        struct Boom: Error {}
        let pipeline = MigrationPipeline(currentVersion: 1, migrations: [Migration(from: 0) { _ in throw Boom() }])
        #expect(throws: PersistenceError.self) { try pipeline.migrate([:], from: 0) }
    }

    @Test func newerVersionIsRejected() {
        #expect(throws: PersistenceError.unsupportedSchemaVersion(found: 2, supported: 1)) {
            try MigrationPipeline.standard.migrate([:], from: 2)
        }
    }

    @Test func migrationIsPure() throws {
        let object = try #require(try JSONSerialization.jsonObject(with: fixture("state-v0")) as? JSONObject)
        let pipeline = MigrationPipeline(currentVersion: 1, migrations: [fakeV0Migration])
        let a = try JSONSerialization.data(withJSONObject: pipeline.migrate(object, from: 0), options: .sortedKeys)
        let b = try JSONSerialization.data(withJSONObject: pipeline.migrate(object, from: 0), options: .sortedKeys)
        #expect(a == b)
        #expect(object["groups"] != nil, "input is not mutated")
    }
}
