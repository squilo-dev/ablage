import AppKit
import Testing
@testable import AblageCore

@Suite("Klassifizierung")
struct ClassifierTests {
    struct TextCase: CustomTestStringConvertible, Sendable {
        let input: String
        let kind: ItemKind
        let color: String?
        var testDescription: String { "\(input.debugDescription) → \(kind)" }
    }

    static let textCases: [TextCase] = [
        .init(input: "Hallo", kind: .text, color: nil),
        .init(input: "#1A2B3C", kind: .color, color: "#1A2B3C"),
        .init(input: "1a2b3c", kind: .color, color: "#1A2B3C"),
        .init(input: "#123456", kind: .color, color: "#123456"),
        .init(input: "abcdef", kind: .color, color: "#ABCDEF"),
        .init(input: " #abcdef \n", kind: .color, color: "#ABCDEF"),
        .init(input: "123456", kind: .text, color: nil),
        .init(input: "#FFF", kind: .text, color: nil),
        .init(input: "#1A2B3C4D", kind: .text, color: nil),
        .init(input: "1A2B3G", kind: .text, color: nil),
        .init(input: "rgb(1, 2, 3)", kind: .text, color: nil),
        .init(input: "red", kind: .text, color: nil),
        .init(input: "Farbe #1A2B3C hier", kind: .text, color: nil),
        .init(input: "#１２３ＡＢＣ", kind: .text, color: nil),
        .init(input: "https://example.com/pfad?x=1", kind: .link, color: nil),
        .init(input: "  http://example.com  ", kind: .link, color: nil),
        .init(input: "mailto:jonas@example.com", kind: .link, color: nil),
        .init(input: "https://example.com und mehr", kind: .text, color: nil),
        .init(input: "www.example.com", kind: .text, color: nil),
        .init(input: "ftp://example.com", kind: .text, color: nil),
        .init(input: "https://", kind: .text, color: nil),
        .init(input: "mailto:", kind: .text, color: nil),
    ]

    @Test("Textregeln", arguments: textCases)
    func textRules(_ testCase: TextCase) {
        let c = ContentClassifier.classify(textSnapshot(testCase.input))
        #expect(c.kind == testCase.kind)
        #expect(c.colorHex == testCase.color)
    }

    @Test func colorRuleFunction() {
        #expect(ContentClassifier.colorHex(fromText: "#aBc123") == "#ABC123")
        #expect(ContentClassifier.colorHex(fromText: "000000") == nil)
        #expect(ContentClassifier.colorHex(fromText: "#000000") == "#000000")
    }

    @Test func linkKeepsURLAndTitle() {
        let url = "https://example.com/a"
        let c = ContentClassifier.classify(snapshot([
            (PasteboardTypes.url, Data(url.utf8)),
            (PasteboardTypes.urlName, Data("Beispiel".utf8)),
            (PasteboardTypes.utf8PlainText, Data(url.utf8)),
        ]))
        #expect(c.kind == .link)
        #expect(c.url?.absoluteString == url)
        #expect(c.linkTitle == "Beispiel")
    }

    @Test func urlTypeWithoutTextIsLink() {
        let c = ContentClassifier.classify(snapshot([(PasteboardTypes.url, Data("https://example.org".utf8))]))
        #expect(c.kind == .link)
        #expect(c.text == "https://example.org")
    }

    @Test func fileURLsWinOverImageData() {
        let fileURL = URL(fileURLWithPath: "/tmp/Bild.png")
        let s = PasteboardSnapshot(items: [
            .init(representations: [
                .init(type: PasteboardTypes.fileURL, data: Data(fileURL.absoluteString.utf8)),
                .init(type: PasteboardTypes.tiff, data: makePNG(width: 4, height: 4)),
                .init(type: PasteboardTypes.utf8PlainText, data: Data("Bild.png".utf8)),
            ]),
            .init(representations: [
                .init(type: PasteboardTypes.fileURL, data: Data(URL(fileURLWithPath: "/tmp/Zwei.txt").absoluteString.utf8)),
            ]),
        ])
        let c = ContentClassifier.classify(s)
        #expect(c.kind == .file)
        #expect(c.fileURLs.map(\.lastPathComponent) == ["Bild.png", "Zwei.txt"])
        #expect(c.text == "/tmp/Bild.png\n/tmp/Zwei.txt")
    }

