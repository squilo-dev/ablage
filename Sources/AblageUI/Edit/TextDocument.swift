import AblageCore
import AppKit
import Observation

/// Content of "Text bearbeiten" / "Neuer Texteintrag": rich text in an `NSTextView`.
///
/// While a text view is attached it holds the live content; without one (tests) the document keeps it itself.
@MainActor
@Observable
public final class TextDocument {
    /// True for text that was stored without formatting: it is saved as plain text again unless the user
    /// adds formatting (`TextFormatting.hasFormatting`).
    public let originalWasRich: Bool
    public private(set) var hasChanges = false
    public private(set) var characterCount: Int
    /// Styles of the selection (or typing attributes) for the format bar.
    public private(set) var activeStyles: Set<TextStyle> = []
    /// True when the content is only whitespace.
    public private(set) var isBlank: Bool

    @ObservationIgnored private var baseline: NSAttributedString
    @ObservationIgnored private var detached: NSMutableAttributedString
    @ObservationIgnored weak var textView: NSTextView?
    /// Selection applied when the text view attaches (snapshots).
    @ObservationIgnored var selectionOnAttach: NSRange?

    public init(_ content: NSAttributedString, isRich: Bool) {
        originalWasRich = isRich
        baseline = content
        detached = NSMutableAttributedString(attributedString: content)
        characterCount = content.string.count
        isBlank = content.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Plain text in the editor's base font.
    public convenience init(plain text: String) {
        self.init(NSAttributedString(string: text, attributes: [.font: TextFormatting.baseFont]), isRich: false)
    }

    /// The text of an item: RTFD, RTF or HTML when present, else plain text.
    public static func load(_ item: ClipItem, store: ItemStore) -> TextDocument {
        if let snapshot = store.snapshot(of: item.id), let rich = richText(in: snapshot) {
            return TextDocument(rich, isRich: true)
        }
        return TextDocument(plain: store.plainText(of: item))
    }

    static func richText(in snapshot: PasteboardSnapshot) -> NSAttributedString? {
        let readers: [(String, NSAttributedString.DocumentType)] = [
            (PasteboardTypes.rtfd, .rtfd), (PasteboardTypes.rtf, .rtf), (PasteboardTypes.html, .html),
        ]
        for (type, documentType) in readers {
            guard let data = snapshot.firstData(for: type),
                  let string = try? NSAttributedString(data: data, options: [.documentType: documentType],
                                                       documentAttributes: nil),
                  string.length > 0 else { continue }
            return string
        }
        return nil
    }

    // MARK: Content

    /// The current content (live text view or detached copy).
    public var content: NSAttributedString {
        textView?.attributedString() ?? detached
    }

    /// The pasteboard content to store: plain text, unless the original was rich or formatting was added.
    public func snapshot() -> PasteboardSnapshot {
        let current = content
        if !originalWasRich, !TextFormatting.hasFormatting(current, baseFont: TextFormatting.baseFont) {
            return SnapshotBuilder.text(current.string)
        }
        return SnapshotBuilder.richText(TextFormatting.normalizedForSaving(current))
    }

    /// Replaces the whole content (tests, snapshots).
    public func setContent(_ string: NSAttributedString) {
        if let storage = textView?.textStorage {
            storage.setAttributedString(string)
        } else {
            detached = NSMutableAttributedString(attributedString: string)
        }
        contentDidChange()
    }

    /// Toggles a format bar style: on the selection of the text view, or on all text when detached.
    public func toggle(_ style: TextStyle) {
        if let textView {
            textView.window?.makeFirstResponder(textView)
            TextFormatting.toggle(style, in: textView)
        } else {
            let whole = NSRange(location: 0, length: detached.length)
            let enable = !TextFormatting.isActive(style, in: detached, range: whole, typingAttributes: [:])
            TextFormatting.apply(style, enabled: enable, to: detached, range: whole)
        }
        contentDidChange()
        selectionDidChange()
    }

    // MARK: Text view

    func attach(_ textView: NSTextView) {
        self.textView = textView
        let modified = !detached.isEqual(to: baseline)
        // Font fixing can change attributes on load: the baseline is the original as the view holds it.
        textView.textStorage?.setAttributedString(baseline)
        baseline = NSAttributedString(attributedString: textView.attributedString())
        if modified { textView.textStorage?.setAttributedString(detached) }
        if textView.attributedString().length == 0 || !originalWasRich {
            textView.typingAttributes = [.font: TextFormatting.baseFont]
        }
        if let selection = selectionOnAttach {
            textView.setSelectedRange(selection)
        }
        contentDidChange()
        selectionDidChange()
    }

    func detach(_ textView: NSTextView) {
        guard self.textView === textView else { return }
        detached = NSMutableAttributedString(attributedString: textView.attributedString())
        self.textView = nil
    }

    func contentDidChange() {
        let current = content
        hasChanges = !current.isEqual(to: baseline)
        characterCount = current.string.count
        isBlank = current.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        // Undo and Writing Tools change attributes without a selection change.
        selectionDidChange()
    }

    func selectionDidChange() {
        if let textView, let storage = textView.textStorage {
            activeStyles = TextFormatting.activeStyles(
                in: storage, range: textView.selectedRange(), typingAttributes: textView.typingAttributes
            )
        } else {
            let whole = NSRange(location: 0, length: detached.length)
            activeStyles = TextFormatting.activeStyles(in: detached, range: whole, typingAttributes: [:])
        }
    }

    // MARK: Writing Tools

    /// True when Writing Tools exist on this Mac (Apple Intelligence).
    public static var writingToolsAvailable: Bool { NSWritingToolsCoordinator.isWritingToolsAvailable }

    /// ⇧⌘E or the format bar button: opens Writing Tools for the selection (or the whole text).
    @discardableResult
    public func showWritingTools() -> Bool {
        guard Self.writingToolsAvailable, let textView else { return false }
        textView.window?.makeFirstResponder(textView)
        textView.showWritingTools(nil)
        return true
    }
}
