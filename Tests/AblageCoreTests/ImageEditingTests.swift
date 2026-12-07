import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import AblageCore

@Suite("Bearbeiten: Bilder und Links")
@MainActor
struct ImageEditingTests {
    /// RGBA bytes of one pixel (x from the left, y from the top).
    private func pixel(_ image: CGImage, x: Int, y: Int) -> [UInt8] {
        let context = ImageEditing.makeContext(width: image.width, height: image.height)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let bytes = context.data!.bindMemory(to: UInt8.self, capacity: context.bytesPerRow * image.height)
        let offset = y * context.bytesPerRow + x * 4
        return [bytes[offset], bytes[offset + 1], bytes[offset + 2], bytes[offset + 3]]
    }

    /// 2 × 1 pixels: left red, right blue.
    private func redBlue() -> CGImage {
        let context = ImageEditing.makeContext(width: 2, height: 1)!
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
        context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
        context.fill(CGRect(x: 1, y: 0, width: 1, height: 1))
        return context.makeImage()!
    }

    @Test func rotatesClockwiseAndCounterClockwise() throws {
        let image = redBlue()
        #expect(pixel(image, x: 0, y: 0)[0] == 255)

        let right = try #require(ImageEditing.rotated(image, quarterTurns: 1))
        #expect(right.width == 1 && right.height == 2)
        // Clockwise: the left edge goes to the top.
        #expect(pixel(right, x: 0, y: 0)[0] == 255)
        #expect(pixel(right, x: 0, y: 1)[2] == 255)

        let left = try #require(ImageEditing.rotated(image, quarterTurns: -1))
        #expect(left.width == 1 && left.height == 2)
        #expect(pixel(left, x: 0, y: 0)[2] == 255)
        #expect(pixel(left, x: 0, y: 1)[0] == 255)

        let half = try #require(ImageEditing.rotated(image, quarterTurns: 2))
        #expect(half.width == 2 && half.height == 1)
        #expect(pixel(half, x: 0, y: 0)[2] == 255)

        #expect(ImageEditing.rotated(image, quarterTurns: 4) === image)
    }

    @Test func decodesAtFullSize() throws {
        let png = makePNG(width: 640, height: 320)
        let image = try #require(ImageEditing.decode(png, type: PasteboardTypes.png))
        #expect(image.width == 640 && image.height == 320)
        #expect(!ImageEditing.hasTransparency(image))
    }

    @Test func recognisesText() async throws {
        let image = try #require(Self.textImage("Rechnung Dezember 2026"))
        let text = try await ImageEditing.recognizeText(in: image)
        #expect(text.contains("Rechnung"))
        #expect(text.contains("2026"))

        let blank = try #require(ImageEditing.decode(makePNG(width: 200, height: 100, red: 1, green: 1, blue: 1),
                                                      type: PasteboardTypes.png))
        #expect(try await ImageEditing.recognizeText(in: blank).isEmpty)
    }

    @Test func removingBackgroundKeepsSizeAndClearsCorners() async throws {
        let image = try #require(Self.subjectImage())
        // Vision decides whether it sees a subject; when it does, the result has the input size and a clear corner.
        if let cutout = try await ImageEditing.removingBackground(image) {
            #expect(cutout.width == image.width && cutout.height == image.height)
            #expect(pixel(cutout, x: 2, y: 2)[3] == 0)
            #expect(ImageEditing.hasTransparency(cutout))
        }
    }

    @Test func linkInputRules() {
        #expect(LinkInput.url(from: "https://www.tum.de/studium")?.absoluteString == "https://www.tum.de/studium")
        #expect(LinkInput.url(from: "  tum.de/studium  ")?.absoluteString == "https://tum.de/studium")
        #expect(LinkInput.url(from: "mailto:jonas@example.com") != nil)
        #expect(LinkInput.url(from: "") == nil)
        #expect(LinkInput.url(from: "kein link") == nil)
        #expect(LinkInput.url(from: "ftp://example.com") == nil)
        #expect(LinkInput.url(from: "localhost") == nil)
        #expect(LinkInput.url(from: "mailto:") == nil)
    }

    @Test func setsAndClearsLinkTitle() async throws {
        let (store, dir) = try makeStore()
        let item = try await store.insert(SnapshotBuilder.link(URL(string: "https://example.com")!, title: "Alt")).item
        #expect(item.linkTitle == "Alt")
        try store.setLinkTitle("  Neu  ", for: item.id)
        #expect(store.item(item.id)?.linkTitle == "Neu")
        try store.setLinkTitle("", for: item.id)
        #expect(store.item(item.id)?.linkTitle == nil)
        #expect(throws: ItemStoreError.self) { try store.setLinkTitle("x", for: UUID()) }
        _ = dir
    }

    // MARK: Images

    /// Black text on white, large enough for accurate recognition.
    static func textImage(_ text: String) -> CGImage? {
        let width = 900, height = 160
        guard let context = ImageEditing.makeContext(width: width, height: height) else { return nil }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let graphics = NSGraphicsContext(cgContext: context, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 56, weight: .medium), .foregroundColor: NSColor.black,
        ]).draw(at: CGPoint(x: 30, y: 45))
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()
    }

    /// A coloured ball with a shadow on a light floor.
    static func subjectImage() -> CGImage? {
        let side = 400
        guard let context = ImageEditing.makeContext(width: side, height: side) else { return nil }
        context.setFillColor(CGColor(red: 0.93, green: 0.93, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        context.setShadow(offset: CGSize(width: 0, height: -12), blur: 18, color: CGColor(gray: 0, alpha: 0.4))
        context.setFillColor(CGColor(red: 0.9, green: 0.25, blue: 0.2, alpha: 1))
        context.fillEllipse(in: CGRect(x: 110, y: 120, width: 180, height: 180))
        return context.makeImage()
    }
}
