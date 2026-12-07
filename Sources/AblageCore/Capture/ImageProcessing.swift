import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Image size and thumbnails for raster images and PDF. Thread-safe; call off the main thread.
public enum ImageProcessing {
    public static let thumbnailMaxPixelSize = 512

    /// Pixel size of the image (PDF: first page in points).
    public static func pixelSize(of data: Data, type: String) -> PixelSize? {
        if type == PasteboardTypes.pdf {
            guard let page = pdfFirstPage(data) else { return nil }
            let box = page.getBoxRect(.mediaBox)
            return PixelSize(width: Int(box.width.rounded()), height: Int(box.height.rounded()))
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              var width = props[kCGImagePropertyPixelWidth] as? Int,
              var height = props[kCGImagePropertyPixelHeight] as? Int else { return nil }
        if let orientation = props[kCGImagePropertyOrientation] as? Int, (5...8).contains(orientation) {
            swap(&width, &height)
        }
        return PixelSize(width: width, height: height)
    }

    /// Decodes the image (PDF: renders the first page), downscaled so the longer side is at most `maxPixelSize`.
    public static func cgImage(from data: Data, type: String, maxPixelSize: Int) -> CGImage? {
        if type == PasteboardTypes.pdf { return renderPDF(data, maxPixelSize: maxPixelSize) }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// PNG thumbnail data plus the original pixel size.
    public static func thumbnail(of data: Data, type: String, maxPixelSize: Int = thumbnailMaxPixelSize)
        -> (png: Data, originalSize: PixelSize?)? {
        guard let image = cgImage(from: data, type: type, maxPixelSize: maxPixelSize),
              let png = pngData(image) else { return nil }
        return (png, pixelSize(of: data, type: type))
    }

    public static func pngData(_ image: CGImage) -> Data? {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }

    private static func pdfFirstPage(_ data: Data) -> CGPDFPage? {
        guard let provider = CGDataProvider(data: data as CFData),
              let document = CGPDFDocument(provider) else { return nil }
        return document.page(at: 1)
    }

    private static func renderPDF(_ data: Data, maxPixelSize: Int) -> CGImage? {
        guard let page = pdfFirstPage(data) else { return nil }
        let box = page.getBoxRect(.mediaBox)
        guard box.width > 0, box.height > 0 else { return nil }
        let scale = min(CGFloat(maxPixelSize) / max(box.width, box.height), 4)
        let width = max(Int((box.width * scale).rounded()), 1)
        let height = max(Int((box.height * scale).rounded()), 1)
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -box.minX, y: -box.minY)
        context.drawPDFPage(page)
        return context.makeImage()
    }
}
