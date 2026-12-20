import OpenUI
import SwiftUI

// Controls: what the performer plays. Their positions live in `$variables`, saved beside the program and never
// written into its text, so a model edit can't move a fader and playing costs no model call.

/// A fader the performer drags. `target` is what it sets (`gain`: 0-2, 1 = as drawn; `swing`: 0-100 ms; `transpose`: -12 to 12 semitones and `octave`: -2 to 2, whole numbers, 0 = as drawn, and `glide`: 0-1 beats, all three only on a lane with notes such as a bass or a lead; `vibratoRate`: 1-8 waves a beat, a whole number, only on a lead; the rest 0-1), for the hits it covers: one lane if `lane` is given, every lane otherwise. Bind `value` to a $variable. In a panel a fader may instead follow another: a statement of its own whose `value` is computed from that fader's $variable (`0.2 + 0.6 * $dreamy`), which then moves when that one does.
@OpenUIComponent
public struct Fader: View {
    public var label: String
    public var target: ControlTarget
    @OpenUIBinding public var value: Double
    public var lane: Lane?

    public var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption2.weight(.semibold))
            MiniFader($value.binding, in: ControlRange.of(target))
        }
    }
}

/// A switch the performer flips. Bind `on` to a $variable; other statements read it in a ternary, e.g. `Ink("cyan", $dub ? "delay" : "lpf", 0, 1)`.
@OpenUIName("Toggle")
@OpenUIComponent
public struct ToggleControl: View {
    public var label: String
    @OpenUIBinding public var on: Bool

    public var body: some View {
        SwiftUI.Toggle(label, isOn: $on.binding)
            .font(.caption2.weight(.semibold))
            .toggleStyle(.switch)
            .fixedSize()
    }
}

/// Pins a control onto the canvas over beats `from`..`to`: it is drawn there, and a fader pinned this way only affects the hits in that span.
@OpenUIComponent
public struct Pin: View {
    public var from: Double
    public var to: Double
    public var control: PinnedControl

    public var body: some View { control.view }
}

/// A small panel of controls summoned by one written word, drawn where the word was written. `marks` names the word's own mark, `title` is the word as read, and `controls` holds one to six faders or toggles, written in place or by name. Its faders name the lane the word lies over, or no lane when it lies over none.
@OpenUIComponent
public struct Panel: View {
    public var marks: [String]
    public var title: String
    public var controls: [PinnedControl]

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption.weight(.semibold))
            ForEach(Array(controls.indices), id: \.self) { controls[$0].view }
        }
    }
}

/// What a `Pin` or a `Panel` can hold.
@OpenUIModel
public enum PinnedControl {
    case fader(Fader)
    case toggle(ToggleControl)

    @MainActor @ViewBuilder public var view: some View {
        switch self {
        case .fader(let c): c
        case .toggle(let c): c
        }
    }
}

/// Anything in `Patch`'s `controls`.
@OpenUIModel
public enum PatchControl {
    case fader(Fader)
    case toggle(ToggleControl)
    case pin(Pin)
    case panel(Panel)

    /// The span this control is pinned over, or nil for a control in the rack.
    public var span: BeatSpan? {
        if case .pin(let pin) = self { return BeatSpan(from: pin.from, to: pin.to) }
        return nil
    }

    @MainActor @ViewBuilder public var view: some View {
        switch self {
        case .fader(let c): c
        case .toggle(let c): c
        case .pin(let c): c
        case .panel(let c): c
        }
    }
}

/// The range a fader travels for each target, and the value at which it changes nothing.
public enum ControlRange {
    /// The range a fader on `target` travels: 0...2 for gain, 0...100 for swing, -12...12 semitones for
    /// transpose, -2...2 octaves, 1...8 for vibrato rate, and 0...1 for every other target.
    public static func of(_ target: ControlTarget) -> ClosedRange<Double> {
        switch target {
        case .gain: 0...2
        case .swing: 0...100
        case .transpose: -12...12
        case .octave: -2...2
        case .vibratoRate: 1...8
        default: 0...1
        }
    }
}
