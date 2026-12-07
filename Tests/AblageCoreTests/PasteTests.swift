import AppKit
import Testing
@testable import AblageCore

@Suite("Einfügen", .serialized)
@MainActor
struct PasteTests {
    @Test func multipleTextItemsAreJoinedInOrderImagesSeparate() async throws {
        let (store, _dir) = try makeStore()
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        let a = try await store.insert(textSnapshot("erste Zeile")).item
        let image = try await store.insert(snapshot([(PasteboardTypes.png, makePNG(width: 2, height: 2))])).item
        let b = try await store.insert(textSnapshot("https://example.com")).item
        let service = PasteService(store: store, pasteboard: pasteboard)

        let content = service.content(for: [a.id, image.id, b.id], plainText: false)
        #expect(content.count == 2)
        #expect(content[0].data(for: PasteboardTypes.utf8PlainText) == Data("erste Zeile\nhttps://example.com".utf8))
        #expect(content[1].types == [PasteboardTypes.png])

        #expect(service.copy([a.id, image.id, b.id]))
        #expect(pasteboard.pasteboardItems?.count == 2)
        let marker = pasteboard.string(forType: NSPasteboard.PasteboardType(PasteboardTypes.marker))
        #expect(marker == [a.id, image.id, b.id].map(\.uuidString).joined(separator: "\n"))
        _ = _dir
    }

    @Test func joinedRichTextKeepsFormatting() async throws {
        let (store, _dir) = try makeStore()
        let rich = try await store.insert(snapshot([
            (PasteboardTypes.rtf, rtfData("Fett")), (PasteboardTypes.utf8PlainText, Data("Fett".utf8)),
        ])).item
        let plain = try await store.insert(textSnapshot("normal")).item
        let service = PasteService(store: store, pasteboard: makePasteboard())
        defer { service.pasteboard.releaseGlobally() }
        let content = service.content(for: [rich.id, plain.id], plainText: false)
        let rtf = try #require(content.first?.data(for: PasteboardTypes.rtf))
        #expect(NSAttributedString(rtf: rtf, documentAttributes: nil)?.string == "Fett\nnormal")
        let plainOnly = service.content(for: [rich.id, plain.id], plainText: true)
        #expect(plainOnly.first?.types == [PasteboardTypes.utf8PlainText])
        _ = _dir
    }

    @Test func plainTextKeepsImagesAndFiles() async throws {
        let (store, _dir) = try makeStore()
        let image = try await store.insert(snapshot([(PasteboardTypes.png, makePNG(width: 2, height: 2))])).item
        let service = PasteService(store: store, pasteboard: makePasteboard())
        defer { service.pasteboard.releaseGlobally() }
        #expect(service.content(for: [image.id], plainText: true).first?.types == [PasteboardTypes.png])
        _ = _dir
    }

    @Test func filePromiseTypesAreNotWrittenBack() {
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        let item = PasteboardSnapshot.Item(representations: [
            .init(type: PasteboardTypes.utf8PlainText, data: Data("x".utf8)),
            .init(type: "com.apple.pasteboard.promised-file-url", data: Data("file:///x".utf8)),
        ])
        PasteboardWriter.write([item], markerIDs: [], to: pasteboard)
        let types = pasteboard.types?.map(\.rawValue) ?? []
        #expect(types.contains(PasteboardTypes.utf8PlainText))
        #expect(!types.contains("com.apple.pasteboard.promised-file-url"))
        #expect(!types.contains(PasteboardTypes.marker))
    }

    @Test func pasteOutcomes() async throws {
        let (store, _dir) = try makeStore()
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        let item = try await store.insert(textSnapshot("einfügen")).item
        let service = PasteService(store: store, pasteboard: pasteboard)
        var posted = 0
        service.postKeystroke = { posted += 1; return true }

        service.isAccessibilityTrusted = { false }
        #expect(await service.paste([item.id], plainText: false, mode: .clipboard, delay: .zero) == .copied)
        #expect(await service.paste([item.id], plainText: false, mode: .activeApp, delay: .zero) == .needsAccessibility)
        #expect(posted == 0)

        service.isAccessibilityTrusted = { true }
        #expect(await service.paste([item.id], plainText: true, mode: .activeApp, delay: .zero) == .pasted)
        #expect(posted == 1)
        #expect(pasteboard.string(forType: .string) == "einfügen")

        #expect(await service.paste([UUID()], plainText: false, mode: .activeApp, delay: .zero) == .failed)
        #expect(posted == 1)
        _ = _dir
    }

    @Test func commandVEventHasCleanFlags() throws {
        let events = try #require(DirectPaste.makeCommandVEvents())
        for event in [events.down, events.up] {
            #expect(event.getIntegerValueField(.keyboardEventKeycode) == 9)
            #expect(event.flags.contains(.maskCommand))
            #expect(!event.flags.contains(.maskShift))
            #expect(!event.flags.contains(.maskAlternate))
            #expect(!event.flags.contains(.maskControl))
        }
        #expect(events.down.type == .keyDown)
        #expect(events.up.type == .keyUp)
    }
}
