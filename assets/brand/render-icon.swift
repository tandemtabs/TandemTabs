import AppKit

// App icon options on the macOS grid: 1024 canvas, 824 body, ~185 corner, soft shadow.
// Usage: swift render-icon.swift <outDir> [option]   (option: a, b, c; default all + sheet)
let orange = NSColor(srgbRed: 1.0, green: 0.42, blue: 0.0, alpha: 1)       // #FF6B00
let orangeLight = NSColor(srgbRed: 1.0, green: 0.56, blue: 0.16, alpha: 1)
let orangeDeep = NSColor(srgbRed: 0.93, green: 0.33, blue: 0.0, alpha: 1)
let ink = NSColor(srgbRed: 0.07, green: 0.07, blue: 0.08, alpha: 1)        // #121214
let inkLight = NSColor(srgbRed: 0.17, green: 0.17, blue: 0.19, alpha: 1)
let out = CommandLine.arguments[1]
let only = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : nil

func font(_ size: CGFloat) -> NSFont { NSFont(name: "AvenirNext-Heavy", size: size) ?? .systemFont(ofSize: size, weight: .black) }

let canvas: CGFloat = 1024
let body = NSRect(x: 100, y: 100, width: 824, height: 824)
let corner: CGFloat = 185

func bitmap(_ size: Int) -> NSBitmapImageRep {
    NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
                     hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
}

func squircle(top: NSColor, bottom: NSColor) {
    let path = NSBezierPath(roundedRect: body, xRadius: corner, yRadius: corner)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
    shadow.shadowOffset = NSSize(width: 0, height: -12)
    shadow.shadowBlurRadius = 28
    shadow.set()
    bottom.setFill()
    path.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: top, ending: bottom)!.draw(in: path, angle: -90)
}

/// A browser-style tab: flat bottom, rounded top corners.
func tab(_ rect: NSRect, radius: CGFloat) -> NSBezierPath {
    let p = NSBezierPath()
    p.move(to: NSPoint(x: rect.minX, y: rect.minY))
    p.line(to: NSPoint(x: rect.minX, y: rect.maxY - radius))
    p.appendArc(withCenter: NSPoint(x: rect.minX + radius, y: rect.maxY - radius), radius: radius, startAngle: 180, endAngle: 90, clockwise: true)
    p.line(to: NSPoint(x: rect.maxX - radius, y: rect.maxY))
    p.appendArc(withCenter: NSPoint(x: rect.maxX - radius, y: rect.maxY - radius), radius: radius, startAngle: 90, endAngle: 0, clockwise: true)
    p.line(to: NSPoint(x: rect.maxX, y: rect.minY))
    p.close()
    return p
}

// A: white "TT" monogram on orange.
func drawA() {
    squircle(top: orangeLight, bottom: orangeDeep)
    let text = NSAttributedString(string: "TT", attributes: [.font: font(470), .foregroundColor: NSColor.white, .kern: -18])
    let bounds = text.boundingRect(with: .zero, options: [.usesLineFragmentOrigin, .usesFontLeading])
    let glyph = NSRect(x: 0, y: 0, width: bounds.width, height: bounds.height)
    text.draw(at: NSPoint(x: body.midX - glyph.width / 2 - 6, y: body.midY - glyph.height / 2 + 10))
}

/// Three tabs over a window; the middle one is selected and joins the window.
func tabStrip(window: NSRect, selected: NSColor, other: NSColor, joined: Bool) {
    let gap: CGFloat = 16, count: CGFloat = 3
    let tabW = (window.width - gap * (count - 1)) / count
    let tabH: CGFloat = 92
    for i in 0..<3 {
        let x = window.minX + CGFloat(i) * (tabW + gap)
        let isSelected = i == 1
        (isSelected ? selected : other).setFill()
        let h = isSelected ? tabH + 6 : tabH - 10
        let y = joined && isSelected ? window.maxY - 20 : window.maxY + 14
        tab(NSRect(x: x, y: y, width: tabW, height: h + (joined && isSelected ? 34 : 0)), radius: 28).fill()
    }
}

// B: orange body, white tab strip (three tabs, middle selected) over a white window.
func drawB() {
    squircle(top: orangeLight, bottom: orangeDeep)
    let window = NSRect(x: 212, y: 232, width: 600, height: 380)
    tabStrip(window: window, selected: .white, other: NSColor.white.withAlphaComponent(0.5), joined: true)
    NSColor.white.setFill()
    NSBezierPath(roundedRect: window, xRadius: 46, yRadius: 46).fill()
    orange.withAlphaComponent(0.9).setFill()
    for (i, w) in [CGFloat(380), 470, 300].enumerated() {
        NSBezierPath(roundedRect: NSRect(x: window.minX + 60, y: window.maxY - 120 - CGFloat(i) * 76, width: w, height: 34), xRadius: 17, yRadius: 17).fill()
    }
}

