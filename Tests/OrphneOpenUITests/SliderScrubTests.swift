import CoreGraphics
import Testing
import OrphneOpenUI

// The arithmetic under `TrackingSlider`, which needs no UIKit, so it is checked on every platform.
@Suite struct SliderScrubTests {
    @Test func nearTheTrackAMoveCountsWhole_fartherAwayLess_andNoLessThanATwentieth() {
        #expect(SliderScrub.scale(distance: 0) == 1)
        #expect(SliderScrub.scale(distance: 60) == 1)
        #expect(SliderScrub.scale(distance: -60) == 1)
        #expect(SliderScrub.scale(distance: 120) == 0.25)
        #expect(SliderScrub.scale(distance: 90) > SliderScrub.scale(distance: 160))
        #expect(SliderScrub.scale(distance: 900) == 0.05)
    }

    @Test func fineScrubSlowsProgressively_andNeverJumpsWhenTheTouchComesBackToTheTrack() {
        var scrub = SliderScrub(fraction: 0.5, x: 40)
        scrub.move(x: 50, distance: 59, travel: 100)
        #expect(abs(scrub.fraction - 0.6) < 0.0001)
        // Moving away from the track, with no move along it, changes nothing.
        scrub.move(x: 50, distance: 120, travel: 100)
        #expect(abs(scrub.fraction - 0.6) < 0.0001)
        scrub.move(x: 60, distance: -120, travel: 100)
        #expect(abs(scrub.fraction - 0.625) < 0.0001)
        scrub.move(x: 60, distance: 0, travel: 100)
        #expect(abs(scrub.fraction - 0.625) < 0.0001)
        scrub.move(x: 70, distance: 0, travel: 100)
        #expect(abs(scrub.fraction - 0.725) < 0.0001)
    }

    @Test func theFractionStaysBetweenTheEnds_andASliderWithNoTravelDoesNotMove() {
        var scrub = SliderScrub(fraction: 0.9, x: 0)
        scrub.move(x: 500, distance: 0, travel: 100)
        #expect(scrub.fraction == 1)
        scrub.move(x: -500, distance: 0, travel: 100)
        #expect(scrub.fraction == 0)
        var still = SliderScrub(fraction: 0.3, x: 0)
        still.move(x: 80, distance: 0, travel: 0)
        #expect(still.fraction == 0.3)
        // The next move is measured from where the touch was, even when nothing moved.
        still.move(x: 90, distance: 0, travel: 100)
        #expect(abs(still.fraction - 0.4) < 0.0001)
    }

    @Test func onlyCrossingTheDefaultOrArrivingAtAnEndTicks() {
        func ticks(_ old: Float, _ new: Float) -> Bool { SliderScrub.ticks(from: old, to: new, range: 0...1, resting: 0.5) }
        #expect(ticks(0.4, 0.6))
        #expect(ticks(0.6, 0.5))
        #expect(ticks(0.99, 1))
        #expect(ticks(0.1, 0))
        #expect(!ticks(0, 0))
        #expect(!ticks(0.5, 0.4))
        #expect(!ticks(0.3, 0.4))
    }
}
