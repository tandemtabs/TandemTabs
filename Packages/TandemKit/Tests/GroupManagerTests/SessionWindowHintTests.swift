import CoreGraphics
import Foundation
import TandemCore
import Testing
@testable import GroupManager

/// ADR-0011: two identical windows (same app, title and frame) are told apart by their window
/// number, but only within the login session the hint was saved in.
@Suite struct SessionWindowHintTests {
    static let terminal = "com.apple.Terminal"
    static let title = "omarahmed — -zsh — 204×52"
    static let frame = CGRect(x: 0, y: 59, width: 1438, height: 763)

    static func reference(number: UInt32, session: String) -> WindowReference {
        WindowReference(
            bundleIdentifier: terminal, appDisplayName: "Terminal", lastKnownTitle: title,
            lastKnownFrame: frame, subrole: "AXStandardWindow", windowIndexHint: 0,
            sessionWindowHint: SessionWindowHint(windowNumber: number, session: session)
        )
    }

    static func candidate(token: UInt64, number: UInt32) -> WindowCandidate {
        WindowCandidate(
            id: WindowIdentifier(pid: 84083, token: token, cgWindowID: number),
            bundleIdentifier: terminal, title: title, frame: frame, index: 0
        )
    }

    func isBound(_ outcome: ResolutionOutcome?) -> Bool {
        if case .bound = outcome { return true }
        return false
    }

    let tabA = UUID()
    let tabB = UUID()

    func requests() -> [ResolutionRequest] {
        [ResolutionRequest(tabID: tabA, reference: Self.reference(number: 5646, session: "S1")),
         ResolutionRequest(tabID: tabB, reference: Self.reference(number: 6357, session: "S1"))]
    }

    /// Candidates listed in the "wrong" order, so a tie-break would swap them.
    let candidates = [candidate(token: 1, number: 6357), candidate(token: 2, number: 5646)]

    @Test func sameSessionBindsEachTabToItsOwnWindow() {
        let outcomes = WindowResolver(currentSession: "S1").resolve(requests(), candidates: candidates)
        #expect(outcomes[tabA] == .bound(candidates[1].id))
        #expect(outcomes[tabB] == .bound(candidates[0].id))
    }

    @Test func otherSessionIgnoresTheHintAndStaysAmbiguous() {
        let outcomes = WindowResolver(currentSession: "S2").resolve(requests(), candidates: candidates)
        #expect(!isBound(outcomes[tabA]))
        #expect(!isBound(outcomes[tabB]))
    }

    @Test func noSessionIgnoresTheHint() {
        let resolver = WindowResolver()
        #expect(resolver.score(Self.reference(number: 5646, session: "S1"), candidates[1])
            == resolver.score(Self.reference(number: 5646, session: "S1"), candidates[0]))
    }

    @Test func oldStateWithoutHintStillDecodes() throws {
        let json = #"{"bundleIdentifier":"com.apple.Terminal","appDisplayName":"Terminal","lastKnownTitle":"x"}"#
        let reference = try JSONDecoder().decode(WindowReference.self, from: Data(json.utf8))
        #expect(reference.sessionWindowHint == nil)
    }
}
