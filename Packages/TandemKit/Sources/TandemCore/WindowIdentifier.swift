import CoreGraphics
import Darwin

/// Runtime identity of a live OS window, assigned by the window engine.
///
/// Valid only for the current TandemTabs session. Never persist it; use
/// `WindowReference` for persisted intent.
public struct WindowIdentifier: Hashable, Sendable, CustomStringConvertible {
    public let pid: pid_t
    /// Monotonic per session and never reused.
    public let token: UInt64
    /// Present only when the PrivateBridge is enabled (ADR-0002).
    public let cgWindowID: CGWindowID?

    public init(pid: pid_t, token: UInt64, cgWindowID: CGWindowID? = nil) {
        self.pid = pid
        self.token = token
        self.cgWindowID = cgWindowID
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.pid == rhs.pid && lhs.token == rhs.token
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(pid)
        hasher.combine(token)
    }

    public var description: String {
        "win(\(pid)#\(token)\(cgWindowID.map { " cg:\($0)" } ?? ""))"
    }
}
