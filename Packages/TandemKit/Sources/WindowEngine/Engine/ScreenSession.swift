import CoreGraphics

/// Login-session state that changes what AX reports.
///
/// Measured 2026-12-01 (macOS 15.7, VS Code host trusted): while the screen is **locked**,
/// `AXWindows` of every app returns placeholder elements whose role reads as
/// `AXApplication` (no title, frame, subrole or CGWindowID), and Finder returns only the
/// Desktop scroll area. Treating that as "every window closed" would dissolve every group, so
/// reconciliation is skipped while locked and re-run on unlock.
public enum ScreenSession {
    /// Distributed notification posted when the user unlocks the screen.
    public static let unlockedNotification = "com.apple.screenIsUnlocked"

    /// `CGSSessionScreenIsLocked` from the current session dictionary. CoreGraphics only;
    /// safe off the main thread.
    public static var isLocked: Bool {
        guard let info = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return (info["CGSSessionScreenIsLocked"] as? Bool) ?? ((info["CGSSessionScreenIsLocked"] as? Int) ?? 0 != 0)
    }
}
