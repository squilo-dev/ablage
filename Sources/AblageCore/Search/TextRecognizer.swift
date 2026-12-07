import CoreGraphics
import Foundation
import ImageIO
import Vision

/// Text recognition in images with Vision (SPEC §4: languages de + en, accurate). Runs off the main actor.
public enum TextRecognizer {
    /// Longest image side handed to Vision. Larger images are scaled down (memory, time).
    static let maximumPixelSize = 4096

    /// Recognised lines joined with newlines ("" when the image has no text). Nil when the data is not a
    /// readable image or recognition failed.
    @concurrent
    public static func recognize(imageData: Data, type: String) async -> String? {
        guard let image = cgImage(from: imageData, type: type) else { return nil }
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = [Locale.Language(identifier: "de-DE"), Locale.Language(identifier: "en-US")]
        request.usesLanguageCorrection = true
        do {
            let observations = try await request.perform(on: image)
            return observations
                .compactMap { $0.topCandidates(1).first?.string.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: "\n")
        } catch {
            return nil
        }
    }

    /// Reads the payload (inline or blob file) and recognises its text, all off the main actor.
    @concurrent
    static func recognize(storage: PayloadStorage, type: String, blobs: BlobStore) async -> String? {
        guard let data = blobs.data(for: storage) else { return nil }
        return await recognize(imageData: data, type: type)
    }

    /// Decodes image data (PNG, TIFF, JPEG, HEIC, GIF, … or the first page of a PDF), scaled to at most
    /// `maximumPixelSize`.
    static func cgImage(from data: Data, type: String) -> CGImage? {
        if type == PasteboardTypes.pdf || data.starts(with: Array("%PDF".utf8)) {
            return renderFirstPDFPage(data)
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumPixelSize,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private static func renderFirstPDFPage(_ data: Data) -> CGImage? {
        guard let provider = CGDataProvider(data: data as CFData),
              let document = CGPDFDocument(provider),
              let page = document.page(at: 1) else { return nil }
        let box = page.getBoxRect(.mediaBox)
        guard box.width > 0, box.height > 0 else { return nil }
        let scale = min(CGFloat(maximumPixelSize) / max(box.width, box.height), 3)
        let width = Int(box.width * scale), height = Int(box.height * scale)
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -box.minX, y: -box.minY)
        context.drawPDFPage(page)
        return context.makeImage()
    }
}
