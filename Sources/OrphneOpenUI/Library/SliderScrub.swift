import CoreGraphics

/// A slider's scrub: horizontal travel moves the value at the normal rate near the track, and more finely the
/// farther the touch is above or below it. The touch's absolute x is never mapped back to a value, so the value does
/// not jump when the touch moves away from the track or comes back. Pure arithmetic, with no UIKit: `TrackingSlider`
/// drives it on iOS.
public struct SliderScrub: Sendable {
    /// How much of a horizontal move counts `distance` points above or below the track's middle: all of it through
    /// 60 pt, a quarter at 120 pt, and never less than a twentieth.
    public static func scale(distance: CGFloat) -> CGFloat {
        // Full speed through 60 pt, 1/4 at 120 pt, down to 1/20 for long throws.
        let ratio = max(1, abs(distance) / 60)
        return max(0.05, 1 / (ratio * ratio))
    }

    /// Where the value is, as a fraction of the slider's travel, from 0 to 1.
    public private(set) var fraction: CGFloat
    private var previousX: CGFloat

    /// A scrub that starts at `fraction`, with the touch at `x`.
    public init(fraction: CGFloat, x: CGFloat) {
        self.fraction = fraction
        previousX = x
    }

    /// The touch moved to `x`, `distance` points above or below the track's middle, on a slider whose travel is
    /// `travel` points wide. The fraction moves by the horizontal change over the travel, scaled by
    /// `scale(distance:)`, and stays between 0 and 1. With no travel, nothing moves.
    public mutating func move(x: CGFloat, distance: CGFloat, travel: CGFloat) {
        defer { previousX = x }
        guard travel != 0 else { return }
        fraction = min(1, max(0, fraction + (x - previousX) / travel * Self.scale(distance: distance)))
    }

    /// Whether a change from `old` to `new` earns a haptic tick: on reaching either end of `range`, or on reaching or
    /// crossing `resting` (the slider's default value) from either side. No tick when nothing changed.
    public static func ticks(from old: Float, to new: Float, range: ClosedRange<Float>, resting: Float) -> Bool {
        guard old != new else { return false }
        return new == range.lowerBound || new == range.upperBound ||
            (old < resting && new >= resting) || (old > resting && new <= resting)
    }
}
