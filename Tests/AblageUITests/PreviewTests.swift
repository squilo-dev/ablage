import AppKit
import Carbon.HIToolbox
import Testing
@testable import AblageCore
@testable import AblageUI

@Suite("Vorschau")
@MainActor
struct PreviewTests {
    private func insert(_ snapshot: PasteboardSnapshot, into store: ItemStore) async throws -> ClipItem {
        try await store.insert(snapshot, options: InsertOptions(source: nil, deduplicate: false)).item
    }

    private func makePNG(width: Int, height: Int) -> Data {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return ImageProcessing.pngData(context.makeImage()!)!
    }

    @Test func kindPerItem() async throws {
        let (context, dir) = try makeContext()
        let store = context.store
        let text = try await insert(SnapshotBuilder.text("Hallo"), into: store)
        let blank = try await insert(SnapshotBuilder.text("   \n "), into: store)
        let rich = try await insert(SnapshotBuilder.richText(NSAttributedString(string: "Fett",
            attributes: [.font: NSFont.boldSystemFont(ofSize: 13)])), into: store)
        let image = try await insert(SnapshotBuilder.image(makePNG(width: 40, height: 20)), into: store)
        let link = try await insert(SnapshotBuilder.link(URL(string: "https://example.com")!), into: store)
        let color = try await insert(SnapshotBuilder.color(hex: "#FF6B35")!, into: store)
        let file = try await insert(SnapshotBuilder.files([dir.url.appendingPathComponent("a.txt")]), into: store)
        let files = try await insert(SnapshotBuilder.files([dir.url.appendingPathComponent("a.txt"),
                                                            dir.url.appendingPathComponent("b.txt")]), into: store)
        let unknown = try await insert(PasteboardSnapshot(items: [PasteboardSnapshot.Item(representations: [
            .init(type: "com.example.private", data: Data([1, 2, 3])),
        ])]), into: store)

        #expect(PreviewKind.of(text) == .text(rich: false))
        #expect(PreviewKind.of(blank) == .unavailable)
        #expect(PreviewKind.of(rich) == .text(rich: true))
        #expect(PreviewKind.of(image) == .image)
        #expect(PreviewKind.of(link) == .link)
        #expect(PreviewKind.of(color) == .color)
        #expect(PreviewKind.of(file) == .file)
        #expect(PreviewKind.of(files) == .files)
        #expect(PreviewKind.of(unknown) == .unavailable)
    }

    @Test func colorFormats() throws {
        let orange = try #require(RGB(hex: "#FF6B35"))
        #expect(ColorFormat.hex.string(for: orange) == "#FF6B35")
        #expect(ColorFormat.rgb.string(for: orange) == "rgb(255, 107, 53)")
        #expect(ColorFormat.hsl.string(for: orange) == "hsl(16, 100%, 60%)")
        #expect(ColorFormat.hsl.string(for: try #require(RGB(hex: "#2A9D8F"))) == "hsl(173, 58%, 39%)")
        #expect(ColorFormat.hsl.string(for: try #require(RGB(hex: "#0000FF"))) == "hsl(240, 100%, 50%)")
        #expect(ColorFormat.hsl.string(for: try #require(RGB(hex: "#808080"))) == "hsl(0, 0%, 50%)")
        #expect(ColorFormat.hsl.string(for: try #require(RGB(hex: "#FFFFFF"))) == "hsl(0, 0%, 100%)")
        #expect(ColorFormat.allCases.map(\.rawValue) == ["HEX", "RGB", "HSL"])
    }

