import AppKit
import QuartzCore

/// The panel's entrance from below: a damped spring that covers most of the way within 0.1 s and settles with a
/// slight overshoot. Pure, so the curve is unit-tested; `PanelSlideAnimator` drives it per display frame.
enum PanelSlideIn {
    /// Damping ratio below 1: overshoots by about 3 % of the travel, then settles.
    static let dampingRatio = 0.75
    /// Undamped angular frequency in rad/s. Higher is faster.
    static let angularFrequency = 24.0
    /// After this time the panel snaps to its final position; the remaining offset is below half a point.
    static let duration = 0.32
    /// The fade-in is shorter than the movement, so the panel is opaque while it is still moving.
    static let fadeDuration = 0.1

    /// Distance below the final position where the panel starts: a fifth of its height, 40 to 90 pt.
    static func travel(forHeight height: CGFloat) -> CGFloat {
        min(max((height * 0.22).rounded(), 40), 90)
    }

    /// Remaining offset below the final position after `time` seconds (negative while overshooting).
    static func offset(at time: Double, travel: Double) -> Double {
        guard time > 0 else { return travel }
        guard time < duration else { return 0 }
        let zeta = dampingRatio, omega = angularFrequency
        let dampedOmega = omega * (1 - zeta * zeta).squareRoot()
        let envelope = exp(-zeta * omega * time)
        return travel * envelope * (cos(dampedOmega * time) + zeta * omega / dampedOmega * sin(dampedOmega * time))
    }

    /// Alpha after `time` seconds, eased out.
    static func alpha(at time: Double) -> Double {
        let progress = min(max(time / fadeDuration, 0), 1)
        return 1 - (1 - progress) * (1 - progress)
    }
}

/// Moves a window along `PanelSlideIn` with a display link of the window's screen. Only the origin changes, so the
/// content is not laid out again on every frame.
@MainActor
final class PanelSlideAnimator: NSObject {
    private weak var window: NSWindow?
    private var link: CADisplayLink?
    private var start: CFTimeInterval = 0
    private var target: NSPoint = .zero
    private var travel: Double = 0

    var isRunning: Bool { link != nil }

    /// Places `window` below `frame`, transparent, and starts the movement. Call before ordering the window front.
    func slideIn(_ window: NSWindow, to frame: NSRect) {
        stop()
        self.window = window
        target = frame.origin
        travel = Double(PanelSlideIn.travel(forHeight: frame.height))
        window.setFrame(frame.offsetBy(dx: 0, dy: -travel), display: false)
        window.alphaValue = 0
        start = CACurrentMediaTime()
        let link = window.displayLink(target: self, selector: #selector(step(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    /// Ends the movement at the final position.
    func finish() {
        guard let window, link != nil else { return }
        stop()
        window.setFrameOrigin(target)
        window.alphaValue = 1
    }

    /// Ends the movement where it is (the panel is hidden right after).
    func stop() {
        link?.invalidate()
        link = nil
    }

    @objc private func step(_ link: CADisplayLink) {
        guard let window else { stop(); return }
        let time = link.targetTimestamp - start
        guard time < PanelSlideIn.duration else { finish(); return }
        let offset = PanelSlideIn.offset(at: time, travel: travel)
        window.setFrameOrigin(NSPoint(x: target.x, y: target.y - offset))
        window.alphaValue = PanelSlideIn.alpha(at: time)
    }
}
