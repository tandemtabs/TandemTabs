import CoreGraphics
import Foundation
import TandemCore
import Testing
@testable import GroupManager

private let safari = "com.apple.Safari"
private let textEdit = "com.apple.TextEdit"
private let left = CGRect(x: 0, y: 0, width: 800, height: 600)
private let right = CGRect(x: 1000, y: 0, width: 800, height: 600)

private func win(_ token: UInt64, pid: pid_t = 100) -> WindowIdentifier {
    WindowIdentifier(pid: pid, token: token)
}

private func ref(
    _ title: String,
    bundle: String = textEdit,
    app: String = "TextEdit",
    frame: CGRect? = nil,
    subrole: String? = "AXStandardWindow",
    index: Int? = nil
) -> WindowReference {
    WindowReference(
        bundleIdentifier: bundle, appDisplayName: app, lastKnownTitle: title,
        lastKnownFrame: frame, subrole: subrole, windowIndexHint: index
    )
}

private func cand(
    _ token: UInt64,
    _ title: String,
    bundle: String = textEdit,
    frame: CGRect = .zero,
    subrole: String? = "AXStandardWindow",
    index: Int? = nil
) -> WindowCandidate {
    WindowCandidate(id: win(token), bundleIdentifier: bundle, title: title, frame: frame, subrole: subrole, index: index)
}

private func request(_ reference: WindowReference) -> ResolutionRequest {
    ResolutionRequest(tabID: UUID(), reference: reference)
}

@Suite("Title normalization")
struct TitleNormalizerTests {
    @Test(arguments: [
        ("  Hello   World  ", "hello world"),
        ("(3) Inbox", "inbox"),
        ("(12) Inbox - Gmail", "inbox - gmail"),
        ("Report — Edited", "report"),
        ("Report - Edited", "report"),
        ("Report – Edited", "report"),
        ("Notes.txt — TextEdit", "notes.txt"),
        ("Notes.txt - TextEdit", "notes.txt"),
        ("Notes.txt — Edited — TextEdit", "notes.txt"),
        ("(2) Notes.txt — TextEdit — Edited", "notes.txt"),
        ("(abc) Title", "(abc) title"),
        ("(3)NoSpace", "(3)nospace"),
        ("Edited", "edited"),
        ("TextEdit", "textedit"),
        ("Pre-Edited draft", "pre-edited draft"),
    ])
    func normalizes(input: String, expected: String) {
        #expect(TitleNormalizer.normalize(input, appName: "TextEdit") == expected)
    }

    @Test func noAppName() {
        #expect(TitleNormalizer.normalize("Doc — TextEdit") == "doc — textedit")
        #expect(TitleNormalizer.normalize("Doc — TextEdit", appName: "") == "doc — textedit")
    }
}

@Suite("Window resolver scoring")
struct WindowResolverScoringTests {
    let resolver = WindowResolver()

    @Test func exactTitleOnly() {
        #expect(resolver.score(ref("Doc", subrole: nil), cand(1, "Doc", subrole: nil)) == 4)
    }

    @Test func exactAndNormalizedDoNotStack() {
        #expect(resolver.score(ref("Doc", subrole: nil), cand(1, "Doc", subrole: nil)) == 4)
        #expect(resolver.score(ref("Doc", subrole: nil), cand(1, "Doc — Edited", subrole: nil)) == 2)
    }

    @Test func allSignals() {
        let r = ref("Doc", frame: left, index: 0)
        #expect(resolver.score(r, cand(1, "Doc", frame: left, index: 0)) == 8)
    }

    @Test func differentBundleScoresZero() {
        #expect(resolver.score(ref("Doc"), cand(1, "Doc", bundle: safari)) == 0)
    }

    @Test func frameOverlapThreshold() {
        let r = ref("x", frame: CGRect(x: 0, y: 0, width: 100, height: 100), subrole: nil)
        // 80% covered → +2
        #expect(resolver.score(r, cand(1, "y", frame: CGRect(x: 20, y: 0, width: 100, height: 100), subrole: nil)) == 2)
        // 79% covered → 0
        #expect(resolver.score(r, cand(1, "y", frame: CGRect(x: 21, y: 0, width: 100, height: 100), subrole: nil)) == 0)
        // fully containing → +2
        #expect(resolver.score(r, cand(1, "y", frame: CGRect(x: -50, y: -50, width: 500, height: 500), subrole: nil)) == 2)
        // no lastKnownFrame → 0
        #expect(resolver.score(ref("x", subrole: nil), cand(1, "y", frame: left, subrole: nil)) == 0)
        // zero-area lastKnownFrame → 0
        #expect(WindowResolver.overlapFraction(of: .zero, coveredBy: left) == 0)
    }

    @Test func subroleAndIndexNeedBothSides() {
        #expect(resolver.score(ref("x", subrole: nil, index: nil), cand(1, "y", subrole: nil, index: 0)) == 0)
        #expect(resolver.score(ref("x", subrole: "AXDialog"), cand(1, "y", subrole: "AXStandardWindow")) == 0)
        #expect(resolver.score(ref("x", subrole: "AXDialog", index: 2), cand(1, "y", subrole: "AXDialog", index: 2)) == 2)
    }

