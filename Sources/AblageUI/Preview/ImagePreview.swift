import AppKit
import Carbon.HIToolbox
import Observation
import SwiftUI

/// Zoom of the image preview: pinch (built into `NSScrollView`), ⌘+ / ⌘− / ⌘0 and the header buttons.
@MainActor
@Observable
final class PreviewZoom {
    enum Command: Equatable, Sendable { case zoomIn, zoomOut, fit }

    static let step: CGFloat = 1.25
    static let range: ClosedRange<CGFloat> = 0.05...16

    /// Current magnification (1 = actual size).
    private(set) var magnification: CGFloat = 1
    /// True while the image is fitted to the window (follows window resizes).
    private(set) var isFitted = true
    @ObservationIgnored weak var scrollView: NSScrollView?

    func reset() {
        magnification = 1
        isFitted = true
    }

    func perform(_ command: Command) {
        guard let scrollView else { return }
        switch command {
        case .zoomIn: set(scrollView.magnification * Self.step, in: scrollView)
        case .zoomOut: set(scrollView.magnification / Self.step, in: scrollView)
        case .fit: fit()
        }
    }

    /// Fits the image into the visible area; small images stay at actual size.
    func fit() {
        guard let scrollView, let document = scrollView.documentView else { return }
        let available = scrollView.contentSize
        let size = document.frame.size
        guard size.width > 0, size.height > 0, available.width > 0, available.height > 0 else { return }
        let value = min(1, available.width / size.width, available.height / size.height)
        scrollView.magnification = Self.range.clamp(value)
        update(magnification: scrollView.magnification, fitted: true)
    }

    private func set(_ value: CGFloat, in scrollView: NSScrollView) {
        let clipBounds = scrollView.contentView.bounds
        scrollView.setMagnification(Self.range.clamp(value), centeredAt: CGPoint(x: clipBounds.midX, y: clipBounds.midY))
        update(magnification: scrollView.magnification, fitted: false)
    }

    /// Called after a pinch.
    func didMagnify() {
        guard let scrollView else { return }
        update(magnification: scrollView.magnification, fitted: false)
    }

    /// Writes only real changes, so layout passes do not invalidate SwiftUI views.
    private func update(magnification value: CGFloat, fitted: Bool) {
        if abs(magnification - value) > 0.0001 { magnification = value }
        if isFitted != fitted { isFitted = fitted }
    }

    /// "120 %"
    var percentText: String { "\(Int((magnification * 100).rounded())) %" }

    /// ⌘+ (also ⌘= and ⇧⌘+), ⌘−, ⌘0; also on the number pad.
    static func command(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, characters: String?) -> Command? {
        let mods = modifiers.intersection([.command, .option, .control, .shift])
        guard mods == .command || mods == [.command, .shift] else { return nil }
        switch Int(keyCode) {
        case kVK_ANSI_KeypadPlus: return .zoomIn
        case kVK_ANSI_KeypadMinus: return .zoomOut
        case kVK_ANSI_Keypad0: return .fit
        default: break
        }
        switch characters {
        case "+", "=": return .zoomIn
        case "-": return .zoomOut
        case "0": return mods == .command ? .fit : nil
        default: return nil
        }
    }
}

extension ClosedRange where Bound == CGFloat {
    func clamp(_ value: CGFloat) -> CGFloat { Swift.min(Swift.max(value, lowerBound), upperBound) }
}

/// Image in a zoomable scroll view, fitted on open.
struct ImagePreview: NSViewRepresentable {
    var image: NSImage
    var zoom: PreviewZoom

    func makeNSView(context: Context) -> ZoomScrollView {
        let scrollView = ZoomScrollView()
        scrollView.contentView = CenteringClipView()
        scrollView.allowsMagnification = true
        scrollView.minMagnification = PreviewZoom.range.lowerBound
        scrollView.maxMagnification = PreviewZoom.range.upperBound
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.drawsBackground = false
        scrollView.contentView.drawsBackground = false
        scrollView.zoom = zoom
        let imageView = NSImageView()
        imageView.imageScaling = .scaleAxesIndependently
        imageView.imageFrameStyle = .none
        imageView.animates = true
        scrollView.documentView = imageView
        zoom.scrollView = scrollView
        apply(image, to: scrollView)
        return scrollView
    }

    func updateNSView(_ scrollView: ZoomScrollView, context: Context) {
        scrollView.zoom = zoom
        zoom.scrollView = scrollView
        guard let imageView = scrollView.documentView as? NSImageView, imageView.image !== image else { return }
        apply(image, to: scrollView)
    }

    private func apply(_ image: NSImage, to scrollView: ZoomScrollView) {
        guard let imageView = scrollView.documentView as? NSImageView else { return }
        imageView.image = image
        imageView.frame = CGRect(origin: .zero, size: image.size)
        scrollView.needsFit = true
        scrollView.needsLayout = true
    }
}

/// Scroll view that fits the image on its first layout and while the zoom is "fitted" (window resizes).
final class ZoomScrollView: NSScrollView {
    weak var zoom: PreviewZoom?
    var needsFit = true

    override func layout() {
        super.layout()
        if needsFit || zoom?.isFitted == true {
            needsFit = false
            zoom?.fit()
        }
    }

    override func magnify(with event: NSEvent) {
        super.magnify(with: event)
        zoom?.didMagnify()
    }
}

/// Keeps the document centred when it is smaller than the visible area.
final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposedBounds)
        guard let document = documentView else { return rect }
        let frame = document.frame
        if rect.width > frame.width { rect.origin.x = (frame.width - rect.width) / 2 }
        if rect.height > frame.height { rect.origin.y = (frame.height - rect.height) / 2 }
        return rect
    }
}
