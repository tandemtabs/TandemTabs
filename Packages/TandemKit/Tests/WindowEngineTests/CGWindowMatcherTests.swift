import CoreGraphics
import Foundation
import Testing
@testable import WindowEngine

private func entry(_ id: CGWindowID, pid: pid_t, _ rect: CGRect, layer: Int = 0, order: Int) -> CGWindowEntry {
    CGWindowEntry(windowID: id, ownerPID: pid, bounds: rect, layer: layer, order: order)
}

private let r1 = CGRect(x: 100, y: 100, width: 800, height: 600)
private let r2 = CGRect(x: 300, y: 200, width: 640, height: 480)

@Suite struct CGWindowMatcherTests {
    @Test func uniqueMatchByPidAndFrame() {
        let entries = [entry(1, pid: 10, r1, order: 0), entry(2, pid: 10, r2, order: 1), entry(3, pid: 11, r1, order: 2)]
        #expect(CGWindowMatcher.match(pid: 10, frame: r1, in: entries) == .unique(1))
        #expect(CGWindowMatcher.match(pid: 11, frame: r1, in: entries) == .unique(3))
        #expect(CGWindowMatcher.match(pid: 10, frame: r2, in: entries) == .unique(2))
    }

    @Test func noMatchForOtherPidOrFrame() {
        let entries = [entry(1, pid: 10, r1, order: 0)]
        #expect(CGWindowMatcher.match(pid: 99, frame: r1, in: entries) == .none)
        #expect(CGWindowMatcher.match(pid: 10, frame: r2, in: entries) == .none)
        #expect(CGWindowMatcher.match(pid: 10, frame: r1, in: entries).windowID == 1)
    }

    @Test func ignoresNonZeroLayers() {
        let entries = [entry(1, pid: 10, r1, layer: 25, order: 0)]
        #expect(CGWindowMatcher.match(pid: 10, frame: r1, in: entries) == .none)
    }

    @Test func toleratesSubPointRounding() {
        let entries = [entry(1, pid: 10, r1.offsetBy(dx: 0.5, dy: -0.5), order: 0)]
        #expect(CGWindowMatcher.match(pid: 10, frame: r1, in: entries) == .unique(1))
        let far = [entry(1, pid: 10, r1.offsetBy(dx: 3, dy: 0), order: 0)]
        #expect(CGWindowMatcher.match(pid: 10, frame: r1, in: far) == .none)
    }

    @Test func sameFrameIsAmbiguousFrontToBack() {
        let entries = [entry(7, pid: 10, r1, order: 3), entry(5, pid: 10, r1, order: 1)]
        #expect(CGWindowMatcher.match(pid: 10, frame: r1, in: entries) == .ambiguous([5, 7]))
        #expect(CGWindowMatcher.match(pid: 10, frame: r1, in: entries).windowID == nil)
    }

    @Test func excludingClaimedResolvesAmbiguity() {
        let entries = [entry(5, pid: 10, r1, order: 0), entry(7, pid: 10, r1, order: 1)]
        #expect(CGWindowMatcher.match(pid: 10, frame: r1, in: entries, excluding: [5]) == .unique(7))
    }

    @Test func matchAllNeverClaimsTwice() {
        let entries = [entry(5, pid: 10, r1, order: 0), entry(7, pid: 10, r1, order: 1), entry(9, pid: 10, r2, order: 2)]
        let results = CGWindowMatcher.matchAll([(10, r1), (10, r1), (10, r2), (10, nil)], in: entries)
        #expect(results == [.ambiguous([5, 7]), .ambiguous([7]), .unique(9), .none])
    }

    @Test func zOrderHelper() {
        let entries = [entry(5, pid: 10, r1, order: 0), entry(7, pid: 11, r1, order: 1)]
        #expect(CGWindowList.isAbove(5, 7, in: entries) == true)
        #expect(CGWindowList.isAbove(7, 5, in: entries) == false)
        #expect(CGWindowList.isAbove(5, 42, in: entries) == nil)
    }
}

@Suite struct CGWindowListParseTests {
    @Test func parsesWindowInfoDictionaries() {
        let raw: [[String: Any]] = [
            [
                kCGWindowNumber as String: NSNumber(value: 42),
                kCGWindowOwnerPID as String: NSNumber(value: 123),
                kCGWindowOwnerName as String: "Finder",
                kCGWindowLayer as String: NSNumber(value: 0),
                kCGWindowIsOnscreen as String: NSNumber(value: true),
                kCGWindowAlpha as String: NSNumber(value: 1.0),
                kCGWindowBounds as String: r1.dictionaryRepresentation as NSDictionary,
            ],
            // Missing bounds → dropped.
            [kCGWindowNumber as String: NSNumber(value: 43), kCGWindowOwnerPID as String: NSNumber(value: 1)],
            [
                kCGWindowNumber as String: NSNumber(value: 44),
                kCGWindowOwnerPID as String: NSNumber(value: 124),
                kCGWindowLayer as String: NSNumber(value: 25),
                kCGWindowBounds as String: r2.dictionaryRepresentation as NSDictionary,
            ],
        ]
        let entries = CGWindowList.parse(raw)
        #expect(entries.count == 2)
        #expect(entries[0] == CGWindowEntry(windowID: 42, ownerPID: 123, ownerName: "Finder", bounds: r1,
                                            layer: 0, isOnScreen: true, alpha: 1, order: 0))
        #expect(entries[1].windowID == 44)
        #expect(entries[1].layer == 25)
        #expect(entries[1].isOnScreen == false)
        #expect(entries[1].order == 2)
    }
}
