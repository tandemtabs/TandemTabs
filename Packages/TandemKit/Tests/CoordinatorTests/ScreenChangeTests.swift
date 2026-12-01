import CoreGraphics
import TandemCore
import TandemTesting
import Testing
@testable import Coordinator

private typealias W = FakeWindowEngine

/// M5 ENV-04..06: display, resolution and Dock changes.
@MainActor
@Suite struct ScreenChangeTests {
    static let laptop = CGRect(x: 0, y: 25, width: 1440, height: 875)
    static func bounds(_ screen: CGRect) -> CGRect {
        CGRect(x: screen.minX, y: screen.minY + Harness.barHeight, width: screen.width, height: screen.height - Harness.barHeight)
    }

    @Test func fillScreenGroupRefillsWhenTheVisibleAreaChanges() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        h.screen = Self.laptop
        let groupID = try await h.startWithGroup(front: W.terminal)
        await h.coordinator.toggleFillScreen(groupID)
        #expect(h.coordinator.group(groupID)?.contentFrame == Self.bounds(Self.laptop))

        // The Dock grew by 60 pt.
        let smaller = CGRect(x: 0, y: 25, width: 1440, height: 815)
        h.screen = smaller
        await h.coordinator.screenParametersChanged()
        #expect(h.coordinator.group(groupID)?.contentFrame == Self.bounds(smaller))
        #expect(await h.engine.windows.first { $0.id == W.terminal }?.frame == Self.bounds(smaller))
    }

    @Test func groupMadeFromAMaximizedWindowAlsoRefills() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        h.screen = Self.laptop
        let groupID = try await h.startWithGroup(front: W.terminal)
        h.coordinator.setGroupContentFrame(groupID, to: Self.bounds(Self.laptop))
        await h.coordinator.waitForFrameSync()

        let bigger = CGRect(x: 0, y: 25, width: 1920, height: 1055) // higher resolution
        h.screen = bigger
        await h.coordinator.screenParametersChanged()
        #expect(h.coordinator.group(groupID)?.contentFrame == Self.bounds(bigger))
    }

    @Test func groupNowPartlyOffItsScreenIsPulledBackIn() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        h.screen = Self.laptop
        let groupID = try await h.startWithGroup(front: W.terminal) // 1100 × 686 at (240, 214)
        let content = try #require(h.coordinator.group(groupID)?.contentFrame)

        let smaller = CGRect(x: 0, y: 25, width: 1280, height: 775) // lower resolution
        h.screen = smaller
        await h.coordinator.screenParametersChanged()
        let moved = try #require(h.coordinator.group(groupID)?.contentFrame)
        #expect(Self.bounds(smaller).contains(moved))
        #expect(moved.size == content.size)
    }

    @Test func groupThatStillFitsIsLeftAlone() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        h.screen = Self.laptop
        let groupID = try await h.startWithGroup(front: W.terminal)
        let content = h.coordinator.group(groupID)?.contentFrame
        await h.engine.resetCalls()
        await h.coordinator.screenParametersChanged()
        #expect(h.coordinator.group(groupID)?.contentFrame == content)
        #expect(await h.engine.calls(of: .setFrame).isEmpty)
    }

    /// Settings → Tab Bar size: a taller bar needs a taller strip at the top of the screen.
    @Test func biggerBarRefitsAFilledGroupBelowIt() async throws {
        let h = Harness()
        defer { h.cleanUp() }
        h.screen = Self.laptop
        let groupID = try await h.startWithGroup(front: W.terminal)
        await h.coordinator.toggleFillScreen(groupID)

        h.coordinator.barHeight = 40
        await h.coordinator.screenParametersChanged()
        let expected = CGRect(x: 0, y: 25 + 40, width: 1440, height: 875 - 40)
        #expect(h.coordinator.group(groupID)?.contentFrame == expected)
    }
}
