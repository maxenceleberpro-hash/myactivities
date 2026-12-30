// Dessine le fond de la fenêtre d'installation : swift scripts/fond-dmg.swift scripts/fond-dmg.tiff
// Finder écrit les noms en noir ou en blanc selon l'apparence du Mac : ce bleu moyen reste lisible dans les deux cas.
import AppKit

/// La fenêtre montre 760 × 472 points. Le fond est plus grand pour ne jamais laisser de blanc si on l'agrandit.
let window = NSSize(width: 760, height: 472)
let size = NSSize(width: 1600, height: 1000)

let center = NSPoint(x: 380, y: 418), radius = 268.0

func color(_ hex: Int, _ alpha: Double = 1) -> NSColor {
    NSColor(srgbRed: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255, alpha: alpha)
}

func white(_ alpha: Double) -> NSColor { color(0xFFFFFF, alpha) }

/// Point du cadran : l'angle part de la droite et tourne dans le sens des aiguilles d'une montre.
func point(_ radius: Double, _ angle: Double) -> NSPoint {
    NSPoint(x: center.x + radius * cos(angle * .pi / 180), y: center.y + radius * sin(angle * .pi / 180))
}

func disc(_ radius: Double) -> NSBezierPath { NSBezierPath(ovalIn: NSRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)) }

func line(_ points: [NSPoint], width: Double, _ color: NSColor) {
    let path = NSBezierPath()
    path.move(to: points[0])
    points.dropFirst().forEach { path.line(to: $0) }
    path.lineWidth = width; path.lineCapStyle = .round; path.lineJoinStyle = .round
    color.setStroke(); path.stroke()
}

func draw() {
    color(0x2F6FB5).setFill(); NSRect(origin: .zero, size: size).fill()
    NSGradient(starting: color(0x6FB0E6), ending: color(0x2F6FB5))!.draw(in: NSRect(x: 0, y: 0, width: size.width, height: window.height), angle: 90)
    white(0.07).setFill(); disc(radius + 72).fill()
    color(0x1F5A9E, 0.28).setFill(); disc(radius - 46).fill()

    // La piste, de l'app vers le dossier, s'estompe à l'arrivée.
    let track = CGMutablePath()
    track.addArc(center: center, radius: radius, startAngle: 223 * .pi / 180, endAngle: 317 * .pi / 180, clockwise: false)
    let context = NSGraphicsContext.current!.cgContext
    context.saveGState()
    context.addPath(track.copy(strokingWithWidth: 30, lineCap: .round, lineJoin: .round, miterLimit: 1)); context.clip()
    NSGradient(starting: white(0.55), ending: white(0.12))!.draw(in: NSRect(x: 184, y: 130, width: 392, height: 130), angle: 0)
    context.restoreGState()

    for index in 8...32 {
        let major = index % 5 == 0, angle = 205 + Double(index) * 3.25
        guard (233...307).contains(angle) else { continue }
        line([point(radius + 30, angle), point(radius + (major ? 48 : 40), angle)], width: major ? 3 : 2, white(major ? 0.75 : 0.35))
    }
    for angle in [262.0, 270, 278] {
        let tip = point(radius, angle + 0.9)
        line([point(radius + 9, angle - 1.1), tip, point(radius - 9, angle - 1.1)], width: 4, white(0.45 + (angle - 262) * 0.034))
    }

    let needle = NSBezierPath()
    needle.move(to: point(11, 313)); needle.line(to: point(150, 223)); needle.line(to: point(11, 133)); needle.close()
    needle.lineWidth = 6; needle.lineJoinStyle = .round
    NSColor.white.set(); needle.fill(); needle.stroke(); disc(26).fill()
    color(0x2F6FB5).setFill(); disc(10).fill()

    let style = NSMutableParagraphStyle(); style.alignment = .center; style.minimumLineHeight = 27; style.maximumLineHeight = 27
    NSAttributedString(string: "Glissez l’app\ndans Applications", attributes: [.font: NSFont.systemFont(ofSize: 22, weight: .bold), .foregroundColor: NSColor.white, .paragraphStyle: style]).draw(in: NSRect(x: 260, y: 236, width: 240, height: 60))
}

let image = NSImage(size: size)
for scale in [1, 2] {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    bitmap.size = size
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!
    // Origine en haut à gauche, comme dans Finder.
    context.cgContext.translateBy(x: 0, y: size.height); context.cgContext.scaleBy(x: 1, y: -1)
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context.cgContext, flipped: true)
    draw()
    image.addRepresentation(bitmap)
}
try image.tiffRepresentation(using: .lzw, factor: 0)!.write(to: URL(filePath: CommandLine.arguments[1]))