    @Test func emptyTitlesDoNotMatchNormalized() {
        // Exact match of two empty titles still counts as exact.
        #expect(resolver.score(ref("", subrole: nil), cand(1, "", subrole: nil)) == 4)
        #expect(resolver.score(ref("  ", subrole: nil), cand(1, "", subrole: nil)) == 0)
    }
}

@Suite("Window resolver assignment")
struct WindowResolverAssignmentTests {
    let resolver = WindowResolver()

    @Test func singleExactMatchBinds() {
        let r = request(ref("Notes.txt", frame: left))
        let out = resolver.resolve([r], candidates: [cand(1, "Notes.txt", frame: left)])
        #expect(out[r.tabID] == .bound(win(1)))
    }

    @Test func appWithZeroWindowsIsNotFound() {
        let r = request(ref("Notes.txt"))
        let out = resolver.resolve([r], candidates: [cand(1, "Notes.txt", bundle: safari)])
        #expect(out[r.tabID] == .notFound)
        #expect(out[r.tabID]?.bindingState == .disconnected)
        #expect(resolver.resolve([r], candidates: [])[r.tabID] == .notFound)
    }

    @Test func noRequestsYieldsEmpty() {
        #expect(resolver.resolve([], candidates: [cand(1, "x")]).isEmpty)
    }

    @Test func weakSingleCandidateIsAmbiguousNotGuessed() {
        // A relaunched app opened one untitled window: same subrole only (score 1).
        let r = request(ref("Notes.txt", frame: left))
        let out = resolver.resolve([r], candidates: [cand(1, "Untitled", frame: right)])
        #expect(out[r.tabID] == .ambiguous([win(1)]))
        #expect(out[r.tabID]?.bindingState == .ambiguous([win(1)]))
    }

    @Test func alreadyBoundWindowsAreExcluded() {
        let r = request(ref("Notes.txt"))
        let out = resolver.resolve([r], candidates: [cand(1, "Notes.txt")], excluding: [win(1)])
        #expect(out[r.tabID] == .notFound)
    }

    @Test func duplicateCandidateIDsAreDeduplicated() {
        let r = request(ref("Notes.txt"))
        let out = resolver.resolve([r], candidates: [cand(1, "Notes.txt"), cand(1, "Notes.txt")])
        #expect(out[r.tabID] == .bound(win(1)))
    }

    @Test func duplicateTitlesResolvedByFrame() {
        // Two "Untitled" windows; each tab remembers where it was.
        let a = request(ref("Untitled", frame: left))
        let b = request(ref("Untitled", frame: right))
        let out = resolver.resolve([a, b], candidates: [
            cand(1, "Untitled", frame: right),
            cand(2, "Untitled", frame: left),
        ])
        #expect(out[a.tabID] == .bound(win(2)))
        #expect(out[b.tabID] == .bound(win(1)))
    }

    @Test func duplicateTitlesResolvedByIndexHintAloneAreAmbiguous() {
        // Same title, same frame: only the index differs (lead of 1 < 2). Never guess.
        let a = request(ref("Untitled", frame: left, index: 0))
        let out = resolver.resolve([a], candidates: [
            cand(1, "Untitled", frame: left, index: 0),
            cand(2, "Untitled", frame: left, index: 1),
        ])
        #expect(out[a.tabID] == .ambiguous([win(1), win(2)]))
    }

    @Test func duplicateTitlesIndistinguishableAreAmbiguous() {
        let a = request(ref("Untitled"))
        let b = request(ref("Untitled"))
        let out = resolver.resolve([a, b], candidates: [cand(1, "Untitled"), cand(2, "Untitled")])
        #expect(out[a.tabID] == .ambiguous([win(1), win(2)]))
        #expect(out[b.tabID] == .ambiguous([win(1), win(2)]))
    }

    @Test func browserTitleChurnBindsByNormalizedTitleAndFrame() {
        // Saved "(3) Inbox - Gmail — Safari"; now "(5) Inbox - Gmail". Normalized +2, frame +2, subrole +1 = 5.
        let r = request(ref("(3) Inbox - Gmail — Safari", bundle: safari, app: "Safari", frame: left))
        let out = resolver.resolve([r], candidates: [
            cand(1, "(5) Inbox - Gmail", bundle: safari, frame: left),
            cand(2, "Apple", bundle: safari, frame: right),
        ])
        #expect(out[r.tabID] == .bound(win(1)))
    }

    @Test func browserTitleCompletelyChangedFallsBackToAmbiguous() {
        // The page navigated; only frame + subrole match (3 < 4).
        let r = request(ref("Inbox - Gmail", bundle: safari, app: "Safari", frame: left))
        let out = resolver.resolve([r], candidates: [
            cand(1, "Weather", bundle: safari, frame: left),
            cand(2, "News", bundle: safari, frame: right),
        ])
        #expect(out[r.tabID] == .ambiguous([win(1), win(2)]))
    }