    @Test func frameSitsAbovePanelCentred() {
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let panel = CGRect(x: 8, y: 8, width: 1424, height: 300)
        let frame = PreviewLayout.frame(ideal: CGSize(width: 820, height: 400), visible: visible, panel: panel)
        #expect(frame.width == 820 && frame.height == 400)
        #expect(frame.minY >= panel.maxY + PreviewLayout.gap)
        #expect(frame.maxY <= visible.maxY - PreviewLayout.margin)
        #expect(abs(frame.midX - visible.midX) <= 1)

        // Too tall: clamped to the space above the panel.
        let tall = PreviewLayout.frame(ideal: CGSize(width: 2000, height: 2000), visible: visible, panel: panel)
        #expect(tall.minY == panel.maxY + PreviewLayout.gap)
        #expect(tall.maxY == visible.maxY - PreviewLayout.margin)
        #expect(tall.width == visible.width - 2 * PreviewLayout.margin)

        // A very tall panel leaves no room: the preview overlaps it from the top of the screen.
        let high = CGRect(x: 8, y: 8, width: 1424, height: 700)
        let overlap = PreviewLayout.frame(ideal: CGSize(width: 820, height: 500), visible: visible, panel: high)
        #expect(overlap.maxY == visible.maxY - PreviewLayout.margin)
        #expect(overlap.height == 500)
    }

    @Test func idealSizesFollowContent() async throws {
        let (context, dir) = try makeContext()
        let store = context.store
        let short = try await insert(SnapshotBuilder.text("Danke dir, bis morgen!"), into: store)
        let long = try await insert(SnapshotBuilder.text(String(repeating: "Eine lange Zeile mit Text. ", count: 200)), into: store)
        let shortSize = PreviewLayout.idealSize(for: short, scale: 2)
        let longSize = PreviewLayout.idealSize(for: long, scale: 2)
        #expect(shortSize.width == 520 && shortSize.height < 260)
        #expect(longSize == CGSize(width: 820, height: 620))

        // Images: actual size on a 2x screen plus padding and header, large images fitted.
        let image = try await insert(SnapshotBuilder.image(makePNG(width: 800, height: 400)), into: store)
        #expect(PreviewLayout.idealSize(for: image, scale: 2) == CGSize(width: 448, height: 306))
        let big = try await insert(SnapshotBuilder.image(makePNG(width: 6000, height: 3000)), into: store)
        let bigSize = PreviewLayout.idealSize(for: big, scale: 2)
        #expect(bigSize == CGSize(width: 1148, height: 656))
        _ = dir
    }

