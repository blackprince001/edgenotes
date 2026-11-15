// Draws the EdgeNotes app icon: three note cards docked against the edge of a tile,
// the same way the deck sits on the screen. Writes a 1024 px PNG.
//
//   swift scripts/make-icon.swift icon.png
//   mkdir AppIcon.iconset
//   for p in 16 32 128 256 512; do
//     sips -z $p $p icon.png --out AppIcon.iconset/icon_${p}x${p}.png
//     sips -z $((p*2)) $((p*2)) icon.png --out AppIcon.iconset/icon_${p}x${p}@2x.png
//   done
//   iconutil -c icns AppIcon.iconset -o Resources/AppIcon.icns
import AppKit

let size: CGFloat = 1024
let out = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "AppIcon.png")

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: r, green: g, blue: b, alpha: a)
}

// Draw into an exact 1024 x 1024 pixel bitmap, whatever the screen scale.
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext

// Tile: Apple's icon grid puts an 824 pt rounded square inside the 1024 canvas.
let tile = NSRect(x: 100, y: 100, width: 824, height: 824)
let tilePath = NSBezierPath(roundedRect: tile, xRadius: 185, yRadius: 185)
ctx.saveGState()
let tileShadow = NSShadow()
tileShadow.shadowColor = color(0, 0, 0, 0.28)
tileShadow.shadowBlurRadius = 28
tileShadow.shadowOffset = NSSize(width: 0, height: -12)
tileShadow.set()
color(0.36, 0.40, 0.78).setFill()
tilePath.fill()
ctx.restoreGState()

ctx.saveGState()
tilePath.addClip()
NSGradient(colors: [color(0.45, 0.50, 0.88), color(0.30, 0.33, 0.70)])!.draw(in: tile, angle: -90)

// Cards hang off the tile's right edge, overlapping like shingles.
let cards: [(NSColor, CGFloat)] = [
    (color(0.71, 0.83, 0.98), 790), // blue
    (color(0.71, 0.90, 0.82), 640), // green
    (color(0.98, 0.85, 0.48), 490), // yellow, front
]
for (index, (fill, top)) in cards.enumerated() {
    let height: CGFloat = index == 2 ? 300 : 250
    let x = tile.maxX - 330 - CGFloat(index) * 26
    let rect = NSRect(x: x, y: top - height, width: 420, height: height)

    ctx.saveGState()
    ctx.translateBy(x: rect.maxX, y: rect.midY)
    ctx.rotate(by: 2.0 * .pi / 180)
    ctx.translateBy(x: -rect.maxX, y: -rect.midY)

    let card = NSBezierPath(roundedRect: rect, xRadius: 56, yRadius: 56)
    let shadow = NSShadow()
    shadow.shadowColor = color(0, 0, 0, 0.30)
    shadow.shadowBlurRadius = 30
    shadow.shadowOffset = NSSize(width: -8, height: -10)
    ctx.saveGState()
    shadow.set()
    fill.setFill()
    card.fill()
    ctx.restoreGState()

    // Spine label, drawn as two soft bars, then the dashed rule beside it.
    color(0, 0, 0, 0.22).setFill()
    NSBezierPath(roundedRect: NSRect(x: rect.minX + 46, y: rect.maxY - 175, width: 22, height: 120),
                 xRadius: 11, yRadius: 11).fill()
    let rule = NSBezierPath()
    rule.move(to: NSPoint(x: rect.minX + 104, y: rect.maxY - 18))
    rule.line(to: NSPoint(x: rect.minX + 104, y: rect.minY + 18))
    rule.lineWidth = 6
    rule.setLineDash([18, 16], count: 2, phase: 0)
    rule.lineCapStyle = .round
    color(0, 0, 0, 0.20).setStroke()
    rule.stroke()

    // A few handwritten-looking lines on the front card.
    if index == 2 {
        color(0, 0, 0, 0.35).setStroke()
        for (i, width) in [150.0, 190.0, 120.0].enumerated() {
            let y = rect.maxY - 80 - CGFloat(i) * 62
            let line = NSBezierPath()
            line.move(to: NSPoint(x: rect.minX + 150, y: y))
            line.curve(to: NSPoint(x: rect.minX + 150 + width, y: y + 4),
                       controlPoint1: NSPoint(x: rect.minX + 150 + width * 0.3, y: y + 10),
                       controlPoint2: NSPoint(x: rect.minX + 150 + width * 0.7, y: y - 8))
            line.lineWidth = 14
            line.lineCapStyle = .round
            line.stroke()
        }
    }
    ctx.restoreGState()
}
ctx.restoreGState()
NSGraphicsContext.restoreGraphicsState()

try! rep.representation(using: .png, properties: [:])!.write(to: out)
print("Wrote \(out.path)")
