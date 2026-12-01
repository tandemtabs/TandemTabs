import AppKit

/// The menu bar glyph: the app icon's tab strip over a window, drawn as a template image so
/// macOS tints it for light, dark and highlighted menu bars.
enum StatusIcon {
    static func make() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 16), flipped: false) { _ in
            NSColor.black.set()
            // Window body (outlined), 16 × 9 pt.
            let window = NSBezierPath(roundedRect: NSRect(x: 1.5, y: 1.5, width: 15, height: 8.5), xRadius: 2.2, yRadius: 2.2)
            window.lineWidth = 1.5
            window.stroke()
            // Three tabs: the middle one selected (filled, joined to the window), the others lighter.
            let tabW: CGFloat = 4.4, gap: CGFloat = 0.9, top: CGFloat = 14.5
            for i in 0..<3 {
                let x = 1.5 + CGFloat(i) * (tabW + gap)
                let selected = i == 1
                let rect = NSRect(x: x, y: selected ? 9.5 : 11, width: tabW, height: top - (selected ? 9.5 : 11))
                let tab = NSBezierPath(roundedRect: rect, xRadius: 1.2, yRadius: 1.2)
                if selected {
                    tab.fill()
                } else {
                    NSColor.black.withAlphaComponent(0.45).setFill()
                    tab.fill()
                    NSColor.black.setFill()
                }
            }
            // Two content lines.
            NSBezierPath(roundedRect: NSRect(x: 4, y: 6, width: 8, height: 1.4), xRadius: 0.7, yRadius: 0.7).fill()
            NSBezierPath(roundedRect: NSRect(x: 4, y: 3.5, width: 10, height: 1.4), xRadius: 0.7, yRadius: 0.7).fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "TandemTabs"
        return image
    }
}
