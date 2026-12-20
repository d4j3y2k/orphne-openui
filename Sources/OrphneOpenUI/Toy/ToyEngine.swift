import Foundation

// A toy engine: drawn strokes + a compiled config -> the hits of one loop. Pure functions, no audio.
//
// It stands in for the real instrument in the package's demo and tests, and it is what `ToyInstrument.preview`
// returns. It covers hits that belong to named lanes, effect inks shared by every lane, a `snap` amount, the
// seven readings as operations, and faders by target.

/// One drawn stroke on the toy canvas: a hit in an instrument lane, or a mark of an effect ink.
public struct ToyStroke: Sendable, Equatable, Codable {
    public var id: String
    /// The lane a hit was drawn in, by name. nil for an effect-ink mark.
    public var lane: String?
    /// The colour of an effect-ink mark. nil for a hit: a hit belongs to its lane, whatever it is drawn with.
    public var ink: InkColour?
    /// Where the pen landed, in beats.
    public var beat: Double
    /// A hit: 0 at the bottom of its lane, 1 at the top. An effect-ink mark: the same over the canvas.
    public var height: Double

    /// A hit in a lane.
    public init(id: String, lane: String, beat: Double, height: Double) {
        self.id = id
        self.lane = lane
        self.ink = nil
        self.beat = beat
        self.height = height
    }

    /// An effect-ink mark, shared by every lane.
    public init(id: String, ink: InkColour, beat: Double, height: Double) {
        self.id = id
        self.lane = nil
        self.ink = ink
        self.beat = beat
        self.height = height
    }
}

/// The toy engine: drawn strokes and a compiled config in, the hits of one loop out. Pure functions, no audio.
public enum ToyEngine {
    /// Stutter repeats land a 32nd apart.
    static let stutterStepBeats = 0.125
    /// Drunk at 1 moves a hit up to 90 ms either way.
    static let drunkMaxSeconds = 0.09
    /// `late` at 1 pushes a hit 60 ms behind.
    static let lateMaxSeconds = 0.06
    /// A value mark drawn a hair after a hit still counts for it.
    static let holdToleranceBeats = 0.08
    /// The targets a family accepts. Hats take everything; `open` and `metal` are theirs alone.
    public static func targets(family: String) -> [Target] {
        switch family {
        case "hat": Target.allCases
        case "snare", "clap": Target.allCases.filter { $0 != .open }
        default: Target.allCases.filter { $0 != .open && $0 != .metal }
        }
    }

