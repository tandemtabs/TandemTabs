import AppKit

/// The menu bar glyph (Settings → Menu bar icon). Template images, so macOS tints them for light,
/// dark and highlighted menu bars.
enum StatusIcon {
    enum Style: String, CaseIterable {
        /// A light outline of the app icon: tab strip over a window.
        case tabs
        /// The original SF Symbol.
        case classic
    }

    static let styleKey = "TTMenuBarIconStyle"

    static var style: Style {
        get { UserDefaults.standard.string(forKey: styleKey).flatMap(Style.init(rawValue:)) ?? .tabs }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: styleKey) }
    }

    static func make(_ style: Style = style) -> NSImage {
        switch style {
        case .classic:
            let image = NSImage(systemSymbolName: "rectangle.stack", accessibilityDescription: "TandemTabs") ?? NSImage()
            image.isTemplate = true
            return image
        case .tabs:
            return tabs()
        }
    }

    /// The app icon as a template (owner's pick, "Solid"): filled window with cut-out content
    /// lines, the selected tab joined on top, side tabs at 45 %. 22 × 17 pt, the size of the
    /// system's own menu bar icons.
    private static func tabs() -> NSImage {
        let image = NSImage(size: NSSize(width: 22, height: 17), flipped: false) { _ in
            let window = NSRect(x: 1.5, y: 1, width: 19, height: 10.5)
            let tabW: CGFloat = 5.7, gap: CGFloat = 0.95
            NSColor.black.withAlphaComponent(0.45).setFill()
            tabPath(NSRect(x: window.minX, y: window.maxY + 0.9, width: tabW, height: 3.6), radius: 1.4).fill()
            tabPath(NSRect(x: window.minX + 2 * (tabW + gap), y: window.maxY + 0.9, width: tabW, height: 3.6), radius: 1.4).fill()
            NSColor.black.setFill()
            tabPath(NSRect(x: window.minX + tabW + gap, y: window.maxY - 1, width: tabW, height: 6.4), radius: 1.6).fill()
            NSBezierPath(roundedRect: window, xRadius: 2.6, yRadius: 2.6).fill()
            NSGraphicsContext.current?.compositingOperation = .clear
            NSBezierPath(roundedRect: NSRect(x: 4.2, y: 7, width: 9, height: 1.5), xRadius: 0.75, yRadius: 0.75).fill()
            NSBezierPath(roundedRect: NSRect(x: 4.2, y: 4, width: 12.5, height: 1.5), xRadius: 0.75, yRadius: 0.75).fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "TandemTabs"
        return image
    }

    /// A tab: rounded top corners, flat bottom.
    private static func tabPath(_ r: NSRect, radius: CGFloat) -> NSBezierPath {
        let p = NSBezierPath()
        p.move(to: NSPoint(x: r.minX, y: r.minY))
        p.line(to: NSPoint(x: r.minX, y: r.maxY - radius))
        p.appendArc(withCenter: NSPoint(x: r.minX + radius, y: r.maxY - radius), radius: radius, startAngle: 180, endAngle: 90, clockwise: true)
        p.line(to: NSPoint(x: r.maxX - radius, y: r.maxY))
        p.appendArc(withCenter: NSPoint(x: r.maxX - radius, y: r.maxY - radius), radius: radius, startAngle: 90, endAngle: 0, clockwise: true)
        p.line(to: NSPoint(x: r.maxX, y: r.minY))
        p.close()
        return p
    }
}
