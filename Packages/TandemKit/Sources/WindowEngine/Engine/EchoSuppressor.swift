import CoreGraphics

/// Recognizes `kAXMoved` / `kAXResized` notifications caused by the engine's own frame
/// changes ("echoes", PROJECT_PLAN §3.4, E8: 120/120 echoes matched).
///
/// Each engine-initiated change records the frames it expects to see (the request, and the
/// frame the app actually applied) with a deadline. A moved notification is an echo when the
/// observed origin matches an expected origin; a resized notification when the observed size
/// matches an expected size (a size → position → size change produces intermediate frames
/// whose size or origin is already the target's). Expectations are not consumed by a match,
/// because one change produces several notifications; they expire at the deadline.
/// Anything that does not match counts as a user (or other app) change.
///
/// Pure value type: the owner supplies the clock, so tests are deterministic.
public struct EchoSuppressor<Key: Hashable>: Sendable where Key: Sendable {
    public enum Kind: Sendable, Equatable { case moved, resized }

    public struct Expectation: Sendable, Equatable {
        public var frames: [CGRect]
        public var deadline: UInt64
    }

    /// Default lifetime of an expectation after the change completed (E8 latency p95 ≤ 3.2 ms;
    /// 250 ms leaves room for slow apps without swallowing a real drag for long).
    public static var defaultTTL: UInt64 { 250_000_000 }

    public private(set) var expectations: [Key: Expectation] = [:]
    public let tolerance: CGFloat

    public init(tolerance: CGFloat = FrameMath.tolerance) {
        self.tolerance = tolerance
    }

    /// Records that `frame` is expected for `key` until `now + ttl`. Adds to any live
    /// expectation for the same key (intermediate and final frames of one change).
    public mutating func expect(_ frame: CGRect, for key: Key, now: UInt64, ttl: UInt64 = defaultTTL) {
        prune(now: now)
        var entry = expectations[key] ?? Expectation(frames: [], deadline: 0)
        if !entry.frames.contains(where: { FrameMath.edgesMatch($0, frame, tolerance: 0) }) {
            entry.frames.append(frame)
        }
        entry.deadline = max(entry.deadline, now + ttl)
        expectations[key] = entry
    }

    /// True when the notification is an echo of an engine change and should be dropped.
    public mutating func isEcho(_ kind: Kind, observed: CGRect, for key: Key, now: UInt64) -> Bool {
        guard let entry = expectations[key] else { return false }
        guard now <= entry.deadline else {
            expectations[key] = nil
            return false
        }
        return entry.frames.contains { expected in
            switch kind {
            case .moved: FrameMath.originsMatch(expected.origin, observed.origin, tolerance: tolerance)
            case .resized: FrameMath.sizesMatch(expected.size, observed.size, tolerance: tolerance)
            }
        }
    }

    public mutating func forget(_ key: Key) {
        expectations[key] = nil
    }

    public mutating func prune(now: UInt64) {
        expectations = expectations.filter { $0.value.deadline >= now }
    }
}
