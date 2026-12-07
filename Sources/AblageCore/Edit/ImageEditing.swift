import CoreGraphics
import CoreImage
import Foundation
import Vision

/// Image operations of the editor "Bild bearbeiten" (SPEC §7): decode at full size, rotate by quarter turns,
/// remove the background (Vision foreground instance mask), recognise text (Vision, de + en, accurate).
/// Thread-safe; the async functions run off the main actor.
public enum ImageEditing {
    /// Longest side when a PDF image is rendered for editing.
    public static let pdfRenderSide = 3_000
    /// Upper bound for decoding raster images (protects memory with absurd sizes).
    public static let maxDecodeSide = 16_384

    /// Decodes the image at full size with its EXIF orientation applied (PDF: first page rendered).
    public static func decode(_ data: Data, type: String) -> CGImage? {
        if type == PasteboardTypes.pdf {
            return ImageProcessing.cgImage(from: data, type: type, maxPixelSize: pdfRenderSide)
        }
        let size = ImageProcessing.pixelSize(of: data, type: type)
        let side = size.map { max($0.width, $0.height) } ?? maxDecodeSide
        return ImageProcessing.cgImage(from: data, type: type, maxPixelSize: min(max(side, 1), maxDecodeSide))
    }

    @concurrent
    public static func decodeAsync(_ data: Data, type: String) async -> CGImage? {
        decode(data, type: type)
    }

    /// Rotates by quarter turns: positive = clockwise ("Rechts drehen"), negative = counter-clockwise.
    public static func rotated(_ image: CGImage, quarterTurns: Int) -> CGImage? {
        let turns = ((quarterTurns % 4) + 4) % 4
        if turns == 0 { return image }
        let width = image.width
        let height = image.height
        let swapsSides = turns % 2 == 1
        let outWidth = swapsSides ? height : width
        let outHeight = swapsSides ? width : height
        guard let context = makeContext(width: outWidth, height: outHeight) else { return nil }
        context.interpolationQuality = .none
        // CoreGraphics has a bottom-left origin: a clockwise turn on screen is a negative angle here.
        context.translateBy(x: CGFloat(outWidth) / 2, y: CGFloat(outHeight) / 2)
        context.rotate(by: -CGFloat(turns) * .pi / 2)
        context.draw(image, in: CGRect(x: -CGFloat(width) / 2, y: -CGFloat(height) / 2,
                                       width: CGFloat(width), height: CGFloat(height)))
        return context.makeImage()
    }

    @concurrent
    public static func rotatedAsync(_ image: CGImage, quarterTurns: Int) async -> CGImage? {
        rotated(image, quarterTurns: quarterTurns)
    }

    /// The image with everything but the foreground subjects transparent, same size as the input.
    /// `nil` when Vision finds no subject.
    @concurrent
    public static func removingBackground(_ image: CGImage) async throws -> CGImage? {
        let handler = ImageRequestHandler(image)
        guard let observation = try await handler.perform(GenerateForegroundInstanceMaskRequest()),
              !observation.allInstances.isEmpty else { return nil }
        let buffer = try observation.generateMaskedImage(
            for: observation.allInstances, imageFrom: handler, croppedToInstancesExtent: false
        )
        let masked = CIImage(cvPixelBuffer: buffer)
        let context = CIContext(options: [.useSoftwareRenderer: false])
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let result = context.createCGImage(masked, from: masked.extent, format: .RGBA8, colorSpace: space) else {
            return nil
        }
        return result
    }

    /// Recognised text, lines in reading order joined with newlines ("" when nothing was found).
    @concurrent
    public static func recognizeText(in image: CGImage) async throws -> String {
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = [Locale.Language(identifier: "de-DE"), Locale.Language(identifier: "en-US")]
        let observations = try await request.perform(on: image)
        let lines = observations
            .sorted { lhs, rhs in
                let a = lhs.boundingBox, b = rhs.boundingBox
                // Same line when the vertical centres are close; otherwise top to bottom (Vision: origin bottom-left).
                if abs(a.origin.y + a.height / 2 - (b.origin.y + b.height / 2)) < min(a.height, b.height) / 2 {
                    return a.origin.x < b.origin.x
                }
                return a.origin.y > b.origin.y
            }
            .compactMap { $0.topCandidates(1).first?.string.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return lines.joined(separator: "\n")
    }

    /// PNG data of an edited image (keeps transparency).
    public static func pngData(_ image: CGImage) -> Data? {
        ImageProcessing.pngData(image)
    }

    /// True when any pixel is not fully opaque (checked on a small downscaled copy).
    public static func hasTransparency(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return false
        default: break
        }
        let side = 64
        guard let context = makeContext(width: side, height: side) else { return false }
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let data = context.data else { return false }
        let pixels = data.bindMemory(to: UInt8.self, capacity: side * side * 4)
        let bytesPerRow = context.bytesPerRow
        for y in 0..<side {
            for x in 0..<side where pixels[y * bytesPerRow + x * 4 + 3] < 250 {
                return true
            }
        }
        return false
    }

    static func makeContext(width: Int, height: Int) -> CGContext? {
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    }
}
