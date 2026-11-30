import ApplicationServices

/// Accessibility (TCC) trust for the current process.
///
/// Note: when run from a terminal, macOS attributes the grant to the *responsible*
/// process (Terminal, iTerm, VS Code…), not to the command-line binary.
public enum AccessibilityPermission {
    /// `kAXTrustedCheckOptionPrompt` is imported as a mutable global, which Swift 6
    /// rejects as not concurrency-safe, so use its documented literal value.
    static let promptOptionKey = "AXTrustedCheckOptionPrompt"

    public static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Checks trust and, when `prompt` is true and the process is untrusted, asks the
    /// system to show its "grant Accessibility" dialog. Returns the current state;
    /// a grant made in System Settings only takes effect after this returns.
    @discardableResult
    public static func request(prompt: Bool = true) -> Bool {
        let options = [promptOptionKey: prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }
}