    @Test func imageOnly() {
        let c = ContentClassifier.classify(snapshot([(PasteboardTypes.png, makePNG(width: 8, height: 8))]))
        #expect(c.kind == .image)
        #expect(c.imageType == PasteboardTypes.png)
        #expect(c.text.isEmpty)
    }

    @Test func pdfOnlyIsImage() {
        let c = ContentClassifier.classify(snapshot([(PasteboardTypes.pdf, makePDF(width: 100, height: 50))]))
        #expect(c.kind == .image)
    }

    @Test func textWithImageIsText() {
        // Word and Keynote put PDF/PNG next to the text; that is still a text copy.
        let c = ContentClassifier.classify(snapshot([
            (PasteboardTypes.rtf, rtfData("Absatz")),
            (PasteboardTypes.utf8PlainText, Data("Absatz".utf8)),
            (PasteboardTypes.png, makePNG(width: 8, height: 8)),
        ]))
        #expect(c.kind == .text)
        #expect(c.isRichText)
        #expect(c.charCount == 6)
    }

    @Test func whitespaceWithImageIsImage() {
        let c = ContentClassifier.classify(snapshot([
            (PasteboardTypes.utf8PlainText, Data("  \n".utf8)),
            (PasteboardTypes.png, makePNG(width: 8, height: 8)),
        ]))
        #expect(c.kind == .image)
    }

    @Test func archivedNSColor() throws {
        let color = NSColor(srgbRed: 0.2, green: 0.4, blue: 0.6, alpha: 1)
        let data = try NSKeyedArchiver.archivedData(withRootObject: color, requiringSecureCoding: true)
        let c = ContentClassifier.classify(snapshot([(PasteboardTypes.color, data)]))
        #expect(c.kind == .color)
        #expect(c.colorHex == "#336699")
    }

    @Test func rtfOnlyExtractsText() {
        let c = ContentClassifier.classify(snapshot([(PasteboardTypes.rtf, rtfData("Nur RTF"))]))
        #expect(c.kind == .text)
        #expect(c.isRichText)
        #expect(c.text == "Nur RTF")
    }

    @Test func htmlOnlyExtractsText() {
        let c = ContentClassifier.classify(snapshot([(PasteboardTypes.html, Data("<p><b>Fett</b> &amp; klar</p>".utf8))]))
        #expect(c.kind == .text)
        #expect(c.isRichText)
        #expect(c.text == "Fett & klar")
    }

    @Test func unknownTypeIsTextWithoutPreview() {
        let c = ContentClassifier.classify(snapshot([("com.example.private", Data([1, 2, 3]))]))
        #expect(c.kind == .text)
        #expect(c.text.isEmpty)
        #expect(!c.checksum.isEmpty)
    }

    @Test func checksumIgnoresFormattingForText() {
        let plain = ContentClassifier.classify(textSnapshot("Gleich"))
        let rich = ContentClassifier.classify(snapshot([
            (PasteboardTypes.rtf, rtfData("Gleich")),
            (PasteboardTypes.utf8PlainText, Data("Gleich".utf8)),
        ]))
        #expect(plain.checksum == rich.checksum)
        #expect(plain.checksum != ContentClassifier.classify(textSnapshot("Anders")).checksum)
    }

    @Test func longTextIsCappedButCounted() {
        let long = String(repeating: "a", count: ContentClassifier.maxStoredTextLength + 10)
        let c = ContentClassifier.classify(textSnapshot(long))
        #expect(c.text.count == ContentClassifier.maxStoredTextLength)
        #expect(c.charCount == ContentClassifier.maxStoredTextLength + 10)
    }

    @Test func charCountCountsGraphemes() {
        #expect(ContentClassifier.classify(textSnapshot("Grüße 👋🏽")).charCount == 7)
    }
}
