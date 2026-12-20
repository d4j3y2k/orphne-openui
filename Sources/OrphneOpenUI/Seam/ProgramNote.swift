/// A note after the ordered readings, before faders, grid, feel and stutter expansion.
/// Both the native compiler and the toy run this pass. A copy keeps its source's
/// performance (including pitch in the native instrument), but owns no pen stroke.
public struct ProgramNote: Sendable {
    /// The pen stroke the note is, or nil for a note a reading made: a copy, a repeated note or a step.
    public private(set) var stroke: String?
    /// The stroke the note was first drawn as. A copy keeps its source's.
    public let origin: String?
    /// A stable name for the note, which seeds its `drunk` wobble.
    public private(set) var seed: String
    /// Where the note sits, in beats, before grid, feel and stutter.
    public private(set) var drawn: Double
    /// How hard it plays, 0-1.
    public private(set) var velocity: Double
    /// A volume multiplier: 1 as drawn, 0 silent.
    public private(set) var gain = 1.0
    /// How many times it plays: a stutter's rate.
    public private(set) var plays = 1
    /// A reading's swing, 0-0.5, or nil to use the lane's.
    public private(set) var swing: Double?
    /// A reading's drunk amount, 0-1, or nil when no reading set one.
    public private(set) var drunk: Double?
    /// The target values a ramp set for this note.
    public private(set) var values: [Target: Double] = [:]

    /// A drawn note: its stroke's id, where it was drawn and how hard.
    public init(stroke: String, beat: Double, velocity: Double) {
        self.init(stroke: stroke, seed: stroke, drawn: beat, velocity: Self.clamp01(velocity))
    }

    private init(stroke: String?, seed: String, drawn: Double, velocity: Double) {
        self.stroke = stroke
        origin = stroke
        self.seed = seed
        self.drawn = drawn
        self.velocity = velocity
    }

    private static let stepVelocity = 0.7
    private static func clamp01(_ n: Double) -> Double { min(max(n, 0), 1) }

    /// Nil if a pathological program would expand past the per-lane note budget.
    public static func applying(_ ops: [FreehandOp], to input: [String: [ProgramNote]], loop: Double) -> [String: [ProgramNote]]? {
        let limit = 65_536.0
        var notes = input
        // The readings, in program order.
        for op in ops {
            guard var lane = notes[op.lane] else { continue }
            let span = op.span
            switch op.action {
            case .stutter(let rate):
                for i in lane.indices where span.contains(lane[i].drawn) { lane[i].plays = min(8, max(1, rate)) }
            case .repeatCell(let steps, let until):
                let end = min(until ?? loop, loop)
                guard span.length > 0, end > span.from else { break }
                let cell: [ProgramNote] = steps.map { offsets in
                    offsets.filter { $0 >= 0 && $0 < span.length }.map {
                        ProgramNote(stroke: nil, seed: "\(op.id).\($0)", drawn: span.from + $0, velocity: stepVelocity)
                    }
                } ?? lane.filter { span.contains($0.drawn) }
                var out = lane.filter { $0.drawn < span.from || $0.drawn >= end }
                // Bound malformed tiny cells and chains of overlapping copies before allocating.
                guard !cell.isEmpty else { break }
                guard ((end - span.from) / span.length).rounded(.up) * Double(cell.count) <= limit else { return nil }
                var k = 0
                while span.from + Double(k) * span.length < end {
                    for note in cell {
                        var copy = note
                        copy.drawn = note.drawn + Double(k) * span.length
                        guard copy.drawn < end else { continue }
                        if k > 0 {
                            copy.stroke = nil
                            copy.seed = "\(note.seed).\(k)"
                        }
                        out.append(copy)
                    }
                    k += 1
                }
                lane = out
            case .copy(let at, let mode, let toLane):
                // A removed instrument must not turn a move into a deletion.
                if let toLane, notes[toLane] == nil { break }
                let source = lane.filter { span.contains($0.drawn) }
                let copies: [ProgramNote] = source.compactMap { note in
                    var copy = note
                    copy.drawn = at + (note.drawn - span.from)
                    copy.stroke = nil
                    copy.seed = "\(op.id).\(note.seed)"
                    return copy.drawn < loop ? copy : nil
                }
                if mode == .move { lane.removeAll { span.contains($0.drawn) } }
                if let toLane, toLane != op.lane {
                    guard Double((notes[toLane]?.count ?? 0) + copies.count) <= limit else { return nil }
                    notes[toLane, default: []].append(contentsOf: copies)
                } else {
                    guard Double(lane.count + copies.count) <= limit else { return nil }
                    lane.append(contentsOf: copies)
                }
            case .feel(let kind, let amount):
                for i in lane.indices where span.contains(lane[i].drawn) {
                    switch kind {
                    case .swing: lane[i].swing = clamp01(amount) * 0.5
                    case .drunk: lane[i].drunk = clamp01(amount)
                    case .vibrato: break   // a held line's pitch, not a hit's timing
                    }
                }
            case .ramp(let target, let start, let end):
                guard span.length > 0 else { break }
                for i in lane.indices where span.contains(lane[i].drawn) {
                    let value = start + (end - start) * (lane[i].drawn - span.from) / span.length
                    if target == .level {
                        lane[i].gain *= max(0, value)
                    } else {
                        lane[i].values[target.inkTarget] = clamp01(value)
                    }
                }
            case .accent(let amount):
                for i in lane.indices where span.contains(lane[i].drawn) {
                    lane[i].velocity += clamp01(amount) * (1 - lane[i].velocity)
                }
            case .mute:
                for i in lane.indices where span.contains(lane[i].drawn) { lane[i].gain = 0 }
            }
            notes[op.lane] = lane
        }

        return notes
    }
}
