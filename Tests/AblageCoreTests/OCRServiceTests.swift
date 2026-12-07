import AppKit
import Foundation
import Testing
@testable import AblageCore

@Suite("OCR")
@MainActor
struct OCRServiceTests {
    /// Waits until `condition` holds (the service reacts to store changes asynchronously).
    private func eventually(_ condition: () -> Bool) async {
        for _ in 0..<250 where !condition() {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    private func image(_ red: CGFloat) -> PasteboardSnapshot {
        snapshot([(PasteboardTypes.png, makePNG(width: 6, height: 6, red: red, green: 0.2, blue: 0.3))])
    }

    @Test func backfillThenNewImages() async throws {
        let (store, _dir) = try makeStore()
        let first = try await store.insert(image(0.1)).item
        let second = try await store.insert(image(0.5)).item
        let text = try await store.insert(textSnapshot("kein Bild")).item
        let known = try await store.insert(image(0.9), options: InsertOptions(ocrText: "schon bekannt")).item

        let service = OCRService(store: store)
        let calls = Counter()
        service.recognize = { _, type, _ in
            await calls.increment()
            return type == PasteboardTypes.png ? "Quittung Café" : nil
        }
        service.start()
        await service.waitUntilIdle()
        #expect(store.item(first.id)?.ocrText == "Quittung Café")
        #expect(store.item(second.id)?.ocrText == "Quittung Café")
        #expect(store.item(text.id)?.ocrText == nil, "only images")
        #expect(store.item(known.id)?.ocrText == "schon bekannt", "imported OCR text is kept")
        #expect(await calls.value == 2)
        #expect(SearchEngine(store: store).ids(SearchQuery(text: "quittung cafe")).count == 2)

        let third = try await store.insert(image(0.3)).item
        await eventually { store.item(third.id)?.ocrText != nil }
        #expect(store.item(third.id)?.ocrText == "Quittung Café", "new images are recognised after capture")

        // An edited image gets recognised again.
        _ = try await store.replaceContent(of: first.id, with: image(0.7))
        await eventually { store.item(first.id)?.ocrText != nil }
        #expect(store.item(first.id)?.ocrText == "Quittung Café")

        service.stop()
        let afterStop = try await store.insert(image(0.6)).item
        try await Task.sleep(for: .milliseconds(150))
        #expect(store.item(afterStop.id)?.ocrText == nil, "nothing runs after stop()")
        _ = _dir
    }

    @Test func unreadableImagesDoNotLoop() async throws {
        let (store, _dir) = try makeStore()
        let broken = try await store.insert(image(0.4)).item
        let service = OCRService(store: store)
        let calls = Counter()
        service.recognize = { _, _, _ in
            await calls.increment()
            return nil
        }
        service.start()
        await service.waitUntilIdle()
        try await Task.sleep(for: .milliseconds(100))
        await service.waitUntilIdle()
        #expect(store.item(broken.id)?.ocrText == "", "marked as done without text")
        #expect(await calls.value == 1)
        service.stop()
        _ = _dir
    }

    /// Real Vision run on rendered German text (de + en, accurate).
    @Test func visionRecognisesRenderedText() async throws {
        let png = try #require(renderText("Rechnung Hauptstraße 42"))
        let text = try #require(await TextRecognizer.recognize(imageData: png, type: PasteboardTypes.png))
        #expect(text.localizedCaseInsensitiveContains("Rechnung"), "recognised: \(text.count) characters")
        #expect(text.localizedCaseInsensitiveContains("42"))
        #expect(await TextRecognizer.recognize(imageData: Data("kein Bild".utf8), type: PasteboardTypes.png) == nil)
        let blank = makePNG(width: 200, height: 80, red: 1, green: 1, blue: 1)
        #expect(await TextRecognizer.recognize(imageData: blank, type: PasteboardTypes.png) == "")
    }

    private func renderText(_ string: String) -> Data? {
        let width = 1100, height = 180
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let graphics = NSGraphicsContext(cgContext: context, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 64, weight: .medium), .foregroundColor: NSColor.black,
        ]
        NSAttributedString(string: string, attributes: attributes).draw(at: NSPoint(x: 30, y: 55))
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage().flatMap(ImageProcessing.pngData)
    }
}

actor Counter {
    private(set) var value = 0
    func increment() { value += 1 }
}
