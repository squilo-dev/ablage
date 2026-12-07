import AppKit
import Carbon.HIToolbox
import Testing
@testable import AblageCore
@testable import AblageUI

@Suite("Bearbeiten")
@MainActor
struct EditTests {
    private func insert(_ snapshot: PasteboardSnapshot, into store: ItemStore, options: InsertOptions = InsertOptions())
        async throws -> ClipItem {
        try await store.insert(snapshot, options: options).item
    }

    private func panel(_ context: AppContext, list: ItemList = .history) -> PanelModel {
        let model = PanelModel(context: context)
        model.prepareForShow(list: list)
        return model
    }

    /// Waits for work started in a `Task` (save and close, text recognition).
    private func waitUntil(_ timeout: Double = 20, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline { return false }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return true
    }

    private func types(of id: ItemID, in store: ItemStore) -> [String] {
        store.representations(of: id).map(\.type)
    }

    // MARK: Rename

    @Test func renameSavesResetsAndCancels() async throws {
        let (context, dir) = try makeContext()
        let item = try await insert(SnapshotBuilder.text("Hallo"), into: context.store)
        let controller = panel(context).edit

        controller.beginRename(item)
        #expect(controller.renamingItemID == item.id)
        controller.commitRename(item.id, title: "  Gruß  ")
        #expect(controller.renamingItemID == nil)
        #expect(context.store.item(item.id)?.title == "Gruß")
        #expect(context.store.item(item.id)?.displayTitle == "Gruß")

        controller.beginRename(item)
        controller.cancelRename()
        #expect(context.store.item(item.id)?.title == "Gruß")

        // Unchanged title: nothing is written.
        let before = try #require(context.store.item(item.id)).updatedAt
        controller.beginRename(item)
        controller.commitRename(item.id, title: "Gruß")
        #expect(context.store.item(item.id)?.updatedAt == before)

        // Empty resets to the type name.
        controller.beginRename(item)
        controller.commitRename(item.id, title: "   ")
        #expect(context.store.item(item.id)?.title == nil)
        #expect(context.store.item(item.id)?.displayTitle == "Text")

        // A second commit (focus loss after ↩) does nothing.
        controller.commitRename(item.id, title: "Spät")
        #expect(context.store.item(item.id)?.title == nil)
        _ = dir
    }

    @Test func renameKeysThroughThePanel() async throws {
        let (context, dir) = try makeContext()
        _ = try await insert(SnapshotBuilder.text("Eins"), into: context.store)
        let model = panel(context)
        model.perform(.rename)
        #expect(model.edit.renamingItemID == model.ids.first)
        model.perform(.escape)
        #expect(model.edit.renamingItemID == nil)
        #expect(model.isVisible)
        _ = dir
    }

    // MARK: Text

    @Test func plainTextStaysPlainWithoutFormatting() async throws {
        let (context, dir) = try makeContext()
        let item = try await insert(SnapshotBuilder.text("Treffen um 15 Uhr"), into: context.store)
        let session = try #require(panel(context).edit.makeSession(for: item))
        guard case .text(let document) = session.content else { Issue.record("kein Text"); return }
        #expect(!document.originalWasRich)
        #expect(!session.canSave)

        document.setContent(NSAttributedString(string: "Treffen um 16 Uhr 😀", attributes: [.font: TextFormatting.baseFont]))
        #expect(document.hasChanges)
        #expect(session.canSave)
        let saved = await session.save()
        #expect(saved == item.id)

        let updated = try #require(context.store.item(item.id))
        #expect(updated.kind == .text)
        #expect(!updated.isRichText)
        #expect(updated.text == "Treffen um 16 Uhr 😀")
        #expect(updated.charCount == "Treffen um 16 Uhr 😀".count)
        #expect(updated.checksum != item.checksum)
        #expect(!types(of: item.id, in: context.store).contains(PasteboardTypes.rtf))
        _ = dir
    }

