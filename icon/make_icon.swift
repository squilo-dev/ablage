// Draws the Ablage app icon: a warm tray holding a stack of paper cards.
// Usage: swift icon/make_icon.swift <out.iconset>
// Writes icon_16x16.png … icon_512x512@2x.png; turn it into .icns with `iconutil -c icns`.
import AppKit

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

func linear(_ context: CGContext, _ colors: [UInt32], from: CGPoint, to: CGPoint) {
    let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                              colors: colors.map { color($0) } as CFArray, locations: nil)!
    context.drawLinearGradient(gradient, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}

/// One card of the stack, drawn in a 1024 canvas. `angle` in degrees around the card centre.
func card(_ context: CGContext, center: CGPoint, size: CGSize, angle: CGFloat, fill: [UInt32], lines: UInt32?, band: UInt32?) {
    context.saveGState()
    context.translateBy(x: center.x, y: center.y)
    context.rotate(by: angle * .pi / 180)
    let rect = CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height)
    let path = CGPath(roundedRect: rect, cornerWidth: 34, cornerHeight: 34, transform: nil)

    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: color(0x5A2A12, 0.28))
    context.addPath(path)
    context.setFillColor(color(fill[0]))
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.addPath(path)
    context.clip()
    linear(context, fill, from: CGPoint(x: 0, y: rect.maxY), to: CGPoint(x: 0, y: rect.minY))
    if let band {
        context.setFillColor(color(band))
        context.fill(CGRect(x: rect.minX, y: rect.maxY - 96, width: rect.width, height: 96))
    }
    if let lines {
        context.setFillColor(color(lines))
        let top = rect.maxY - (band == nil ? 70 : 150)
        let widths: [CGFloat] = [0.78, 0.62, 0.70, 0.44]
        for (index, fraction) in widths.enumerated() {
            let y = top - CGFloat(index) * 50
            let line = CGRect(x: rect.minX + 46, y: y - 20, width: (rect.width - 92) * fraction, height: 22)
            context.addPath(CGPath(roundedRect: line, cornerWidth: 11, cornerHeight: 11, transform: nil))
            context.fillPath()
        }
    }
    context.restoreGState()
    context.restoreGState()
}

func drawIcon(_ context: CGContext) {
    // Background: rounded square (macOS icon grid, 824 of 1024 with 100 margin).
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let tilePath = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -12), blur: 24, color: color(0x000000, 0.25))
    context.addPath(tilePath)
    context.setFillColor(color(0xF6E7D3))
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.addPath(tilePath)
    context.clip()
    linear(context, [0xFFF4E4, 0xF3D9BC], from: CGPoint(x: 0, y: tile.maxY), to: CGPoint(x: 0, y: tile.minY))

    // Cards, back to front, fanned a little.
    let cardSize = CGSize(width: 440, height: 520)
    card(context, center: CGPoint(x: 452, y: 560), size: cardSize, angle: 9,
         fill: [0xE0603A, 0xC9482A], lines: nil, band: nil)
    card(context, center: CGPoint(x: 560, y: 572), size: cardSize, angle: -7,
         fill: [0xF4B33E, 0xE89A22], lines: nil, band: nil)
    card(context, center: CGPoint(x: 512, y: 548), size: cardSize, angle: 0,
         fill: [0xFFFDF8, 0xF7EFE3], lines: 0xD8C7B2, band: 0x2F8F83)

    // Tray: a deep, warm brown box whose front edge covers the lower half of the cards.
    let tray = CGRect(x: 196, y: 196, width: 632, height: 300)
    let trayPath = CGMutablePath()
    trayPath.move(to: CGPoint(x: tray.minX, y: tray.maxY))
    trayPath.addLine(to: CGPoint(x: tray.maxX, y: tray.maxY))
    trayPath.addLine(to: CGPoint(x: tray.maxX - 36, y: tray.minY + 56))
    trayPath.addQuadCurve(to: CGPoint(x: tray.maxX - 92, y: tray.minY), control: CGPoint(x: tray.maxX - 46, y: tray.minY))
    trayPath.addLine(to: CGPoint(x: tray.minX + 92, y: tray.minY))
    trayPath.addQuadCurve(to: CGPoint(x: tray.minX + 36, y: tray.minY + 56), control: CGPoint(x: tray.minX + 46, y: tray.minY))
    trayPath.closeSubpath()
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: 10), blur: 30, color: color(0x3B1A0A, 0.35))
    context.addPath(trayPath)
    context.setFillColor(color(0x8C4A2B))
    context.fillPath()
    context.restoreGState()
    context.saveGState()
    context.addPath(trayPath)
    context.clip()
    linear(context, [0xA85B36, 0x7A3D22], from: CGPoint(x: 0, y: tray.maxY), to: CGPoint(x: 0, y: tray.minY))
    // Rim highlight.
    context.setFillColor(color(0xD08156))
    context.fill(CGRect(x: tray.minX, y: tray.maxY - 26, width: tray.width, height: 26))
    // Handle slot.
    let slot = CGRect(x: 512 - 92, y: tray.minY + 92, width: 184, height: 40)
    context.addPath(CGPath(roundedRect: slot, cornerWidth: 20, cornerHeight: 20, transform: nil))
    context.setFillColor(color(0x5A2A15))
    context.fillPath()
    context.restoreGState()

    context.restoreGState()
}

func render(pixels: Int) -> Data {
    let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.interpolationQuality = .high
    context.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    drawIcon(context)
    let rep = NSBitmapImageRep(cgImage: context.makeImage()!)
    return rep.representation(using: .png, properties: [:])!
}

let arguments = CommandLine.arguments
guard arguments.count == 2 else {
    FileHandle.standardError.write(Data("Aufruf: swift make_icon.swift <ziel.iconset>\n".utf8))
    exit(2)
}
let output = URL(fileURLWithPath: arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = scale == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"
        try render(pixels: points * scale).write(to: output.appendingPathComponent(name))
    }
}
