import Foundation
import Testing
@testable import TandemCore

@Test func identifierEqualityIgnoresCGWindowID() {
    let a = WindowIdentifier(pid: 10, token: 1, cgWindowID: 99)
    let b = WindowIdentifier(pid: 10, token: 1, cgWindowID: nil)
    #expect(a == b)
    #expect(Set([a, b]).count == 1)
}

@Test func modelsRoundTripThroughJSON() throws {
    let ref = WindowReference(bundleIdentifier: "com.apple.Terminal", appDisplayName: "Terminal",
                              lastKnownTitle: "zsh", lastKnownFrame: .init(x: 1, y: 2, width: 3, height: 4))
    let tab = GroupTab(reference: ref)
    let ws = Workspace(groups: [WindowGroup(tabs: [tab], activeTabID: tab.id)])
    let data = try JSONEncoder().encode(ws)
    #expect(try JSONDecoder().decode(Workspace.self, from: data) == ws)
}