    @Test func controllerFollowsPanelSelection() async throws {
        let (context, dir) = try makeContext()
        let ids = try insertTexts(["eins", "zwei", "drei"], into: context.store)
        let model = PanelModel(context: context)
        model.prepareForShow(list: .history)
        let preview = model.preview

        model.togglePreview()
        #expect(preview.isVisible)
        #expect(preview.current?.id == ids[2])
        await preview.waitUntilLoaded()
        guard case .text(let text)? = preview.payload else { Issue.record("kein Text geladen"); return }
        #expect(text.string == "drei")

        // ←/→ in the panel move the preview.
        model.perform(.move(1))
        #expect(preview.current?.id == ids[1])
        await preview.waitUntilLoaded()
        if case .text(let moved)? = preview.payload { #expect(moved.string == "zwei") } else { Issue.record("Inhalt fehlt") }

        // Space closes, Esc closes before hiding the panel.
        model.perform(.preview)
        #expect(!preview.isVisible)
        #expect(preview.payload == nil && preview.items.isEmpty)
        model.perform(.preview)
        #expect(preview.isVisible)
        model.perform(.escape)
        #expect(!preview.isVisible)

        // Hiding the panel closes the preview.
        model.perform(.preview)
        model.didHide()
        #expect(!preview.isVisible)
        _ = dir
    }

    @Test func openingAnEditorClosesThePreview() async throws {
        let (context, dir) = try makeContext()
        _ = try insertTexts(["eins", "zwei"], into: context.store)
        let model = PanelModel(context: context)
        model.prepareForShow(list: .history)

        model.togglePreview()
        #expect(model.preview.isVisible)
        model.perform(.edit)
        #expect(model.edit.session != nil)
        #expect(!model.preview.isVisible)

        model.edit.session?.discard()
        model.togglePreview()
        #expect(model.preview.isVisible)
        model.perform(.newItem)
        #expect(!model.preview.isVisible)
        _ = dir
    }

    @Test func multipleSelectionShowsCursorItem() async throws {
        let (context, dir) = try makeContext()
        let ids = try insertTexts(["a", "b", "c", "d"], into: context.store)
        let model = PanelModel(context: context)
        model.prepareForShow(list: .history)
        model.move(by: 2, extend: true)
        model.togglePreview()
        #expect(model.preview.items.map(\.id) == [ids[3], ids[2], ids[1]])
        #expect(model.preview.selectedIndex == 2)
        #expect(model.preview.current?.id == ids[1])
        _ = dir
    }

    @Test func deletingTheItemMovesOrCloses() async throws {
        let (context, dir) = try makeContext()
        let ids = try insertTexts(["nur einer"], into: context.store)
        let model = PanelModel(context: context)
        model.start()
        defer { model.stop() }
        model.prepareForShow(list: .history)
        model.togglePreview()
        #expect(model.preview.isVisible)
        model.performDelete([ids[0]])
        for _ in 0..<100 where model.preview.isVisible { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!model.preview.isVisible)
        _ = dir
    }

    @Test func payloadsPerKind() async throws {
        let (context, dir) = try makeContext()
        let store = context.store
        let preview = PreviewController(context: context)

        let color = try await insert(SnapshotBuilder.color(hex: "#2A9D8F")!, into: store)
        preview.show(items: [color], selectedIndex: 0)
        await preview.waitUntilLoaded()
        if case .color(let rgb)? = preview.payload { #expect(rgb.hex == "#2A9D8F") } else { Issue.record("keine Farbe") }

        let image = try await insert(SnapshotBuilder.image(makePNG(width: 64, height: 32)), into: store)
        preview.show(items: [image], selectedIndex: 0)
        await preview.waitUntilLoaded()
        if case .image(let nsImage)? = preview.payload { #expect(nsImage.size.width == 64) } else { Issue.record("kein Bild") }

        let link = try await insert(SnapshotBuilder.link(URL(string: "https://example.com/seite")!), into: store)
        try store.setLinkMetadata(for: link.id, title: "Beispiel", iconData: makePNG(width: 16, height: 16), imageData: nil)
        preview.show(items: [try #require(store.item(link.id))], selectedIndex: 0)
        await preview.waitUntilLoaded()
        if case .link(let payload)? = preview.payload {
            #expect(payload.title == "Beispiel")
            #expect(payload.icon != nil && payload.image == nil)
        } else {
            Issue.record("kein Link")
        }

        let existing = dir.url.appendingPathComponent("Notiz.txt")
        try "Inhalt".write(to: existing, atomically: true, encoding: .utf8)
        let missing = dir.url.appendingPathComponent("weg.txt")
        let files = try await insert(SnapshotBuilder.files([existing, missing]), into: store)
        preview.show(items: [files], selectedIndex: 0)
        await preview.waitUntilLoaded()
        if case .files(let rows)? = preview.payload {
            #expect(rows.map(\.name) == ["Notiz.txt", "weg.txt"])
            #expect(rows.map(\.exists) == [true, false])
            #expect(rows[0].size == 6)
        } else {
            Issue.record("keine Dateiliste")
        }

        let unknown = try await insert(PasteboardSnapshot(items: [PasteboardSnapshot.Item(representations: [
            .init(type: "com.example.private", data: Data([9, 9])),
        ])]), into: store)
        preview.show(items: [unknown], selectedIndex: 0)
        await preview.waitUntilLoaded()
        if case .unavailable? = preview.payload {} else { Issue.record("nicht als nicht verfügbar erkannt") }
        preview.close()
    }

    @Test func richTextKeepsStylesAndAdaptsColours() throws {
        let source = NSMutableAttributedString()
        source.append(NSAttributedString(string: "Schwarz ", attributes: [
            .font: NSFont.boldSystemFont(ofSize: 18), .foregroundColor: NSColor.black,
            .backgroundColor: NSColor.white,
        ]))
        source.append(NSAttributedString(string: "Rot ", attributes: [
            .font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor(srgbRed: 0.85, green: 0.2, blue: 0.2, alpha: 1),
            .backgroundColor: NSColor.systemYellow,
        ]))
        source.append(NSAttributedString(string: "ohne"))
        let adapted = PreviewText.adapt(source)
        let first = adapted.attributes(at: 0, effectiveRange: nil)
        #expect(first[.foregroundColor] as? NSColor == NSColor.labelColor)
        #expect(first[.backgroundColor] == nil)
        #expect((first[.font] as? NSFont)?.pointSize == 18)
        let second = adapted.attributes(at: 8, effectiveRange: nil)
        #expect(second[.foregroundColor] as? NSColor != NSColor.labelColor)
        #expect(second[.backgroundColor] != nil)
        let third = adapted.attributes(at: 12, effectiveRange: nil)
        #expect(third[.foregroundColor] as? NSColor == NSColor.labelColor)
        #expect(third[.font] != nil)
    }

    @Test func zoomKeys() {
        func command(_ code: Int, _ chars: String, _ mods: NSEvent.ModifierFlags = [.command]) -> PreviewZoom.Command? {
            PreviewZoom.command(keyCode: UInt16(code), modifiers: mods, characters: chars)
        }
        #expect(command(kVK_ANSI_Equal, "=") == .zoomIn)
        #expect(command(kVK_ANSI_RightBracket, "+") == .zoomIn)          // German layout: "+" key
        #expect(command(kVK_ANSI_Equal, "+", [.command, .shift]) == .zoomIn)
        #expect(command(kVK_ANSI_Minus, "-") == .zoomOut)
        #expect(command(kVK_ANSI_Slash, "-") == .zoomOut)                // German layout: "-" key
        #expect(command(kVK_ANSI_0, "0") == .fit)
        #expect(command(kVK_ANSI_KeypadPlus, "+") == .zoomIn)
        #expect(command(kVK_ANSI_Minus, "-", []) == nil)
        #expect(command(kVK_ANSI_0, "0", [.command, .option]) == nil)
        #expect(command(kVK_ANSI_C, "c") == nil)
    }

    @Test func copyButtonsWriteToAblagesPasteboard() async throws {
        let (context, dir) = try makeContext()
        let color = try await insert(SnapshotBuilder.color(hex: "#FF6B35")!, into: context.store)
        let preview = PreviewController(context: context)
        preview.copyToPasteboard("hsl(16, 100%, 60%)", of: color)
        let pasteboard = context.pasteService.pasteboard
        #expect(pasteboard.name != .general)
        #expect(pasteboard.string(forType: .string) == "hsl(16, 100%, 60%)")
        let marker = PasteboardReader.markerItemIDs(in: SystemPasteboardSource(pasteboard), changeCount: pasteboard.changeCount)
        #expect(marker == [color.id], "own write of the colour item")
        pasteboard.releaseGlobally()
        _ = dir
    }

    @Test func headerSubtitle() async throws {
        let (context, dir) = try makeContext()
        let now = Date()
        let item = try await context.store.insert(SnapshotBuilder.text("Hallo Welt"), options: InsertOptions(
            source: SourceApp(bundleID: "com.apple.mail", name: "Mail"), createdAt: now.addingTimeInterval(-330),
            lastCopiedAt: now.addingTimeInterval(-330)
        )).item
        #expect(PreviewHeader.subtitle(for: item, now: now) == "Mail · vor 5 Min. · 10 Zeichen")
        let color = try await insert(SnapshotBuilder.color(hex: "#FF6B35")!, into: context.store)
        #expect(!PreviewHeader.subtitle(for: color, now: now).contains("RGB"))
        _ = dir
    }
}
