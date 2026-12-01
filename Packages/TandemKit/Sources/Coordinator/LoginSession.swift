import CoreGraphics
import Darwin

/// Identifies the current login session for window-number hints (ADR-0011). Window numbers are
/// only meaningful within one window-server session, which ends at logout or reboot.
public enum LoginSession {
    public static func current() -> String? {
        guard let info = CGSessionCopyCurrentDictionary() as? [String: Any] else { return nil }
        if let uuid = info["CGSSessionUniqueSessionUUID"] as? String, !uuid.isEmpty { return uuid }
        var boot = timeval()
        var size = MemoryLayout<timeval>.size
        guard sysctlbyname("kern.boottime", &boot, &size, nil, 0) == 0,
              let audit = info["kCGSSessionAuditIDKey"] as? Int else { return nil }
        return "\(boot.tv_sec)-\(audit)"
    }
}
