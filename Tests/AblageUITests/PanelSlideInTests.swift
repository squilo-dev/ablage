import Foundation
import Testing
@testable import AblageUI

/// The panel's spring entrance: fast start, small overshoot, settled within its duration.
@Suite("Panel einblenden")
struct PanelSlideInTests {
    @Test func travelScalesWithHeightWithinBounds() {
        #expect(PanelSlideIn.travel(forHeight: 100) == 40)
        #expect(PanelSlideIn.travel(forHeight: 300) == 66)
        #expect(PanelSlideIn.travel(forHeight: 900) == 90)
    }

    @Test func startsBelowAndEndsInPlace() {
        #expect(PanelSlideIn.offset(at: 0, travel: 90) == 90)
        #expect(PanelSlideIn.offset(at: PanelSlideIn.duration, travel: 90) == 0)
        let justBefore = PanelSlideIn.offset(at: PanelSlideIn.duration - 0.001, travel: 90)
        #expect(abs(justBefore) < 0.5)
    }

    @Test func coversMostOfTheWayQuickly() {
        // Not slower than the old 0.16 s ease-out: 80 % of the way after 0.1 s.
        #expect(PanelSlideIn.offset(at: 0.1, travel: 90) < 0.2 * 90)
        // Still moving at 0.05 s, so the entrance is visible.
        #expect(PanelSlideIn.offset(at: 0.05, travel: 90) > 0.3 * 90)
    }

    @Test func overshootIsSmall() {
        let samples = stride(from: 0.0, through: PanelSlideIn.duration, by: 1.0 / 240)
            .map { PanelSlideIn.offset(at: $0, travel: 90) }
        let overshoot = -(samples.min() ?? 0)
        #expect(overshoot > 1)
        #expect(overshoot < 0.04 * 90)
    }

    @Test func fadeEndsBeforeTheMovement() {
        #expect(PanelSlideIn.alpha(at: 0) == 0)
        #expect(PanelSlideIn.alpha(at: PanelSlideIn.fadeDuration) == 1)
        #expect(PanelSlideIn.alpha(at: PanelSlideIn.fadeDuration / 2) > 0.5)
        #expect(PanelSlideIn.fadeDuration < PanelSlideIn.duration)
    }
}
