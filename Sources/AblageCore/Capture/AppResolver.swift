import AppKit

/// Resolves source apps: name, icon PNG and header colour, cached in the `apps` table.
@MainActor
public final class AppResolver {
    public let store: ItemStore
    private var inFlight: Set<String> = []
    /// Apps already processed in this session (also those without a loadable icon).
    private var attempted: Set<String> = []

    /// Icon size stored in the database (pixels).
    public nonisolated static let iconPixelSize = 128

    public init(store: ItemStore) {
        self.store = store
    }

    /// The frontmost application right now, as a source app. Nil for processes without bundle id.
    public static func frontmostSourceApp() -> SourceApp? {
        NSWorkspace.shared.frontmostApplication.flatMap(sourceApp(for:))
    }

    public static func sourceApp(for app: NSRunningApplication) -> SourceApp? {
        guard let bundleID = app.bundleIdentifier else { return nil }
        return SourceApp(bundleID: bundleID, name: app.localizedName ?? bundleID, bundleURL: app.bundleURL)
    }

    /// Makes sure the `apps` table has an entry with icon and header colour for `source`.
    /// Does nothing when the app is already cached with an icon. Icon processing runs off the main actor.
    public func ensureInfo(for source: SourceApp) async {
        let bundleID = source.bundleID
        if let existing = store.app(bundleID), existing.iconPNG != nil { return }
        guard !inFlight.contains(bundleID), !attempted.contains(bundleID) else { return }
        inFlight.insert(bundleID)
        defer {
            inFlight.remove(bundleID)
            attempted.insert(bundleID)
        }

        let bundleURL = source.bundleURL ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        var image: CGImage?
        if let bundleURL {
            let icon = NSWorkspace.shared.icon(forFile: bundleURL.path)
            var rect = NSRect(x: 0, y: 0, width: Self.iconPixelSize, height: Self.iconPixelSize)
            image = icon.cgImage(forProposedRect: &rect, context: nil, hints: nil)
        }
        let processed = await Self.process(image.map(ImageBox.init))
        let name = source.name.isEmpty ? (store.app(bundleID)?.name ?? bundleID) : source.name
        do {
            try store.upsertApp(AppInfo(
                bundleID: bundleID, name: name, iconPNG: processed.png, headerColorHex: processed.color
            ))
        } catch {
            store.logError(error, "AppResolver.ensureInfo")
        }
    }

    /// Scales the icon to `iconPixelSize`, encodes PNG and computes the header colour.
    @concurrent
    nonisolated static func process(_ box: ImageBox?) async -> (png: Data?, color: String?) {
        guard let image = box?.image else { return (nil, nil) }
        let side = iconPixelSize
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return (nil, nil) }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let scaled = context.makeImage() else { return (nil, nil) }
        return (ImageProcessing.pngData(scaled), IconColor.dominantColorHex(of: scaled))
    }
}

/// Carries an immutable CGImage across isolation boundaries.
struct ImageBox: @unchecked Sendable {
    let image: CGImage
}