    @Test func formattingMakesRichText() async throws {
        let (context, dir) = try makeContext()
        let item = try await insert(SnapshotBuilder.text("Wichtig: morgen"), into: context.store)
        let session = try #require(panel(context).edit.makeSession(for: item))
        guard case .text(let document) = session.content else { Issue.record("kein Text"); return }
        document.toggle(.bold)
        #expect(document.activeStyles.contains(.bold))
        #expect(document.hasChanges)
        #expect(await session.save() == item.id)

        let updated = try #require(context.store.item(item.id))
        #expect(updated.isRichText)
        #expect(updated.text == "Wichtig: morgen")
        // Formatting only: same plain text, same checksum (de-duplication ignores formatting).
        #expect(updated.checksum == item.checksum)
        #expect(types(of: item.id, in: context.store).contains(PasteboardTypes.rtf))
        let snapshot = try #require(context.store.snapshot(of: item.id))
        let rich = try #require(TextDocument.richText(in: snapshot))
        #expect(TextFormatting.isActive(.bold, in: rich, range: NSRange(location: 0, length: rich.length), typingAttributes: [:]))
        _ = dir
    }

    @Test func richTextKeepsFormattingAndDropsDynamicColours() async throws {
        let (context, dir) = try makeContext()
        let source = NSMutableAttributedString(string: "Titel", attributes: [.font: NSFont.boldSystemFont(ofSize: 18)])
        source.append(NSAttributedString(string: " Text", attributes: [.font: NSFont.systemFont(ofSize: 13)]))
        let item = try await insert(SnapshotBuilder.richText(source), into: context.store)
        let session = try #require(panel(context).edit.makeSession(for: item))
        guard case .text(let document) = session.content else { Issue.record("kein Text"); return }
        #expect(document.originalWasRich)
        let edited = NSMutableAttributedString(attributedString: document.content)
        edited.append(NSAttributedString(string: " neu", attributes: [
            .font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.textColor,
        ]))
        document.setContent(edited)
        #expect(await session.save() == item.id)

        let snapshot = try #require(context.store.snapshot(of: item.id))
        let rich = try #require(TextDocument.richText(in: snapshot))
        #expect(rich.string == "Titel Text neu")
        #expect(TextFormatting.isActive(.bold, in: rich, range: NSRange(location: 0, length: 5), typingAttributes: [:]))
        var colours: [NSColor] = []
        rich.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: rich.length)) { value, _, _ in
            if let color = value as? NSColor { colours.append(color) }
        }
        #expect(colours.allSatisfy { ($0.usingColorSpace(.sRGB)?.redComponent ?? 0) < 0.5 })
        _ = dir
    }

    @Test func editedTextCanChangeKind() async throws {
        let (context, dir) = try makeContext()
        let item = try await insert(SnapshotBuilder.text("Notiz"), into: context.store)
        let session = try #require(panel(context).edit.makeSession(for: item))
        guard case .text(let document) = session.content else { Issue.record("kein Text"); return }
        document.setContent(NSAttributedString(string: "https://www.tum.de"))
        #expect(await session.save() == item.id)
        #expect(context.store.item(item.id)?.kind == .link)
        _ = dir
    }

    @Test func blankTextCannotBeSaved() async throws {
        let (context, dir) = try makeContext()
        let item = try await insert(SnapshotBuilder.text("Etwas"), into: context.store)
        let session = try #require(panel(context).edit.makeSession(for: item))
        guard case .text(let document) = session.content else { Issue.record("kein Text"); return }
        document.setContent(NSAttributedString(string: "  \n "))
        #expect(document.hasChanges)
        #expect(!session.canSave)
        #expect(await session.save() == nil)
        #expect(context.store.item(item.id)?.text == "Etwas")
        _ = dir
    }

    // MARK: New text item

    @Test func newTextItemInHistoryIsSelected() async throws {
        let (context, dir) = try makeContext()
        _ = try await insert(SnapshotBuilder.text("Neu"), into: context.store)
        let model = panel(context)
        model.perform(.newItem)
        let session = try #require(model.edit.session)
        #expect(session.kind == .newText)
        #expect(session.title == "Neuer Texteintrag")
        #expect(!session.canSave)
        guard case .text(let document) = session.content else { Issue.record("kein Text"); return }
        // Same text as an existing item: an explicit new item stays a new item.
        document.setContent(NSAttributedString(string: "Neu"))
        session.saveAndClose()
        session.saveAndClose()  // pressed twice: still one new item
        #expect(await waitUntil { model.edit.session == nil })

        #expect(context.store.count(in: .history) == 2)
        let first = try #require(model.ids.first)
        #expect(model.selection == [first])
        #expect(context.store.item(first)?.text == "Neu")
        #expect(context.store.item(first)?.sourceApp == nil)
        _ = dir
    }

    @Test func newTextItemInPinboardStaysOutOfHistory() async throws {
        let (context, dir) = try makeContext()
        let board = try context.store.createPinboard(name: "Arbeit", color: .blue)
        let model = panel(context, list: .pinboard(board.id))
        model.perform(.newItem)
        let session = try #require(model.edit.session)
        #expect(session.targetList == .pinboard(board.id))
        guard case .text(let document) = session.content else { Issue.record("kein Text"); return }
        document.setContent(NSAttributedString(string: "Agenda"))
        document.toggle(.italic)
        let id = try #require(await session.save())
        let item = try #require(context.store.item(id))
        #expect(item.pinboardID == board.id)
        #expect(!item.inHistory)
        #expect(item.isRichText)
        #expect(context.store.count(in: .history) == 0)
        _ = dir
    }

    @Test func newTextItemInDeletedPinboardGoesToHistory() async throws {
        let (context, dir) = try makeContext()
        let controller = panel(context).edit
        let board = try context.store.createPinboard(name: "Weg", color: .red)
        try context.store.deletePinboard(board.id)
        let session = controller.makeNewTextSession(in: .pinboard(board.id))
        #expect(session.targetList == .history)
        _ = dir
    }

    // MARK: Link, colour

    @Test func linkEditUpdatesURLAndTitle() async throws {
        let (context, dir) = try makeContext()
        let item = try await insert(SnapshotBuilder.link(URL(string: "https://www.tum.de")!, title: "TUM"), into: context.store)
        let session = try #require(panel(context).edit.makeSession(for: item))
        #expect(session.title == "Link bearbeiten")
        guard case .link(let document) = session.content else { Issue.record("kein Link"); return }
        #expect(document.address == "https://www.tum.de")
        #expect(document.title == "TUM")
        #expect(!session.canSave)

        document.address = "kein link"
        #expect(!document.isValid)
        #expect(document.validationMessage != nil)
        #expect(!session.canSave)

        document.address = "www.tum.de/studium"
        document.title = "Studium"
        #expect(session.canSave)
        #expect(await session.save() == item.id)
        var updated = try #require(context.store.item(item.id))
        #expect(updated.kind == .link)
        #expect(updated.url?.absoluteString == "https://www.tum.de/studium")
        #expect(updated.linkTitle == "Studium")
        #expect(updated.checksum != item.checksum)

        // Clearing the title with the same URL removes it.
        let second = try #require(panel(context).edit.makeSession(for: updated))
        guard case .link(let again) = second.content else { Issue.record("kein Link"); return }
        again.title = ""
        #expect(await second.save() == item.id)
        updated = try #require(context.store.item(item.id))
        #expect(updated.linkTitle == nil)
        #expect(updated.url?.absoluteString == "https://www.tum.de/studium")
        _ = dir
    }

    @Test func colourEditUpdatesHex() async throws {
        let (context, dir) = try makeContext()
        let item = try await insert(SnapshotBuilder.color(hex: "#FF6B35")!, into: context.store)
        let session = try #require(panel(context).edit.makeSession(for: item))
        #expect(session.title == "Farbe bearbeiten")
        guard case .color(let document) = session.content else { Issue.record("keine Farbe"); return }
        #expect(document.hex == "#FF6B35")
        document.hexText = "zz"
        #expect(!document.isValid)
        #expect(!session.canSave)
        document.hexText = "2a9d8f"
        #expect(document.hex == "#2A9D8F")
        #expect(session.canSave)
        #expect(await session.save() == item.id)
        let updated = try #require(context.store.item(item.id))
        #expect(updated.kind == .color)
        #expect(updated.colorHex == "#2A9D8F")
        _ = dir
    }

    @Test func hsbRoundTrip() {
        for hex in ["#FF6B35", "#2A9D8F", "#000000", "#FFFFFF", "#808080", "#0000FF", "#FF00FF"] {
            let rgb = RGB(hex: hex)!
            #expect(HSB(rgb).rgb.hex == hex)
        }
        let document = ColorDocument(hex: "#FF0000")
        document.setRGB(RGB(red: 0.5, green: 0.5, blue: 0.5))
        #expect(document.hsb.hue == 0)
        document.setHSB(HSB(hue: 0.5, saturation: 1, brightness: 1))
        #expect(document.hexText == "#00FFFF")
        document.hexText = "#00ff00"
        #expect(document.hex == "#00FF00")
        #expect(document.hexText == "#00ff00")
    }

    // MARK: Image

    @Test func imageRotationSavesInPlace() async throws {
        let (context, dir) = try makeContext()
        let item = try await insert(SnapshotBuilder.image(makeTestPNG(width: 300, height: 120)), into: context.store)
        try context.store.setOCRText("", for: item.id)
        let session = try #require(panel(context).edit.makeSession(for: item))
        #expect(session.title == "Bild bearbeiten")
        guard case .image(let document) = session.content else { Issue.record("kein Bild"); return }
        await document.load()
        #expect(document.state == .ready)
        #expect(!session.canSave)

        await document.rotate(clockwise: true)
        #expect(document.pixelSize == PixelSize(width: 120, height: 300))
        #expect(session.canSave)
        await document.rotate(clockwise: false)
        #expect(!document.hasChanges)
        await document.rotate(clockwise: false)
        #expect(await session.save() == item.id)

        let updated = try #require(context.store.item(item.id))
        #expect(updated.imageSize == PixelSize(width: 120, height: 300))
        #expect(updated.thumbnailRef != item.thumbnailRef)
        #expect(updated.checksum != item.checksum)
        #expect(updated.ocrText == nil)  // OCR runs again
        #expect(updated.inHistory)
        _ = dir
    }

    @Test func backgroundRestoreKeepsRotation() async throws {
        let (context, dir) = try makeContext()
        let item = try await insert(SnapshotBuilder.image(makeTestPNG(width: 200, height: 100)), into: context.store)
        let document = ImageDocument(item, store: context.store)
        await document.load()
        let cutout = try #require(document.image)
        document.setBackgroundRemoved(cutout)
        #expect(document.backgroundRemoved && document.hasChanges)
        await document.rotate(clockwise: true)
        document.restoreBackground()
        #expect(!document.backgroundRemoved)
        #expect(document.pixelSize == PixelSize(width: 100, height: 200))
        #expect(document.hasChanges)
        _ = dir
    }

    @Test func recognisedTextBecomesNewItem() async throws {
        let (context, dir) = try makeContext()
        let png = try #require(Self.textPNG("Rechnung Dezember 2026"))
        let image = try await insert(SnapshotBuilder.image(png), into: context.store)
        let model = panel(context)
        let session = try #require(model.edit.makeSession(for: image))
        guard case .image(let document) = session.content else { Issue.record("kein Bild"); return }
        await document.load()
        session.recognizeTextAsNewItem()
        #expect(await waitUntil(120) { session.notice != nil || document.message != nil })
        #expect(context.store.count(in: .history) == 2)
        let first = try #require(model.ids.first)
        #expect(first != image.id)
        #expect(context.store.item(first)?.kind == .text)
        #expect(context.store.item(first)?.text.contains("Rechnung") == true)
        #expect(model.selection == [first])
        _ = dir
    }

    // MARK: Guard and controller

    @Test func unsavedChangesGuard() async throws {
        let (context, dir) = try makeContext()
        let item = try await insert(SnapshotBuilder.text("Original"), into: context.store)
        let controller = panel(context).edit
        controller.edit(item)
        let session = try #require(controller.session)
        guard case .text(let document) = session.content else { Issue.record("kein Text"); return }

        // No changes: closes right away.
        session.requestClose()
        #expect(controller.session == nil)

        controller.edit(item)
        let second = try #require(controller.session)
        guard case .text(let doc2) = second.content else { Issue.record("kein Text"); return }
        doc2.setContent(NSAttributedString(string: "Geändert"))
        second.requestClose()
        #expect(second.isConfirmingClose)
        #expect(controller.session === second)
        second.resolveClose(.cancel)
        #expect(!second.isConfirmingClose)
        #expect(controller.session === second)
        second.requestClose()
        second.resolveClose(.discard)
        #expect(controller.session == nil)
        #expect(context.store.item(item.id)?.text == "Original")

        controller.edit(item)
        let third = try #require(controller.session)
        guard case .text(let doc3) = third.content else { Issue.record("kein Text"); return }
        doc3.setContent(NSAttributedString(string: "Gesichert"))
        third.requestClose()
        third.resolveClose(.save)
        #expect(await waitUntil { controller.session == nil })
        #expect(context.store.item(item.id)?.text == "Gesichert")
        _ = document
        _ = dir
    }

    @Test func blankNewItemClosesWithoutQuestion() async throws {
        let (context, dir) = try makeContext()
        let controller = panel(context).edit
        controller.newTextItem(in: .history)
        let session = try #require(controller.session)
        guard case .text(let document) = session.content else { Issue.record("kein Text"); return }
        document.setContent(NSAttributedString(string: "   "))
        #expect(session.hasChanges && !session.needsConfirmation)
        #expect(session.saveBlocker == "Leerer Text wird nicht gesichert.")
        session.requestClose()
        #expect(controller.session == nil)
        #expect(context.store.count(in: .history) == 0)

        // A link that cannot be saved stays open after "Sichern" in the question, with the reason.
        let link = try await insert(SnapshotBuilder.link(URL(string: "https://example.com")!), into: context.store)
        controller.edit(link)
        let linkSession = try #require(controller.session)
        guard case .link(let linkDocument) = linkSession.content else { Issue.record("kein Link"); return }
        linkDocument.address = "kaputt"
        linkSession.requestClose()
        linkSession.resolveClose(.save)
        #expect(controller.session === linkSession)
        #expect(linkSession.errorMessage == "Nur http-, https- und mailto-Adressen.")
        _ = dir
    }

    @Test func editingAnotherItemAsksFirst() async throws {
        let (context, dir) = try makeContext()
        let first = try await insert(SnapshotBuilder.text("Eins"), into: context.store)
        let second = try await insert(SnapshotBuilder.color(hex: "#112233")!, into: context.store)
        let file = try await insert(SnapshotBuilder.files([URL(fileURLWithPath: "/tmp/x.txt")]), into: context.store)
        let controller = panel(context).edit

        controller.edit(file)
        #expect(controller.session == nil)  // files cannot be edited

        controller.edit(first)
        let session = try #require(controller.session)
        guard case .text(let document) = session.content else { Issue.record("kein Text"); return }
        document.setContent(NSAttributedString(string: "Eins!"))
        controller.edit(second)
        #expect(controller.session === session)
        #expect(session.isConfirmingClose)
        session.resolveClose(.discard)
        #expect(controller.session?.itemID == second.id)
        #expect(controller.session?.kind == .color)
        _ = dir
    }

    // MARK: Duplicate

    @Test func duplicateCreatesACopyInTheList() async throws {
        let (context, dir) = try makeContext()
        let item = try await insert(SnapshotBuilder.text("Vorlage"), into: context.store, options: InsertOptions(title: "Muster"))
        let model = panel(context)
        model.duplicate([item.id])
        #expect(await waitUntil { context.store.count(in: .history) == 2 })
        let copy = try #require(context.store.items(in: .history).first { $0.id != item.id })
        #expect(copy.text == "Vorlage")
        #expect(copy.title == "Muster")
        _ = dir
    }

    // MARK: Keys and formatting

    @Test func editorKeys() {
        func command(_ key: Int, _ modifiers: NSEvent.ModifierFlags = [], kind: EditorKind = .text,
                     prompt: Bool = false, marked: Bool = false) -> EditorCommand? {
            EditorKeyRouter.command(keyCode: UInt16(key), modifiers: modifiers, kind: kind,
                                    isConfirmingClose: prompt, hasMarkedText: marked)
        }
        #expect(command(kVK_ANSI_S, .command) == .save)
        #expect(command(kVK_Return, .command) == .save)
        #expect(command(kVK_Escape) == .close)
        #expect(command(kVK_Escape, marked: true) == nil)
        #expect(command(kVK_ANSI_W, .command) == .close)
        #expect(command(kVK_ANSI_B, .command) == .toggle(.bold))
        #expect(command(kVK_ANSI_I, .command) == .toggle(.italic))
        #expect(command(kVK_ANSI_U, .command) == .toggle(.underline))
        #expect(command(kVK_ANSI_E, [.command, .shift]) == .writingTools)
        #expect(command(kVK_ANSI_E, [.command, .shift], kind: .link) == nil)
        #expect(command(kVK_ANSI_B, .command, kind: .color) == nil)
        #expect(command(kVK_ANSI_Z, .command) == .textEdit(.undo))
        #expect(command(kVK_ANSI_Z, [.command, .shift]) == .textEdit(.redo))
        #expect(command(kVK_ANSI_V, .command, kind: .link) == .textEdit(.paste))
        #expect(command(kVK_Return) == nil)  // new line in the text view
        #expect(command(kVK_ANSI_A) == nil)
        #expect(command(kVK_Return, prompt: true) == .confirmSave)
        #expect(command(kVK_Escape, prompt: true) == .cancelPrompt)
        #expect(command(kVK_ANSI_A, prompt: true) == .swallow)
    }

    @Test func editorKeysFollowTheLayout() {
        // German layout: the key labelled "Z" sits at the US "Y" position.
        let german = KeyboardLayout(character: { code in
            switch Int(code) {
            case kVK_ANSI_Y: "z"
            case kVK_ANSI_Z: "y"
            case kVK_ANSI_Semicolon: "ö"
            default: KeyboardLayout.ansi.character(code)
            }
        })
        #expect(german.usKeyCode(for: UInt16(kVK_ANSI_Y)) == UInt16(kVK_ANSI_Z))
        #expect(german.usKeyCode(for: UInt16(kVK_ANSI_Z)) == UInt16(kVK_ANSI_Y))
        #expect(german.usKeyCode(for: UInt16(kVK_ANSI_B)) == UInt16(kVK_ANSI_B))
        #expect(german.usKeyCode(for: UInt16(kVK_ANSI_Semicolon)) == UInt16(kVK_ANSI_Semicolon))
        #expect(german.usKeyCode(for: UInt16(kVK_Escape)) == UInt16(kVK_Escape))
        #expect(KeyboardLayout.ansi.usKeyCode(for: UInt16(kVK_ANSI_Z)) == UInt16(kVK_ANSI_Z))
        let undo = EditorKeyRouter.command(
            keyCode: german.usKeyCode(for: UInt16(kVK_ANSI_Y)), modifiers: .command, kind: .text,
            isConfirmingClose: false, hasMarkedText: false
        )
        #expect(undo == .textEdit(.undo))
    }

    @Test func formatToggles() {
        let base = TextFormatting.baseFont
        let string = NSMutableAttributedString(string: "eins zwei", attributes: [.font: base])
        let first = NSRange(location: 0, length: 4)
        let whole = NSRange(location: 0, length: string.length)
        for style in TextStyle.allCases {
            #expect(!TextFormatting.isActive(style, in: string, range: first, typingAttributes: [:]))
            TextFormatting.apply(style, enabled: true, to: string, range: first)
            #expect(TextFormatting.isActive(style, in: string, range: first, typingAttributes: [:]))
            #expect(!TextFormatting.isActive(style, in: string, range: whole, typingAttributes: [:]))
        }
        #expect(TextFormatting.hasFormatting(string, baseFont: base))
        for style in TextStyle.allCases {
            TextFormatting.apply(style, enabled: false, to: string, range: whole)
            #expect(!TextFormatting.isActive(style, in: string, range: first, typingAttributes: [:]))
        }
        #expect(!TextFormatting.hasFormatting(string, baseFont: base))

        // Empty selection reads and changes the typing attributes.
        let typing = TextFormatting.typingAttributes([.font: base], applying: .bold, enabled: true)
        #expect(TextFormatting.isActive(.bold, in: string, range: NSRange(location: 2, length: 0), typingAttributes: typing))

        // Dynamic system colours are removed before saving.
        let dynamic = NSAttributedString(string: "x", attributes: [.foregroundColor: NSColor.textColor])
        #expect(TextFormatting.normalizedForSaving(dynamic).attribute(.foregroundColor, at: 0, effectiveRange: nil) == nil)
        let red = NSAttributedString(string: "x", attributes: [.foregroundColor: NSColor.systemRed])
        let savedRed = TextFormatting.normalizedForSaving(red).attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
        #expect(savedRed?.type == .componentBased)

        // Default colours are not formatting, real colours are.
        string.addAttribute(.foregroundColor, value: NSColor.black, range: whole)
        #expect(!TextFormatting.hasFormatting(string, baseFont: base))
        string.addAttribute(.foregroundColor, value: NSColor.systemRed, range: first)
        #expect(TextFormatting.hasFormatting(string, baseFont: base))
    }

    @Test func germanTitles() {
        #expect(EditorKind.text.title == "Text bearbeiten")
        #expect(EditorKind.link.title == "Link bearbeiten")
        #expect(EditorKind.image.title == "Bild bearbeiten")
        #expect(EditorKind.color.title == "Farbe bearbeiten")
        #expect(EditorKind.newText.title == "Neuer Texteintrag")
        #expect(TextStyle.allCases.map(\.title) == ["Fett", "Kursiv", "Unterstrichen", "Durchgestrichen"])
        for text in EditorKind.allTitles + TextStyle.allCases.map(\.help) {
            #expect(!text.contains("—") && !text.contains("–"))
        }
    }

    // MARK: Fixtures

    private func makeTestPNG(width: Int, height: Int) -> Data {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(red: 1, green: 0.8, blue: 0.1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width / 3, height: height))
        return ImageProcessing.pngData(context.makeImage()!)!
    }

    static func textPNG(_ text: String) -> Data? {
        let width = 900, height = 160
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 56, weight: .medium), .foregroundColor: NSColor.black,
        ]).draw(at: CGPoint(x: 30, y: 45))
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage().flatMap(ImageProcessing.pngData)
    }
}

