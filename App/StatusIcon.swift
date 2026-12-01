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

    /// Thin strokes, matching the weight of SF Symbols in the menu bar.
    private static func tabs() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 16), flipped: false) { _ in
            NSColor.black.set()
            let line: CGFloat = 1.1
            let window = NSBezierPath(roundedRect: NSRect(x: 2, y: 2, width: 14, height: 8), xRadius: 2, yRadius: 2)
            window.lineWidth = line
            window.stroke()
            // Tabs: side tabs as thin outlines, the selected middle tab as a small solid cap.
            let tabW: CGFloat = 4, gap: CGFloat = 1
            for i in 0..<3 {
                let x = 2 + CGFloat(i) * (tabW + gap)
                if i == 1 {
                    NSBezierPath(roundedRect: NSRect(x: x, y: 9.5, width: tabW, height: 4.5), xRadius: 1, yRadius: 1).fill()
                } else {
                    let tab = NSBezierPath(roundedRect: NSRect(x: x + 0.5, y: 10.5, width: tabW - 1, height: 2.7), xRadius: 0.9, yRadius: 0.9)
                    tab.lineWidth = line
                    tab.stroke()
                }
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "TandemTabs"
        return image
    }
}
