import AppKit

// Brand: bold wordmark in orange.
let orange = NSColor(srgbRed: 1.0, green: 0.42, blue: 0.0, alpha: 1)      // #FF6B00
let ink = NSColor(srgbRed: 0.07, green: 0.07, blue: 0.08, alpha: 1)       // #121214
let outDir = CommandLine.arguments[1]

func font(_ size: CGFloat) -> NSFont {
    NSFont(name: "AvenirNext-Heavy", size: size) ?? .systemFont(ofSize: size, weight: .black)
}

func render(_ name: String, size: NSSize, background: NSColor?, corner: CGFloat = 0,
            draw: (NSRect) -> Void) {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let rect = NSRect(origin: .zero, size: size)
    if let background {
        background.setFill()
        NSBezierPath(roundedRect: rect, xRadius: corner, yRadius: corner).fill()
    }
    draw(rect)
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(outDir)/\(name).png"))
}

func drawLine(_ text: String, color: NSColor, size: CGFloat, centerX: CGFloat, baselineY: CGFloat, kern: CGFloat = -0.02) {
    let attrs: [NSAttributedString.Key: Any] = [.font: font(size), .foregroundColor: color, .kern: size * kern]
    let s = NSAttributedString(string: text, attributes: attrs)
    let w = s.size().width
    s.draw(at: NSPoint(x: centerX - w / 2, y: baselineY))
}

/// Two-line stacked mark: "Tandem" over "Tabs" with an orange tab underline.
func stacked(_ rect: NSRect, textColor: NSColor) {
    let s = rect.width
    drawLine("Tandem", color: textColor, size: s * 0.215, centerX: rect.midX, baselineY: s * 0.50)
    drawLine("Tabs", color: textColor, size: s * 0.215, centerX: rect.midX, baselineY: s * 0.25)
    // Two small "tabs" accent under the text.
    let barH = s * 0.035, gap = s * 0.025, barW = s * 0.17
    let y = s * 0.19
    let x0 = rect.midX - barW - gap / 2
    textColor.setFill()
    NSBezierPath(roundedRect: NSRect(x: x0, y: y, width: barW, height: barH), xRadius: barH / 2, yRadius: barH / 2).fill()
    textColor.withAlphaComponent(0.45).setFill()
    NSBezierPath(roundedRect: NSRect(x: x0 + barW + gap, y: y, width: barW, height: barH), xRadius: barH / 2, yRadius: barH / 2).fill()
}

// 1) Org avatar: orange text on near-black (reads well in GitHub's light & dark themes).
render("avatar-dark", size: NSSize(width: 1024, height: 1024), background: ink) { stacked($0, textColor: orange) }
// 2) Alternative avatar: orange text on white.
render("avatar-light", size: NSSize(width: 1024, height: 1024), background: .white) { stacked($0, textColor: orange) }
// 3) Wide wordmark, transparent background (README / website).
render("wordmark", size: NSSize(width: 1960, height: 360), background: nil) { r in
    let s = NSAttributedString(string: "TandemTabs",
                               attributes: [.font: font(300), .foregroundColor: orange, .kern: -6.0])
    let b = s.boundingRect(with: r.size, options: [.usesLineFragmentOrigin, .usesFontLeading])
    s.draw(at: NSPoint(x: r.midX - b.width / 2, y: r.midY - b.height / 2))
}