    /// The hits one loop plays, in time order.
    public static func hits(strokes: [ToyStroke], config: FreehandConfig, canvas: CanvasDescription) -> [HitSummary] {
        let loop = canvas.loopBeats
        let secondsPerBeat = 60 / max(canvas.tempo, 1)
        var notes: [String: [ProgramNote]] = [:]

        // The drawn hits of each lane: a hit belongs to the lane it was drawn in, and its height is its velocity.
        for lane in config.lanes {
            notes[lane.name] = strokes.filter { $0.lane == lane.name }.map { stroke in
                ProgramNote(stroke: stroke.id, beat: stroke.beat, velocity: stroke.height)
            }
        }

        guard let notes = ProgramNote.applying(config.ops, to: notes, loop: loop) else { return [] }

        // Inks, faders and timing, then the stutter repeats.
        var hits: [HitSummary] = []
        for lane in config.lanes {
            let accepted = Set(targets(family: canvas.lane(named: lane.name)?.family ?? lane.name))
            let faders = config.controls.compactMap { control -> Fader? in
                guard case .fader(let target, let only) = control.kind, only == nil || only == lane.name else { return nil }
                return Fader(target: target, value: control.value, span: control.span)
            }
            // A pinned fader covering the hit beats one in the rack.
            func fader(_ target: ControlTarget, at beat: Double) -> Double? {
                let matching = faders.filter { $0.target == target }
                return (matching.first { $0.span?.contains(beat) == true } ?? matching.first { $0.span == nil })?.value
            }
            for note in notes[lane.name] ?? [] {
                var values: [String: Double] = [:]
                for target in Target.allCases where accepted.contains(target) {
                    let value = fader(ControlTarget(rawValue: target.rawValue) ?? .gain, at: note.drawn)
                        ?? note.values[target]
                        ?? inkValue(strokes, config.inks, target, at: note.drawn, loop: loop)
                    if let value { values[target.rawValue] = value }
                }
                let velocity = fader(.velocity, at: note.drawn) ?? note.velocity
                let gain = faders.filter { $0.target == .gain && ($0.span?.contains(note.drawn) ?? true) }
                    .reduce(note.gain) { $0 * max(0, $1.value) }

                var beat = note.drawn
                if let step = lane.grid.stepBeats {
                    let nearest = (beat / step).rounded() * step
                    beat += clamp01(lane.snap) * (nearest - beat)
                }
                let swingMs = fader(.swing, at: note.drawn) ?? lane.swingMs
                beat = swung(beat, amount: note.swing ?? min(0.5, 2 * swingMs / 1000 / secondsPerBeat))
                beat += (values[Target.late.rawValue] ?? 0) * lateMaxSeconds / secondsPerBeat
                let drunk = note.drunk ?? fader(.drunk, at: note.drawn) ?? 0
                beat += wobble(note.seed) * clamp01(drunk) * drunkMaxSeconds / secondsPerBeat
                beat = min(max(0, beat), loop)

                for sub in 0..<note.plays {
                    hits.append(HitSummary(lane: lane.name, stroke: note.stroke, drawnBeat: note.drawn,
                                           beat: beat + Double(sub) * stutterStepBeats, sub: sub,
                                           velocity: velocity * pow(0.7, Double(sub)), gain: gain, values: values))
                }
            }
        }
        return hits.sorted { ($0.beat, $0.lane, $0.sub) < ($1.beat, $1.lane, $1.sub) }
    }

    // MARK: Parts

    private struct Fader {
        var target: ControlTarget
        var value: Double
        var span: BeatSpan?
    }

    /// The value of a target at `beat` from the ink that drives it: the latest mark at or before the beat, held
    /// (or, for a `ramp` ink, on the line to the next mark). The last mark of the loop holds into its start.
    private static func inkValue(_ strokes: [ToyStroke], _ inks: [FreehandConfig.Ink], _ target: Target, at beat: Double, loop: Double) -> Double? {
        guard let ink = inks.first(where: { $0.target == target }) else { return nil }
        let marks = strokes.filter { $0.lane == nil && $0.ink == ink.colour }.sorted { $0.beat < $1.beat }
            .map { (beat: $0.beat, value: ink.min + $0.height * (ink.max - ink.min)) }
        guard let last = marks.last, let first = marks.first else { return nil }
        let current: (beat: Double, value: Double)
        let next: (beat: Double, value: Double)
        if let index = marks.lastIndex(where: { $0.beat <= beat + holdToleranceBeats }) {
            current = marks[index]
            next = index + 1 < marks.count ? marks[index + 1] : (first.beat + loop, first.value)
        } else {
            current = (last.beat - loop, last.value)
            next = first
        }
        guard ink.hold == .ramp, next.beat > current.beat else { return current.value }
        let t = clamp01((beat - current.beat) / (next.beat - current.beat))
        return current.value + (next.value - current.value) * t
    }

    /// Swing moves every off-beat 8th later and stretches what is around it: 0 is straight, 0.5 dotted.
    static func swung(_ beat: Double, amount: Double) -> Double {
        let s = min(max(amount, 0), 0.5)
        guard s > 0 else { return beat }
        let base = beat.rounded(.down)
        let p = beat - base
        let mid = 0.5 + s / 2
        let warped = p < 0.5 ? p * (mid / 0.5) : mid + (p - 0.5) * ((1 - mid) / 0.5)
        return base + warped
    }

    /// A fixed number in -1...1 for a name, so a drunk hit lands in the same place every loop.
    static func wobble(_ seed: String) -> Double {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in seed.utf8 {
            hash ^= UInt64(byte)
            hash &*= 0x0000_0100_0000_01b3
        }
        return Double(hash % 20_001) / 10_000 - 1
    }

    static func clamp01(_ x: Double) -> Double { min(max(x, 0), 1) }
}