    @Test func twoTabsCompetingForOneWindowNeitherGuesses() {
        // Both tabs describe the same window identically. Giving it to either would be a guess.
        let a = request(ref("Notes.txt", frame: left))
        let b = request(ref("Notes.txt", frame: left))
        let out = resolver.resolve([a, b], candidates: [cand(1, "Notes.txt", frame: left)])
        #expect(out[a.tabID] == .ambiguous([win(1)]))
        #expect(out[b.tabID] == .ambiguous([win(1)]))
    }

    @Test func twoTabsCompetingStrongerClaimWins() {
        // Tab a matches exactly (7); tab b only by normalized title (5). a wins; b has nothing left.
        let a = request(ref("Notes.txt", frame: left))
        let b = request(ref("Notes.txt — Edited", frame: left))
        let out = resolver.resolve([b, a], candidates: [cand(1, "Notes.txt", frame: left)])
        #expect(out[a.tabID] == .bound(win(1)))
        #expect(out[b.tabID] == .notFound)
    }

    @Test func greedyAssignmentFreesRunnerUp() {
        // Alone, tab a is torn: w1 = 4+2 = 6, w2 = 4+1 (index) = 5 → lead 1 → ambiguous.
        // Tab b claims w2 strongly (4+2+1+1 = 8) first; then w1 is a's only option and binds.
        let a = request(ref("Doc", frame: left, subrole: nil, index: 1))
        let b = request(ref("Doc", frame: right, index: 1))
        let candidates = [
            cand(1, "Doc", frame: left, subrole: nil, index: 0),
            cand(2, "Doc", frame: right, index: 1),
        ]
        #expect(resolver.score(a.reference, candidates[0]) == 6)
        #expect(resolver.score(a.reference, candidates[1]) == 5)
        #expect(resolver.score(b.reference, candidates[1]) == 8)
        #expect(resolver.resolve([a], candidates: candidates)[a.tabID] == .ambiguous([win(1), win(2)]))

        let out = resolver.resolve([a, b], candidates: candidates)
        #expect(out[b.tabID] == .bound(win(2)))
        #expect(out[a.tabID] == .bound(win(1)))
    }

    @Test func neverTwoTabsOnOneWindow() {
        // Many tabs, few windows: every bound window is unique.
        let requests = (0..<6).map { i in request(ref("Doc \(i % 3)", frame: i < 3 ? left : right, index: i)) }
        let candidates = (0..<4).map { i in cand(UInt64(i), "Doc \(i % 3)", frame: i < 2 ? left : right, index: i) }
        let out = resolver.resolve(requests, candidates: candidates)
        #expect(out.count == requests.count)
        let bound = out.values.compactMap { if case .bound(let id) = $0 { id } else { nil } }
        #expect(Set(bound).count == bound.count)
    }

    @Test func multipleAppsResolveIndependently() {
        let t = request(ref("Notes.txt", frame: left))
        let s = request(ref("Apple", bundle: safari, app: "Safari", frame: left))
        let out = resolver.resolve([t, s], candidates: [
            cand(1, "Apple", bundle: safari, frame: left),
            cand(2, "Notes.txt", frame: left),
        ])
        #expect(out[t.tabID] == .bound(win(2)))
        #expect(out[s.tabID] == .bound(win(1)))
    }

    @Test func ambiguousListIsOrderedByScore() {
        let r = request(ref("Doc", frame: left, subrole: nil))
        let out = resolver.resolve([r], candidates: [
            cand(1, "Other", frame: right, subrole: nil),   // 0
            cand(2, "Doc — Edited", subrole: nil),         // 2
            cand(3, "Something", frame: left, subrole: nil), // 2
        ])
        #expect(out[r.tabID] == .ambiguous([win(2), win(3), win(1)]))
    }

    @Test func resultIsDeterministic() {
        let a = request(ref("Untitled"))
        let b = request(ref("Untitled"))
        let cands = [cand(1, "Untitled"), cand(2, "Untitled"), cand(3, "Other")]
        let first = resolver.resolve([a, b], candidates: cands)
        for _ in 0..<20 {
            #expect(resolver.resolve([a, b], candidates: cands) == first)
        }
    }

    @Test func candidateFromDescriptor() {
        let d = WindowDescriptor(id: win(9), bundleIdentifier: textEdit, appName: "TextEdit", title: "T", frame: left)
        let c = WindowCandidate(d, index: 3)
        #expect(c == WindowCandidate(id: win(9), bundleIdentifier: textEdit, title: "T", frame: left, subrole: "AXStandardWindow", index: 3))
        let noBundle = WindowDescriptor(id: win(9), bundleIdentifier: nil, appName: "?", title: "T", frame: left)
        #expect(WindowCandidate(noBundle) == nil)
    }

    @Test func requestFromTab() {
        let tab = GroupTab(reference: ref("x"))
        #expect(ResolutionRequest(tab) == ResolutionRequest(tabID: tab.id, reference: tab.reference))
    }
}
