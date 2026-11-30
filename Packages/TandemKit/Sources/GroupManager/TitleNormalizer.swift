import Foundation

/// Normalizes window titles for the fuzzy title signal of PROJECT_PLAN §5.4.
///
/// Steps, applied until the title stops changing:
/// 1. lowercase, trim, collapse runs of whitespace to one space
/// 2. strip a leading unread counter such as "(3) "
/// 3. strip a trailing " — Edited" / " - Edited" (also "–")
/// 4. strip a trailing " — <AppName>" / " - <AppName>" (also "–")
public enum TitleNormalizer {
    static let separators = ["—", "–", "-"]

    public static func normalize(_ title: String, appName: String? = nil) -> String {
        var current = collapse(title)
        let app = appName.map(collapse).flatMap { $0.isEmpty ? nil : $0 }
        while true {
            var next = stripCounter(current)
            next = stripSuffix(next, word: "edited")
            if let app { next = stripSuffix(next, word: app) }
            next = collapse(next)
            if next == current { return current }
            current = next
        }
    }

    /// Lowercases, trims and collapses whitespace.
    static func collapse(_ s: String) -> String {
        s.lowercased()
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }

    /// Removes a leading "(N) " where N is one or more digits.
    static func stripCounter(_ s: String) -> String {
        guard s.hasPrefix("("), let close = s.firstIndex(of: ")") else { return s }
        let digits = s[s.index(after: s.startIndex)..<close]
        guard !digits.isEmpty, digits.allSatisfy(\.isASCII), digits.allSatisfy(\.isNumber) else { return s }
        let rest = s[s.index(after: close)...]
        guard rest.first == " " else { return s }
        return String(rest.dropFirst())
    }

    /// Removes a trailing " <sep> <word>" for any separator.
    static func stripSuffix(_ s: String, word: String) -> String {
        for sep in separators {
            let suffix = " \(sep) \(word)"
            if s.hasSuffix(suffix), s.count > suffix.count {
                return String(s.dropLast(suffix.count))
            }
        }
        return s
    }
}
