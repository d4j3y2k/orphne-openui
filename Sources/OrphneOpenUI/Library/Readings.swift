import OpenUI
import SwiftUI

// Readings: what a drawn mark was read as. Each is its own statement, named after the mark it came from
// (`r7 = Stutter(["m7"], ...)`), so erasing the mark deletes one line (`r7 = null`).
//
// All seven share their leading arguments: `marks` (the ids of the drawn marks this reading came from), `says`
// (a gloss of at most 32 characters, shown on the badge), `lane`, and the span `from`..`to` in beats. The span
// and the lane always come from the mark's geometry: the gate rejects a reading that reaches further.
//
// Each draws a badge. A reading with a `$binding` argument also draws a small fader on the badge, so the
// performer can change the amount with no model call.

/// Hits on `lane` between beats `from` and `to` repeat quickly. `rate` is how many times each hit plays, a whole number 1-8 (1 = as drawn); bind a $variable.
@OpenUIComponent
public struct Stutter: View {
    public var marks: [String]
    public var says: String
    public var lane: Lane
    public var from: Double
    public var to: Double
    @OpenUIBinding public var rate: Double

    public var body: some View {
        ReadingBadge(says, glyph: .zigzag) { MiniFader($rate.binding, in: 1...8, step: 1) }
    }
}

/// The cell `from`..`to` on `lane` repeats across the lane until beat `until` (the loop end if omitted). `steps` are hit offsets in beats from the cell start, specified by the program; omit them to repeat the hits already in the cell.
@OpenUIComponent
public struct Repeat: View {
    public var marks: [String]
    public var says: String
    public var lane: Lane
    public var from: Double
    public var to: Double
    public var steps: [Double]?
    public var until: Double?

    public var body: some View { ReadingBadge(says, glyph: .box) }
}

/// The hits on `lane` between `from` and `to` also play starting at beat `at`, on `toLane` if given. `mode` "move" silences the source; the default is "copy".
@OpenUIComponent
public struct Copy: View {
    public var marks: [String]
    public var says: String
    public var lane: Lane
    public var from: Double
    public var to: Double
    public var at: Double
    public var mode: CopyMode = .copy
    public var toLane: Lane?

    public var body: some View { ReadingBadge(says, glyph: .arrow) }
}

/// Loose timing for the hits on `lane` between `from` and `to`. `kind` is "swing" (off-beats late) or "drunk" (each hit wobbles); `amount` is 0-1; bind a $variable. On a lead (a lane whose marks are held lines) `kind` is "vibrato": the line's pitch waves between `from` and `to`, `amount` its depth (1 is a semitone either way), and a Fader on "vibratoRate" sets its speed.
@OpenUIComponent
public struct Feel: View {
    public var marks: [String]
    public var says: String
    public var lane: Lane
    public var from: Double
    public var to: Double
    public var kind: FeelKind
    @OpenUIBinding public var amount: Double

    public var body: some View {
        ReadingBadge(says, glyph: .wave) { MiniFader($amount.binding, in: 0...1) }
    }
}

/// `target` on `lane` moves from `start` at beat `from` to `end` at beat `to` (both 0-1; a build rises, a fade falls).
@OpenUIComponent
public struct Ramp: View {
    public var marks: [String]
    public var says: String
    public var lane: Lane
    public var from: Double
    public var to: Double
    public var target: RampTarget
    public var start: Double
    public var end: Double

    public var body: some View { ReadingBadge(says, glyph: start <= end ? .rise : .fall) }
}

/// The hits on `lane` between `from` and `to` play louder. `amount` is 0-1 (0 = as drawn); bind a $variable.
@OpenUIComponent
public struct Accent: View {
    public var marks: [String]
    public var says: String
    public var lane: Lane
    public var from: Double
    public var to: Double
    @OpenUIBinding public var amount: Double

    public var body: some View {
        ReadingBadge(says, glyph: .circle) { MiniFader($amount.binding, in: 0...1) }
    }
}

/// The hits on `lane` between `from` and `to` are silent.
@OpenUIComponent
public struct Mute: View {
    public var marks: [String]
    public var says: String
    public var lane: Lane
    public var from: Double
    public var to: Double

    public var body: some View { ReadingBadge(says, glyph: .cross) }
}

/// Any one of the seven readings (`Patch`'s `reads`).
@OpenUIModel
public enum Reading {
    case stutter(Stutter)
    case `repeat`(Repeat)
    case copy(Copy)
    case feel(Feel)
    case ramp(Ramp)
    case accent(Accent)
    case mute(Mute)

    /// The reading's span in beats.
    public var span: BeatSpan {
        switch self {
        case .stutter(let r): BeatSpan(from: r.from, to: r.to)
        case .repeat(let r): BeatSpan(from: r.from, to: r.to)
        case .copy(let r): BeatSpan(from: r.from, to: r.to)
        case .feel(let r): BeatSpan(from: r.from, to: r.to)
        case .ramp(let r): BeatSpan(from: r.from, to: r.to)
        case .accent(let r): BeatSpan(from: r.from, to: r.to)
        case .mute(let r): BeatSpan(from: r.from, to: r.to)
        }
    }

    /// The reading's badge.
    @MainActor @ViewBuilder public var badge: some View {
        switch self {
        case .stutter(let r): r
        case .repeat(let r): r
        case .copy(let r): r
        case .feel(let r): r
        case .ramp(let r): r
        case .accent(let r): r
        case .mute(let r): r
        }
    }
}
