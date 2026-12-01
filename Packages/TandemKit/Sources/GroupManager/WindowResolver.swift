import CoreGraphics
import Foundation
import TandemCore

/// A live window offered to the resolver. Built by the coordinator from a
/// `WindowDescriptor`; carries no AX types.
public struct WindowCandidate: Sendable, Equatable {
    public var id: WindowIdentifier
    public var bundleIdentifier: String
    public var title: String
    /// Global, top-left origin.
    public var frame: CGRect
    public var subrole: String?
    /// The window's index in its app's window list.
    public var index: Int?

    public init(
        id: WindowIdentifier,
        bundleIdentifier: String,
        title: String,
        frame: CGRect,
        subrole: String? = "AXStandardWindow",
        index: Int? = nil
    ) {
        self.id = id
        self.bundleIdentifier = bundleIdentifier
        self.title = title
        self.frame = frame
        self.subrole = subrole
        self.index = index
    }

    /// Builds a candidate from a descriptor. Returns nil when the window has no bundle ID
    /// (it can never match a persisted reference).
    public init?(_ descriptor: WindowDescriptor, index: Int? = nil) {
        guard let bundleIdentifier = descriptor.bundleIdentifier else { return nil }
        self.init(
            id: descriptor.id,
            bundleIdentifier: bundleIdentifier,
            title: descriptor.title,
            frame: descriptor.frame,
            subrole: descriptor.subrole,
            index: index
        )
    }
}

/// One tab to resolve.
public struct ResolutionRequest: Sendable, Equatable {
    public var tabID: GroupTab.ID
    public var reference: WindowReference

    public init(tabID: GroupTab.ID, reference: WindowReference) {
        self.tabID = tabID
        self.reference = reference
    }

    public init(_ tab: GroupTab) {
        self.init(tabID: tab.id, reference: tab.reference)
    }
}

public enum ResolutionOutcome: Sendable, Equatable {
    /// Confidently matched to exactly this window.
    case bound(WindowIdentifier)
    /// Candidates exist but none is a confident match. Ordered best score first.
    /// The user picks from this list. Never guess silently.
    case ambiguous([WindowIdentifier])
    /// No unclaimed window of the same app exists.
    case notFound

    /// The runtime binding state the coordinator should record.
    public var bindingState: BindingState {
        switch self {
        case .bound(let id): .bound(id)
        case .ambiguous(let ids): .ambiguous(ids)
        case .notFound: .disconnected
        }
    }
}

/// Re-resolution of persisted tabs to live windows (PROJECT_PLAN §5.4).
///
/// Scoring per (tab, candidate) of the same bundle ID:
/// - exact title +4, otherwise normalized title +2 (they do not stack)
/// - candidate frame covers ≥ 80% of `lastKnownFrame` +2
/// - same subrole +1
/// - same `windowIndexHint` +1
/// - same window number in the same login session (ADR-0011) +8: identical windows (same app,
///   title and frame, e.g. two Terminal windows) are told apart when only TandemTabs restarted
///
/// A tab binds to its best window when that score is ≥ 4 and leads its
/// runner-up by ≥ 2. Assignment is global and greedy: the highest-scoring
/// eligible pair is bound first, the window is removed from the pool, and
/// every remaining tab is re-evaluated, so two tabs never claim the same window.
/// A window that another unresolved tab scores at least as high on is
/// *contested* and is not handed to either tab. Ties are broken by request
/// order then candidate order, so results are deterministic.
public struct WindowResolver: Sendable {
    public static let exactTitlePoints = 4
    public static let normalizedTitlePoints = 2
    public static let framePoints = 2
    public static let subrolePoints = 1
    public static let indexPoints = 1
    public static let sessionWindowPoints = 8

    public var minimumScore: Int
    public var minimumLead: Int
    public var minimumOverlap: Double
    /// The current login session (ADR-0011); hints from other sessions score nothing.
    public var currentSession: String?

    public init(minimumScore: Int = 4, minimumLead: Int = 2, minimumOverlap: Double = 0.8, currentSession: String? = nil) {
        self.minimumScore = minimumScore
        self.minimumLead = minimumLead
        self.minimumOverlap = minimumOverlap
        self.currentSession = currentSession
    }

    // MARK: Scoring

