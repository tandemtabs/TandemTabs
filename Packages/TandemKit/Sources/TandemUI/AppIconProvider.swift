import AppKit
import UniformTypeIdentifiers

/// Looks up and caches app icons by bundle identifier.
@MainActor
public final class AppIconProvider {
    public static let shared = AppIconProvider()

    private var cache: [String: NSImage] = [:]
    private let lookup: @MainActor (String) -> NSImage?

    /// `lookup` returns nil when no icon is available; the generic application icon is used instead.
    public init(lookup: @escaping @MainActor (String) -> NSImage? = AppIconProvider.workspaceIcon) {
        self.lookup = lookup
    }

    public func icon(forBundleIdentifier bundleIdentifier: String?) -> NSImage {
        guard let bundleIdentifier, !bundleIdentifier.isEmpty else { return Self.fallbackIcon }
        if let cached = cache[bundleIdentifier] { return cached }
        let icon = lookup(bundleIdentifier) ?? Self.fallbackIcon
        cache[bundleIdentifier] = icon
        return icon
    }

    public static var fallbackIcon: NSImage {
        NSWorkspace.shared.icon(for: .application)
    }

    public static func workspaceIcon(forBundleIdentifier bundleIdentifier: String) -> NSImage? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) else {
            return nil
        }
        return NSWorkspace.shared.icon(forFile: url.path)
    }
}
