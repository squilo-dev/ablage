import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Prepares fetched link images for storage: decode, downscale, re-encode. Thread-safe.
public enum LinkImageProcessing {
    /// Favicons: PNG, longer side at most 128 px.
    public static let iconMaxPixelSize = 128
    /// Page images: longer side at most 1200 px (cards and the preview never show more).
    public static let imageMaxPixelSize = 1200
    /// Downloads larger than this are ignored.
    public static let maxInputBytes = 20 * 1024 * 1024

    /// PNG of the icon, or nil when the data is not a decodable image.
    public static func icon(from data: Data) -> Data? {
        guard data.count <= maxInputBytes, let image = decode(data, maxPixelSize: iconMaxPixelSize) else { return nil }
        return ImageProcessing.pngData(image)
    }

    /// JPEG for opaque images, PNG when the image has transparency. Nil when not decodable.
    public static func image(from data: Data) -> Data? {
        guard data.count <= maxInputBytes, let image = decode(data, maxPixelSize: imageMaxPixelSize) else { return nil }
        if hasAlpha(image) { return ImageProcessing.pngData(image) }
        return jpegData(image, quality: 0.85) ?? ImageProcessing.pngData(image)
    }

    static func decode(_ data: Data, maxPixelSize: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              image.width > 0, image.height > 0 else { return nil }
        return image
    }

    static func hasAlpha(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: false
        default: true
        }
    }

    static func jpegData(_ image: CGImage, quality: Double) -> Data? {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }
}
