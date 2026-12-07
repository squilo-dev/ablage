import AblageCore
import CoreGraphics
import Foundation
import Observation

/// Content of "Bild bearbeiten": the decoded image with rotation and background removal.
@MainActor
@Observable
public final class ImageDocument {
    public enum LoadState: Equatable, Sendable { case loading, ready, failed }

    /// What runs in the background (buttons are disabled meanwhile).
    public enum Activity: Equatable, Sendable {
        case rotating, removingBackground, recognizingText

        var message: String {
            switch self {
            case .rotating: "Wird gedreht\u{A0}…"
            case .removingBackground: "Hintergrund wird entfernt\u{A0}…"
            case .recognizingText: "Text wird erkannt\u{A0}…"
            }
        }
    }

    public let itemID: ItemID
    public private(set) var state: LoadState = .loading
    /// The image as it would be saved.
    public private(set) var image: CGImage?
    public private(set) var backgroundRemoved = false
    public private(set) var activity: Activity?
    /// Result line of the last action ("Kein Motiv gefunden." and similar).
    public var message: String?
    /// Net rotation in quarter turns (clockwise positive), modulo 4.
    public private(set) var quarterTurns = 0

    /// The image before "Hintergrund entfernen", rotated along so "wiederherstellen" keeps the rotation.
    @ObservationIgnored private var withBackground: CGImage?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private let source: (@MainActor () -> (type: String, data: Data)?)

    public init(itemID: ItemID, source: @escaping @MainActor () -> (type: String, data: Data)?) {
        self.itemID = itemID
        self.source = source
    }

    public convenience init(_ item: ClipItem, store: ItemStore) {
        self.init(itemID: item.id) { [weak store] in store?.primaryImage(of: item.id) }
    }

    /// Decodes the stored image off the main actor. Calling it again waits for the first load.
    public func load() async {
        if let loadTask { return await loadTask.value }
        guard state == .loading else { return }
        let task = Task { @MainActor in
            guard let (type, data) = source() else {
                state = .failed
                return
            }
            image = await ImageEditing.decodeAsync(data, type: type)
            state = image == nil ? .failed : .ready
        }
        loadTask = task
        await task.value
    }

    public var hasChanges: Bool { quarterTurns != 0 || backgroundRemoved }
    public var isBusy: Bool { activity != nil }

    public var pixelSize: PixelSize? {
        image.map { PixelSize(width: $0.width, height: $0.height) }
    }

    /// "Links drehen" (-1) / "Rechts drehen" (+1).
    public func rotate(clockwise: Bool) async {
        guard let image, activity == nil else { return }
        activity = .rotating
        message = nil
        let turn = clockwise ? 1 : -1
        let rotated = await ImageEditing.rotatedAsync(image, quarterTurns: turn)
        var rotatedBackground: CGImage?
        if let withBackground {
            rotatedBackground = await ImageEditing.rotatedAsync(withBackground, quarterTurns: turn)
        }
        activity = nil
        guard let rotated else { return }
        self.image = rotated
        if withBackground != nil { withBackground = rotatedBackground }
        quarterTurns = ((quarterTurns + turn) % 4 + 4) % 4
    }

    /// "Hintergrund entfernen": keeps only the foreground subjects (Vision).
    public func removeBackground() async {
        guard let image, activity == nil, !backgroundRemoved else { return }
        activity = .removingBackground
        message = nil
        let result: CGImage?
        do {
            result = try await ImageEditing.removingBackground(image)
        } catch {
            result = nil
        }
        activity = nil
        guard let result else {
            message = "Kein Motiv gefunden."
            return
        }
        withBackground = image
        self.image = result
        backgroundRemoved = true
    }

    /// "Hintergrund wiederherstellen".
    public func restoreBackground() {
        guard backgroundRemoved, let withBackground, activity == nil else { return }
        image = withBackground
        self.withBackground = nil
        backgroundRemoved = false
        message = nil
    }

    /// "Text erkennen": the text in the current image, `nil` when there is none.
    public func recognizeText() async -> String? {
        guard let image, activity == nil else { return nil }
        activity = .recognizingText
        message = nil
        let text = (try? await ImageEditing.recognizeText(in: image)) ?? ""
        activity = nil
        if text.isEmpty {
            message = "Kein Text gefunden."
            return nil
        }
        return text
    }

    /// PNG of the current image for saving.
    public func pngData() -> Data? {
        image.flatMap(ImageEditing.pngData)
    }

    /// Test and snapshot hook: sets a finished state without running Vision.
    func setBackgroundRemoved(_ cutout: CGImage) {
        guard let image else { return }
        withBackground = image
        self.image = cutout
        backgroundRemoved = true
    }
}
