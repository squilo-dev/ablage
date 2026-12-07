import AppKit

/// The four styles of the text editor's format bar (SPEC §7).
public enum TextStyle: String, CaseIterable, Sendable {
    case bold, italic, underline, strikethrough

    public var title: String {
        switch self {
        case .bold: "Fett"
        case .italic: "Kursiv"
        case .underline: "Unterstrichen"
        case .strikethrough: "Durchgestrichen"
        }
    }

    var symbol: String {
        switch self {
        case .bold: "bold"
        case .italic: "italic"
        case .underline: "underline"
        case .strikethrough: "strikethrough"
        }
    }

    /// ⌘B, ⌘I, ⌘U; strikethrough has no standard shortcut.
    var shortcut: String? {
        switch self {
        case .bold: "⌘B"
        case .italic: "⌘I"
        case .underline: "⌘U"
        case .strikethrough: nil
        }
    }

    var help: String { shortcut.map { "\(title) (\($0))" } ?? title }
}

/// Applying and reading the format bar styles on attributed strings. Pure, so it is unit-tested.
@MainActor
enum TextFormatting {
    /// Font of new and plain text in the editor.
    static var baseFont: NSFont { NSFont(name: "Helvetica Neue", size: 13) ?? .systemFont(ofSize: 13) }

    /// True when the whole range has the style. An empty range reads the typing attributes.
    static func isActive(_ style: TextStyle, in string: NSAttributedString, range: NSRange,
                         typingAttributes: [NSAttributedString.Key: Any]) -> Bool {
        let range = clamped(range, length: string.length)
        if range.length == 0 { return has(style, typingAttributes) }
        var all = true
        string.enumerateAttributes(in: range) { attributes, _, stop in
            if !has(style, attributes) {
                all = false
                stop.pointee = true
            }
        }
        return all
    }

    static func activeStyles(in string: NSAttributedString, range: NSRange,
                             typingAttributes: [NSAttributedString.Key: Any]) -> Set<TextStyle> {
        Set(TextStyle.allCases.filter { isActive($0, in: string, range: range, typingAttributes: typingAttributes) })
    }

    /// Adds or removes the style on the range.
    static func apply(_ style: TextStyle, enabled: Bool, to string: NSMutableAttributedString, range: NSRange) {
        let range = clamped(range, length: string.length)
        guard range.length > 0 else { return }
        switch style {
        case .bold, .italic:
            var runs: [(NSRange, NSFont)] = []
            string.enumerateAttribute(.font, in: range) { value, runRange, _ in
                runs.append((runRange, (value as? NSFont) ?? baseFont))
            }
            for (runRange, font) in runs {
                string.addAttribute(.font, value: converted(font, style, enabled: enabled), range: runRange)
            }
        case .underline, .strikethrough:
            let key: NSAttributedString.Key = style == .underline ? .underlineStyle : .strikethroughStyle
            if enabled {
                string.addAttribute(key, value: NSUnderlineStyle.single.rawValue, range: range)
            } else {
                string.removeAttribute(key, range: range)
            }
        }
    }

    /// Typing attributes with the style added or removed (empty selection).
    static func typingAttributes(_ attributes: [NSAttributedString.Key: Any], applying style: TextStyle,
                                 enabled: Bool) -> [NSAttributedString.Key: Any] {
        var result = attributes
        switch style {
        case .bold, .italic:
            result[.font] = converted((attributes[.font] as? NSFont) ?? baseFont, style, enabled: enabled)
        case .underline:
            result[.underlineStyle] = enabled ? NSUnderlineStyle.single.rawValue : nil
        case .strikethrough:
            result[.strikethroughStyle] = enabled ? NSUnderlineStyle.single.rawValue : nil
        }
        return result
    }

    /// Toggles the style on the selection of a live text view, with undo.
    static func toggle(_ style: TextStyle, in textView: NSTextView) {
        guard let storage = textView.textStorage else { return }
        let range = textView.selectedRange()
        let enable = !isActive(style, in: storage, range: range, typingAttributes: textView.typingAttributes)
        if range.length == 0 {
            textView.typingAttributes = typingAttributes(textView.typingAttributes, applying: style, enabled: enable)
            return
        }
        guard textView.shouldChangeText(in: range, replacementString: nil) else { return }
        storage.beginEditing()
        apply(style, enabled: enable, to: storage, range: range)
        storage.endEditing()
        textView.didChangeText()
        textView.setSelectedRange(range)
    }

