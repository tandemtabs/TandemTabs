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
        let icon = lookup(bundleIdentifier).map(Self.thumbnail) ?? Self.fallbackIcon
        cache[bundleIdentifier] = icon
        return icon
    }

    /// Icons are drawn at 16 pt. App icons carry representations up to 1024 px, so each cached
    /// icon is redrawn once into a single 32 px bitmap (16 pt @2x) and the original is dropped.
    public static let iconPointSize: CGFloat = 16

    static func thumbnail(_ image: NSImage) -> NSImage {
        let pixels = Int(iconPointSize * 2)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ), let context = NSGraphicsContext(bitmapImageRep: rep) else { return image }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        image.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
        NSGraphicsContext.restoreGraphicsState()
        rep.size = NSSize(width: iconPointSize, height: iconPointSize)
        let small = NSImage(size: rep.size)
        small.addRepresentation(rep)
        return small
    }

    public static let fallbackIcon: NSImage = thumbnail(NSWorkspace.shared.icon(for: .application))

    public static func workspaceIcon(forBundleIdentifier bundleIdentifier: String) -> NSImage? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) else {
            return nil
        }
        return NSWorkspace.shared.icon(forFile: url.path)
    }
}