    public func score(_ reference: WindowReference, _ candidate: WindowCandidate) -> Int {
        guard reference.bundleIdentifier == candidate.bundleIdentifier else { return 0 }
        var score = 0
        if reference.lastKnownTitle == candidate.title {
            score += Self.exactTitlePoints
        } else if titlesMatchNormalized(reference, candidate) {
            score += Self.normalizedTitlePoints
        }
        if let last = reference.lastKnownFrame,
           Self.overlapFraction(of: last, coveredBy: candidate.frame) >= minimumOverlap {
            score += Self.framePoints
        }
        if let subrole = reference.subrole, subrole == candidate.subrole {
            score += Self.subrolePoints
        }
        if let hint = reference.windowIndexHint, hint == candidate.index {
            score += Self.indexPoints
        }
        if let hint = reference.sessionWindowHint, let session = currentSession, hint.session == session,
           let number = candidate.id.cgWindowID, number == hint.windowNumber {
            score += Self.sessionWindowPoints
        }
        return score
    }

    func titlesMatchNormalized(_ reference: WindowReference, _ candidate: WindowCandidate) -> Bool {
        let a = TitleNormalizer.normalize(reference.lastKnownTitle, appName: reference.appDisplayName)
        let b = TitleNormalizer.normalize(candidate.title, appName: reference.appDisplayName)
        return !a.isEmpty && a == b
    }

    /// Fraction of `reference`'s area that `other` covers (0 when `reference` has no area).
    public static func overlapFraction(of reference: CGRect, coveredBy other: CGRect) -> Double {
        let refArea = reference.width * reference.height
        guard refArea > 0, !reference.isNull, !other.isNull else { return 0 }
        let inter = reference.intersection(other)
        guard !inter.isNull else { return 0 }
        return Double(inter.width * inter.height / refArea)
    }

    // MARK: Resolution

    /// Resolves every request against the live candidates.
    ///
    /// - Parameters:
    ///   - requests: the unbound tabs, in a stable order (used for tie-breaking).
    ///   - candidates: live windows, in a stable order (used for tie-breaking).
    ///   - alreadyBound: windows already bound to other tabs; never offered.
    /// - Returns: an outcome for every request.
    public func resolve(
        _ requests: [ResolutionRequest],
        candidates: [WindowCandidate],
        excluding alreadyBound: Set<WindowIdentifier> = []
    ) -> [GroupTab.ID: ResolutionOutcome] {
        // Deduplicate candidates by window ID, keeping the first occurrence.
        var seen = alreadyBound
        let pool = candidates.filter { seen.insert($0.id).inserted }

        // scores[r][c] for same-bundle pairs only; nil = not a candidate.
        let scores: [[Int?]] = requests.map { request in
            pool.map { candidate in
                candidate.bundleIdentifier == request.reference.bundleIdentifier
                    ? score(request.reference, candidate) : nil
            }
        }

        var unresolved = Set(requests.indices)
        var claimed = Set<Int>()
        var outcomes: [GroupTab.ID: ResolutionOutcome] = [:]

        while true {
            var best: (request: Int, candidate: Int, score: Int)?
            for r in requests.indices where unresolved.contains(r) {
                let ranked = rankedCandidates(for: r, scores: scores, claimed: claimed)
                guard let top = ranked.first, top.score >= minimumScore else { continue }
                let runnerUp = ranked.dropFirst().first?.score
                if let runnerUp, top.score - runnerUp < minimumLead { continue }
                let contested = unresolved.contains { other in
                    other != r && (scores[other][top.candidate] ?? Int.min) >= top.score
                }
                if contested { continue }
                if best == nil || top.score > best!.score {
                    best = (r, top.candidate, top.score)
                }
            }
            guard let pick = best else { break }
            outcomes[requests[pick.request].tabID] = .bound(pool[pick.candidate].id)
            unresolved.remove(pick.request)
            claimed.insert(pick.candidate)
        }

        for r in requests.indices where unresolved.contains(r) {
            let ranked = rankedCandidates(for: r, scores: scores, claimed: claimed)
            outcomes[requests[r].tabID] = ranked.isEmpty
                ? .notFound
                : .ambiguous(ranked.map { pool[$0.candidate].id })
        }
        return outcomes
    }

    /// Unclaimed same-bundle candidates for a request, best score first, then candidate order.
    private func rankedCandidates(
        for request: Int,
        scores: [[Int?]],
        claimed: Set<Int>
    ) -> [(candidate: Int, score: Int)] {
        scores[request].enumerated()
            .compactMap { c, s in
                guard let s, !claimed.contains(c) else { return nil }
                return (c, s)
            }
            .sorted { $0.score != $1.score ? $0.score > $1.score : $0.candidate < $1.candidate }
    }
}