// C: dark body, orange tab strip over an orange window (pairs with the orange wordmark).
func drawC() {
    squircle(top: inkLight, bottom: ink)
    let window = NSRect(x: 212, y: 232, width: 600, height: 380)
    tabStrip(window: window, selected: orange, other: orange.withAlphaComponent(0.4), joined: true)
    NSGradient(starting: orangeLight, ending: orangeDeep)!.draw(in: NSBezierPath(roundedRect: window, xRadius: 46, yRadius: 46), angle: -90)
    NSColor.white.withAlphaComponent(0.92).setFill()
    for (i, w) in [CGFloat(380), 470, 300].enumerated() {
        NSBezierPath(roundedRect: NSRect(x: window.minX + 60, y: window.maxY - 120 - CGFloat(i) * 76, width: w, height: 34), xRadius: 17, yRadius: 17).fill()
    }
}

let options: [(String, () -> Void)] = [("a", drawA), ("b", drawB), ("c", drawC)]

func render(_ draw: () -> Void, pixels: Int) -> NSBitmapImageRep {
    let rep = bitmap(pixels)
    // One pixel per point (72 dpi): the scale below maps the 1024 canvas onto `pixels` exactly
    // once. (Setting the size to the canvas as well scaled every smaller size twice.)
    rep.size = NSSize(width: pixels, height: pixels)
    NSGraphicsContext.saveGraphicsState()
    let context = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = context
    context.imageInterpolation = .high
    context.cgContext.scaleBy(x: CGFloat(pixels) / canvas, y: CGFloat(pixels) / canvas)
    draw()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

func write(_ rep: NSBitmapImageRep, _ path: String) {
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

// `appiconset <dir>`: writes option B at every macOS size, plus Contents.json.
if only == "appiconset" {
    var images: [String] = []
    for points in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let file = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
            write(render(drawB, pixels: points * scale), "\(out)/\(file)")
            images.append(#"{"filename":"\#(file)","idiom":"mac","scale":"\#(scale)x","size":"\#(points)x\#(points)"}"#)
        }
    }
    let json = #"{"images":[\#(images.joined(separator: ","))],"info":{"author":"xcode","version":1}}"#
    try! json.write(toFile: "\(out)/Contents.json", atomically: true, encoding: .utf8)
    exit(0)
}

for (name, draw) in options where only == nil || only == name {
    write(render(draw, pixels: 1024), "\(out)/icon-\(name).png")
}

if only == nil {
    // Comparison sheet: each option at 256 px and 32 px (Finder list size), on light and dark.
    let sheet = bitmap(1500)
    sheet.size = NSSize(width: 1500, height: 820)
    let sheetRep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1500, pixelsHigh: 820, bitsPerSample: 8, samplesPerPixel: 4,
                                    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: sheetRep)
    NSColor(white: 0.95, alpha: 1).setFill(); NSRect(x: 0, y: 410, width: 1500, height: 410).fill()
    NSColor(white: 0.12, alpha: 1).setFill(); NSRect(x: 0, y: 0, width: 1500, height: 410).fill()
    for (index, option) in options.enumerated() {
        let image = NSImage(size: NSSize(width: canvas, height: canvas))
        image.addRepresentation(render(option.1, pixels: 1024))
        for (row, y) in [(0, CGFloat(470)), (1, CGFloat(60))] {
            let x = CGFloat(60 + index * 480)
            image.draw(in: NSRect(x: x, y: y, width: 280, height: 280))
            image.draw(in: NSRect(x: x + 320, y: y + 120, width: 64, height: 64))
            image.draw(in: NSRect(x: x + 320, y: y + 60, width: 32, height: 32))
            let label = NSAttributedString(string: option.0.uppercased(), attributes: [
                .font: NSFont.systemFont(ofSize: 40, weight: .bold),
                .foregroundColor: row == 0 ? NSColor.black : NSColor.white])
            label.draw(at: NSPoint(x: x + 320, y: y + 210))
        }
    }
    NSGraphicsContext.restoreGraphicsState()
    write(sheetRep, "\(out)/icon-options.png")
}