    /// True when text that started as plain text now carries formatting worth keeping as rich text:
    /// bold, italic, underline, strikethrough, another size, links, attachments or real colours.
    /// Font substitution (emoji, other scripts) and the default text colour do not count.
    static func hasFormatting(_ string: NSAttributedString, baseFont: NSFont) -> Bool {
        var found = false
        string.enumerateAttributes(in: NSRange(location: 0, length: string.length)) { attributes, _, stop in
            if has(.bold, attributes) || has(.italic, attributes) || has(.underline, attributes)
                || has(.strikethrough, attributes) || attributes[.link] != nil || attributes[.attachment] != nil
                || attributes[.backgroundColor] != nil {
                found = true
            } else if let color = attributes[.foregroundColor] as? NSColor, !isDefaultTextColor(color) {
                found = true
            } else if let font = attributes[.font] as? NSFont, abs(font.pointSize - baseFont.pointSize) > 0.01 {
                found = true
            }
            if found { stop.pointee = true }
        }
        return found
    }

    /// Prepares text for saving: dynamic system colours would be stored resolved for the current appearance
    /// (white text in dark mode). The default text colours are removed (pastes as the target's default),
    /// other system colours are stored as they look in light mode.
    static func normalizedForSaving(_ string: NSAttributedString) -> NSAttributedString {
        let result = NSMutableAttributedString(attributedString: string)
        let whole = NSRange(location: 0, length: result.length)
        var changes: [(NSRange, NSColor?)] = []
        result.enumerateAttribute(.foregroundColor, in: whole) { value, range, _ in
            guard let color = value as? NSColor, color.type == .catalog else { return }
            changes.append((range, isDefaultTextColor(color) ? nil : resolvedForLightMode(color)))
        }
        for (range, color) in changes {
            if let color {
                result.addAttribute(.foregroundColor, value: color, range: range)
            } else {
                result.removeAttribute(.foregroundColor, range: range)
            }
        }
        return result
    }

    private static let defaultColorNames: Set<String> = [
        "textColor", "labelColor", "controlTextColor", "selectedTextColor", "headerTextColor",
    ]

    /// The system text colours and plain black.
    static func isDefaultTextColor(_ color: NSColor) -> Bool {
        if color.type == .catalog { return defaultColorNames.contains(color.colorNameComponent) }
        guard let rgb = color.usingColorSpace(.sRGB) else { return false }
        return rgb.redComponent < 0.01 && rgb.greenComponent < 0.01 && rgb.blueComponent < 0.01
    }

    private static func resolvedForLightMode(_ color: NSColor) -> NSColor? {
        var resolved: NSColor?
        NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance {
            resolved = color.usingColorSpace(.sRGB)
        }
        return resolved
    }

    // MARK: Helpers

    private static func has(_ style: TextStyle, _ attributes: [NSAttributedString.Key: Any]) -> Bool {
        switch style {
        case .bold: return traits(attributes).contains(.bold)
        case .italic: return traits(attributes).contains(.italic)
        case .underline: return ((attributes[.underlineStyle] as? Int) ?? 0) != 0
        case .strikethrough: return ((attributes[.strikethroughStyle] as? Int) ?? 0) != 0
        }
    }

    private static func traits(_ attributes: [NSAttributedString.Key: Any]) -> NSFontDescriptor.SymbolicTraits {
        ((attributes[.font] as? NSFont) ?? baseFont).fontDescriptor.symbolicTraits
    }

    private static func converted(_ font: NSFont, _ style: TextStyle, enabled: Bool) -> NSFont {
        let trait: NSFontTraitMask = style == .bold ? .boldFontMask : .italicFontMask
        let manager = NSFontManager.shared
        let result = enabled ? manager.convert(font, toHaveTrait: trait) : manager.convert(font, toNotHaveTrait: trait)
        // Fonts without an italic face (system font): fall back to a slanted descriptor.
        if style == .italic, enabled, !result.fontDescriptor.symbolicTraits.contains(.italic) {
            let descriptor = font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(.italic))
            return NSFont(descriptor: descriptor, size: font.pointSize) ?? result
        }
        return result
    }

    private static func clamped(_ range: NSRange, length: Int) -> NSRange {
        let location = min(max(range.location, 0), length)
        return NSRange(location: location, length: min(max(range.length, 0), length - location))
    }
}
