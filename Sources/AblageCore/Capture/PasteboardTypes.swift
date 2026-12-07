import Foundation
import UniformTypeIdentifiers

/// Pasteboard type identifiers used by capture, classification and pasting.
public enum PasteboardTypes {
    /// Private marker Ablage adds to everything it writes. Payload: item ids (UUID strings), one per line.
    public static let marker = "local.ablage.item-id"
    /// Set by macOS on content that came from another device through Universal Clipboard.
    public static let remoteClipboard = "com.apple.is-remote-clipboard"

    public static let utf8PlainText = "public.utf8-plain-text"
    public static let utf16PlainText = "public.utf16-plain-text"
    public static let utf16ExternalPlainText = "public.utf16-external-plain-text"
    public static let plainText = "public.plain-text"
    public static let rtf = "public.rtf"
    public static let rtfd = "com.apple.flat-rtfd"
    public static let html = "public.html"
    public static let webArchive = "com.apple.webarchive"
    public static let url = "public.url"
    public static let urlName = "public.url-name"
    public static let fileURL = "public.file-url"
    public static let legacyFilenames = "NSFilenamesPboardType"
    public static let color = "com.apple.cocoa.pasteboard.color"
    public static let png = "public.png"
    public static let tiff = "public.tiff"
    public static let jpeg = "public.jpeg"
    public static let heic = "public.heic"
    public static let pdf = "com.adobe.pdf"

    /// Types that carry rich text.
    public static let richTextTypes: Set<String> = [rtf, rtfd, html, webArchive]

    /// Image types in order of preference for thumbnails and checksums.
    public static let preferredImageTypes = [png, tiff, jpeg, heic, "public.heif", "com.compuserve.gif",
                                             "org.webmproject.webp", "com.microsoft.bmp", pdf]

    /// True for image data types (raster images and PDF).
    public static func isImageType(_ type: String) -> Bool {
        if type == pdf { return true }
        guard !type.hasPrefix("dyn."), let ut = UTType(type) else { return false }
        return ut.conforms(to: .image)
    }

    /// Types that describe file promises. They are stored but not written back,
    /// because nobody would be able to fulfil the promise.
    public static let promiseTypes: Set<String> = [
        "com.apple.NSFilePromiseItemMetaData",
        "com.apple.pasteboard.promised-file-url",
        "com.apple.pasteboard.promised-file-content-type",
        "com.apple.pasteboard.promised-suggested-file-name",
        "com.apple.pasteboard.promised-file-name",
        "Apple files promise pasteboard type",
        "NSPromiseContentsPboardType",
    ]

    /// Types that are only markers of where content came from. They are not stored and never written back:
    /// written back, the Universal Clipboard flag would mark Ablage's own write as remote.
    public static let originFlags: Set<String> = [marker, remoteClipboard]

    /// True for types `PasteboardWriter` puts back on the pasteboard.
    public static func isWrittenBack(_ type: String) -> Bool {
        !promiseTypes.contains(type) && !originFlags.contains(type)
    }

    /// Text types macOS derives from `public.utf8-plain-text` (or RTF) on request. When an item has
    /// UTF-8 text they carry nothing new, and reading them could wait for a slow app a second time.
    /// Pasting the UTF-8 text back lets macOS derive them again.
    static let derivedTextTypes: Set<String> = [utf16ExternalPlainText, utf16PlainText]

    /// Secondary types read first across all items, so a timeout still leaves the most useful data.
    static let readPriority: [String] = [
        utf8PlainText, fileURL, url, urlName, color, rtf, html, png, tiff, jpeg, pdf, rtfd,
    ]
}
