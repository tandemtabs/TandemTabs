import Testing
@testable import FixtureProtocol

@Suite struct FixtureCommandParsingTests {
    @Test func openWithAndWithoutPrefix() throws {
        #expect(try FixtureCommand.parse("open 3").get() == .open(count: 3, prefix: nil))
        #expect(try FixtureCommand.parse("open 2 Doc  Title").get() == .open(count: 2, prefix: "Doc  Title"))
        #expect(throws: FixtureCommand.ParseError.self) { try FixtureCommand.parse("open 0").get() }
    }

    @Test func openTitledKeepsWholeTitle() throws {
        #expect(try FixtureCommand.parse("open-titled Same Title").get() == .openTitled("Same Title"))
    }

    @Test func renameNormalizesID() throws {
        #expect(try FixtureCommand.parse("rename 2 New — Title").get() == .rename(id: "w2", title: "New — Title"))
        #expect(try FixtureCommand.parse("rename w2 X").get() == .rename(id: "w2", title: "X"))
    }

    @Test func sizes() throws {
        #expect(try FixtureCommand.parse("min-size all 800x600").get()
                == .minSize(.all, FixtureSize(width: 800, height: 600)))
        #expect(try FixtureCommand.parse("max-size w1 400x300").get()
                == .maxSize(.window("w1"), FixtureSize(width: 400, height: 300)))
        #expect(throws: FixtureCommand.ParseError.self) { try FixtureCommand.parse("min-size w1 800").get() }
    }

    @Test func frameAndHang() throws {
        #expect(try FixtureCommand.parse("frame w1 10 20 300 200").get()
                == .frame(id: "w1", FixtureFrame(x: 10, y: 20, width: 300, height: 200)))
        #expect(try FixtureCommand.parse("hang 2.5").get() == .hang(seconds: 2.5))
        #expect(throws: FixtureCommand.ParseError.self) { try FixtureCommand.parse("hang 0").get() }
    }

    @Test func simpleVerbs() throws {
        #expect(try FixtureCommand.parse("  quit ").get() == .quit)
        #expect(try FixtureCommand.parse("list").get() == .list)
        #expect(try FixtureCommand.parse("close w4").get() == .close(id: "w4"))
        #expect(try FixtureCommand.parse("resizable all off").get() == .resizable(.all, false))
        #expect(FixtureCommand.parse("") == .failure(.empty))
        #expect(FixtureCommand.parse("explode") == .failure(.unknownVerb("explode")))
    }

    @Test func launchOptions() throws {
        let options = try FixtureOptions.parse([
            "--instance", "a", "--windows", "3", "--min-size", "500x400",
            "--run", "rename w1 X", "--no-stdin", "-NSDocumentRevisionsDebugMode", "YES",
        ]).get()
        #expect(options.instance == "a")
        #expect(options.windows == 3)
        #expect(options.minSize == FixtureSize(width: 500, height: 400))
        #expect(options.startupCommands == ["rename w1 X"])
        #expect(options.readStdin == false)
        #expect(throws: FixtureCommand.ParseError.self) { try FixtureOptions.parse(["--bogus"]).get() }
    }
}