private extension EditorKind {
    static var allTitles: [String] { [EditorKind.text, .newText, .link, .color, .image].map(\.title) }
}

/// Opt-in check of the real editor window (`ABLAGE_LIVE_WINDOW_TESTS=1`): the window is shown briefly without
/// becoming key (it never takes the user's keystrokes); keys are synthetic events sent only to this window.
/// `ABLAGE_LIVE_CAPTURE_DIR=<dir>` also saves a screenshot of the window.
@Suite("Bearbeiten: Fenster (live)",
       .enabled(if: ProcessInfo.processInfo.environment["ABLAGE_LIVE_WINDOW_TESTS"] == "1"))
@MainActor
struct EditorWindowLiveTests {
    private func key(_ window: NSWindow, _ characters: String, code: UInt16, _ modifiers: NSEvent.ModifierFlags = []) {
        let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: characters,
            charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
        )!
        window.sendEvent(event)
    }

    private func spin(_ seconds: Double) async {
        try? await Task.sleep(for: .seconds(seconds))
    }

    @Test func textEditorTakesKeys() async throws {
        _ = NSApplication.shared
        let (context, dir) = try makeContext()
        let item = try await context.store.insert(SnapshotBuilder.text("Hallo")).item
        let model = PanelModel(context: context)
        let session = try #require(model.edit.makeSession(for: item))
        guard case .text(let document) = session.content else { Issue.record("kein Text"); return }
        let controller = EditorWindowController(session: session)
        let window = controller.window
        window.setFrameOrigin(CGPoint(x: 40, y: 40))
        window.orderFrontRegardless()
        await spin(0.4)

        let textView = try #require(document.textView)
        #expect(textView.window === window)
        window.makeFirstResponder(textView)
        textView.setSelectedRange(NSRange(location: 5, length: 0))
        key(window, " ", code: UInt16(kVK_Space))
        key(window, "W", code: UInt16(kVK_ANSI_W), [.shift])
        key(window, "e", code: UInt16(kVK_ANSI_E))
        key(window, "l", code: UInt16(kVK_ANSI_L))
        key(window, "t", code: UInt16(kVK_ANSI_T))
        await spin(0.2)
        #expect(document.content.string == "Hallo Welt")
        #expect(document.hasChanges)
        #expect(session.canSave)

        textView.setSelectedRange(NSRange(location: 0, length: 5))
        key(window, "b", code: UInt16(kVK_ANSI_B), [.command])
        #expect(document.activeStyles.contains(.bold))
        let storage = try #require(textView.textStorage)
        #expect(TextFormatting.isActive(.bold, in: storage, range: NSRange(location: 0, length: 5), typingAttributes: [:]))
        key(window, "z", code: UInt16(kVK_ANSI_Z), [.command])
        await spin(0.1)
        #expect(!TextFormatting.isActive(.bold, in: storage, range: NSRange(location: 0, length: 5), typingAttributes: [:]))
        #expect(!document.activeStyles.contains(.bold))

        key(window, "\u{1b}", code: UInt16(kVK_Escape))
        #expect(session.isConfirmingClose)
        await spin(0.3)
        if let captureDir = ProcessInfo.processInfo.environment["ABLAGE_LIVE_CAPTURE_DIR"] {
            // The theme frame includes the title bar; screencapture needs Screen Recording permission.
            let frameView = try #require(window.contentView?.superview)
            let rep = try #require(frameView.bitmapImageRepForCachingDisplay(in: frameView.bounds))
            frameView.cacheDisplay(in: frameView.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: captureDir + "/editor-live.png"))
        }
        key(window, "\u{1b}", code: UInt16(kVK_Escape))
        #expect(!session.isConfirmingClose)
        controller.close()
        _ = dir
    }

    @Test func otherEditorsRender() async throws {
        _ = NSApplication.shared
        let (context, dir) = try makeContext()
        let store = context.store
        let items = [
            ("link", try await store.insert(SnapshotBuilder.link(URL(string: "https://www.tum.de")!, title: "TUM")).item),
            ("color", try await store.insert(SnapshotBuilder.color(hex: "#2A9D8F")!).item),
            ("image", try await store.insert(SnapshotBuilder.image(SnapshotDrawing.landscape())).item),
        ]
        let model = PanelModel(context: context)
        for (name, item) in items {
            let session = try #require(model.edit.makeSession(for: item))
            let controller = EditorWindowController(session: session)
            controller.window.setFrameOrigin(CGPoint(x: 40, y: 40))
            controller.window.orderFrontRegardless()
            await spin(0.6)
            #expect(controller.window.title == session.title)
            if let captureDir = ProcessInfo.processInfo.environment["ABLAGE_LIVE_CAPTURE_DIR"],
               let frameView = controller.window.contentView?.superview,
               let rep = frameView.bitmapImageRepForCachingDisplay(in: frameView.bounds) {
                frameView.cacheDisplay(in: frameView.bounds, to: rep)
                try rep.representation(using: .png, properties: [:])?
                    .write(to: URL(fileURLWithPath: captureDir + "/editor-live-\(name).png"))
            }
            controller.close()
        }
        _ = dir
    }
}
