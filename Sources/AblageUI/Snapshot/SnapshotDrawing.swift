import AppKit
import CoreGraphics

/// Images drawn for fixtures (no assets from other apps).
enum SnapshotDrawing {
    static func png(width: Int, height: Int, draw: (CGContext, CGSize) -> Void) -> Data {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        draw(context, CGSize(width: width, height: height))
        let rep = NSBitmapImageRep(cgImage: context.makeImage()!)
        return rep.representation(using: .png, properties: [:]) ?? Data()
    }

    static func color(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
        CGColor(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha
        )
    }

    static func gradient(_ context: CGContext, _ colors: [UInt32], from: CGPoint, to: CGPoint) {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let gradient = CGGradient(colorsSpace: space, colors: colors.map { color($0) } as CFArray, locations: nil)!
        context.drawLinearGradient(gradient, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    /// A lake landscape at dusk.
    static func landscape(width: Int = 1600, height: Int = 1000) -> Data {
        png(width: width, height: height) { context, size in
            let w = size.width, h = size.height
            gradient(context, [0xF6B36B, 0xE07A5F, 0x5B6C9E, 0x2B3A67], from: CGPoint(x: 0, y: h * 0.35), to: CGPoint(x: 0, y: h))
            context.setFillColor(color(0xFFE3A3, alpha: 0.95))
            context.fillEllipse(in: CGRect(x: w * 0.62, y: h * 0.45, width: w * 0.12, height: w * 0.12))
            func ridge(_ points: [(CGFloat, CGFloat)], _ fill: UInt32) {
                context.beginPath()
                context.move(to: CGPoint(x: 0, y: 0))
                for (x, y) in points { context.addLine(to: CGPoint(x: x * w, y: y * h)) }
                context.addLine(to: CGPoint(x: w, y: 0))
                context.closePath()
                context.setFillColor(color(fill))
                context.fillPath()
            }
            ridge([(0, 0.55), (0.18, 0.72), (0.33, 0.58), (0.52, 0.76), (0.7, 0.55), (0.86, 0.66), (1, 0.52)], 0x3D405B)
            ridge([(0, 0.42), (0.22, 0.5), (0.4, 0.38), (0.6, 0.48), (0.8, 0.36), (1, 0.44)], 0x2A2D43)
            context.saveGState()
            context.clip(to: CGRect(x: 0, y: 0, width: w, height: h * 0.3))
            gradient(context, [0x7A6E9E, 0x1F2440], from: CGPoint(x: 0, y: h * 0.3), to: CGPoint(x: 0, y: 0))
            context.restoreGState()
            context.setFillColor(color(0x1F2440))
            context.fill(CGRect(x: 0, y: 0, width: w, height: h * 0.05))
            context.setFillColor(color(0xFFE3A3, alpha: 0.35))
            for i in 0..<7 {
                let y = h * (0.26 - CGFloat(i) * 0.03)
                context.fill(CGRect(x: w * 0.6 + CGFloat(i % 2) * 12, y: y, width: w * 0.16 - CGFloat(i) * 18, height: 4))
            }
        }
    }

    /// A screenshot-like image: window with a chart.
    static func chartScreenshot(width: Int = 1200, height: Int = 760) -> Data {
        png(width: width, height: height) { context, size in
            let w = size.width, h = size.height
            context.setFillColor(color(0xF2F2F7))
            context.fill(CGRect(origin: .zero, size: size))
            context.setFillColor(color(0xFFFFFF))
            context.fill(CGRect(x: 40, y: 40, width: w - 80, height: h - 120))
            context.setFillColor(color(0xE5E5EA))
            context.fill(CGRect(x: 40, y: h - 80, width: w - 80, height: 40))
            for (i, hex) in [UInt32(0xFF5F57), 0xFEBC2E, 0x28C840].enumerated() {
                context.setFillColor(color(hex))
                context.fillEllipse(in: CGRect(x: 56 + CGFloat(i) * 22, y: h - 66, width: 12, height: 12))
            }
            let bars: [CGFloat] = [0.35, 0.52, 0.44, 0.68, 0.6, 0.82, 0.74]
            for (i, value) in bars.enumerated() {
                context.setFillColor(color(i == 5 ? 0x0A84FF : 0x64D2FF))
                let x = 120 + CGFloat(i) * (w - 240) / CGFloat(bars.count)
                context.fill(CGRect(x: x, y: 90, width: 70, height: (h - 260) * value))
            }
        }
    }

    /// Favicon: rounded square with a letter.
    static func favicon(_ letter: String, background: UInt32) -> Data {
        png(width: 64, height: 64) { context, size in
            context.setFillColor(color(background))
            context.addPath(CGPath(roundedRect: CGRect(origin: .zero, size: size), cornerWidth: 14, cornerHeight: 14, transform: nil))
            context.fillPath()
            let graphics = NSGraphicsContext(cgContext: context, flipped: false)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = graphics
            let text = NSAttributedString(string: letter, attributes: [
                .font: NSFont.systemFont(ofSize: 40, weight: .heavy), .foregroundColor: NSColor.white,
            ])
            let bounds = text.size()
            text.draw(at: CGPoint(x: (size.width - bounds.width) / 2, y: (size.height - bounds.height) / 2))
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    /// Link preview image: abstract news header.
    static func linkPreview(width: Int = 1200, height: Int = 630) -> Data {
        png(width: width, height: height) { context, size in
            let w = size.width, h = size.height
            gradient(context, [0x0B3D91, 0x1C6DD0, 0x56A3F5], from: .zero, to: CGPoint(x: w, y: h))
            context.setFillColor(color(0xFFFFFF, alpha: 0.12))
            for i in 0..<5 {
                context.fillEllipse(in: CGRect(x: w * (0.1 + 0.2 * CGFloat(i)), y: h * (0.2 + 0.1 * CGFloat(i % 3)),
                                               width: w * 0.3, height: w * 0.3))
            }
            context.setFillColor(color(0xFFFFFF, alpha: 0.9))
            context.fill(CGRect(x: 80, y: 120, width: w * 0.5, height: 36))
            context.setFillColor(color(0xFFFFFF, alpha: 0.6))
            context.fill(CGRect(x: 80, y: 80, width: w * 0.35, height: 22))
        }
    }

    /// A one-page PDF invoice.
    static func invoicePDF(at url: URL) throws {
        var box = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let context = CGContext(url as CFURL, mediaBox: &box, nil) else { throw SnapshotError.renderFailed }
        context.beginPDFPage(nil)
        let graphics = NSGraphicsContext(cgContext: context, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        NSColor(srgbRed: 0.04, green: 0.52, blue: 1, alpha: 1).setFill()
        NSBezierPath(rect: NSRect(x: 0, y: 772, width: 595, height: 70)).fill()
        let title = NSAttributedString(string: "Rechnung 2026-117", attributes: [
            .font: NSFont.systemFont(ofSize: 26, weight: .bold), .foregroundColor: NSColor.white,
        ])
        title.draw(at: NSPoint(x: 48, y: 790))
        let lines = [
            "Leistungszeitraum: November 2026", "", "Beratung, 12 Std.          1.440,00 €",
            "Reisekosten                   186,40 €", "", "Summe netto                1.626,40 €",
            "USt. 19 %                     309,02 €", "Gesamt                     1.935,42 €",
        ]
        for (index, line) in lines.enumerated() {
            NSAttributedString(string: line, attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 13, weight: index == 7 ? .bold : .regular),
                .foregroundColor: NSColor.black,
            ]).draw(at: NSPoint(x: 48, y: 700 - CGFloat(index) * 24))
        }
        NSGraphicsContext.restoreGraphicsState()
        context.endPDFPage()
        context.closePDF()
    }
}
