import Foundation

// The native seam. The package defines it and never imports the app: the app conforms with a thin adapter over
// its own model, and the package's demo and tests conform with `ToyInstrument`.

/// What an OpenUI patch needs from the instrument it configures. All of it is per section canvas.
///
/// A model never calls this. The gate reads `describe`, `availableTargets`, `validate` and `preview`; a gated
/// patch goes through `apply`; a fader drag goes through `setControl`.
@MainActor
public protocol FreehandInstrumentAPI: AnyObject {
    /// What is on the canvas: its lanes, the drawn marks a reading may name, slice cuts, tempo and loop length.
    func describe(section: UUID) -> CanvasDescription
    /// The ink targets a lane's instrument family accepts (`lane` is a lane's name from `describe`).
    func availableTargets(lane: String) -> [Target]
    /// The instrument's own check of a compiled patch. An empty list means it can play it.
    func validate(_ config: FreehandConfig, section: UUID) -> [FreehandIssue]
    /// The hits the config would play over one loop. A pure compile with no audio, for the gate's before/after diff.
    func preview(_ config: FreehandConfig, section: UUID) -> [HitSummary]
    /// Makes the config the live one at `moment`, as one undo entry. Throws if the instrument rejects it.
    func apply(_ config: FreehandConfig, section: UUID, at moment: ApplyMoment) throws
    /// Moves one control (a fader drag or a switch flip). Never called on behalf of a model.
    func setControl(_ id: String, value: Double)

    /// The lanes that can be added to the canvas now, by the name each would have ("snare", "open hat"), in the
    /// instrument's own order. Empty when no lane can be added.
    func addableLanes(section: UUID) -> [String]
    /// Adds an empty lane, by a name from `addableLanes`. Afterwards `describe` lists it. Throws if it cannot.
    func addLane(named name: String, section: UUID) throws
    /// Takes back a lane added with `addLane`, if nothing has been drawn in it. Returns false, and leaves the
    /// lane, when it holds hits or was not added that way: a lane with music in it is never removed from here.
    @discardableResult
    func removeLane(named name: String, section: UUID) -> Bool

    /// The lane the person is drawing with on this section's canvas (the instrument picked in the canvas's palette),
    /// by its name in `describe`, or nil when nothing is picked (an effect ink, or no canvas open). A mark acts on
    /// this lane first, then on the lanes whose hits it covers.
    func drawingLane(section: UUID) -> String?

    /// The controls the instrument has outside its hits, with where each stands now. One with no lane is the
    /// whole canvas's: a send every instrument plays through, what goes with it, the canvas's own feel. A fader
    /// on it is written with no lane and moves them all. One with a lane is that lane's own (a track's send, in
    /// a view of tracks). A word written for a lane gets the lane's own where there is one, and otherwise the
    /// canvas's. Empty for an instrument that has only what its hits report.
    func canvasControls(section: UUID) -> [CanvasControl]

    /// The same, as they stand where `mark` was drawn: a word's faders start there. An instrument whose lanes
    /// have parts of their own (a track's blocks, in a view of tracks) gives the part the mark is over; every
    /// other one gives `canvasControls(section:)`.
    func canvasControls(section: UUID, under mark: CanvasDescription.DrawnMark) -> [CanvasControl]
}

/// An instrument that cannot add lanes needs none of the three.
public extension FreehandInstrumentAPI {
    func addableLanes(section: UUID) -> [String] { [] }
    func addLane(named name: String, section: UUID) throws { throw LaneError.cannotAdd(name) }
    @discardableResult
    func removeLane(named name: String, section: UUID) -> Bool { false }
}

/// An instrument with no palette draws with nothing in particular: marks act on the lanes they cover.
public extension FreehandInstrumentAPI {
    func drawingLane(section: UUID) -> String? { nil }
}

/// An instrument whose controls are all its lanes' has none of the canvas's own.
public extension FreehandInstrumentAPI {
    func canvasControls(section: UUID) -> [CanvasControl] { [] }
    /// The same wherever a mark is.
    func canvasControls(section: UUID, under mark: CanvasDescription.DrawnMark) -> [CanvasControl] { canvasControls(section: section) }
}

/// One control of the canvas, or of one lane of it, as the instrument has it now.
public struct CanvasControl: Sendable, Equatable {
    /// What the control moves.
    public var target: ControlTarget
    /// The lane it is the own control of, or nil for the whole canvas's.
    public var lane: String?
    /// Where it stands, within `ControlRange.of(target)`.
    public var value: Double
    /// Something drawn is moving it over the loop (an effect line, a curve), so a fader on it would not be heard.
    public var isDrawn: Bool

    /// A control on `target`, the whole canvas's unless `lane` names one, standing at `value`.
    public init(_ target: ControlTarget, lane: String? = nil, value: Double, isDrawn: Bool = false) {
        self.target = target
        self.lane = lane
        self.value = value
        self.isDrawn = isDrawn
    }
}

/// Why a lane could not be added.
public enum LaneError: Error, Equatable, CustomStringConvertible {
    /// No lane of this name can be added here.
    case cannotAdd(String)

    public var description: String {
        switch self {
        case .cannotAdd(let name): "no \(name) lane can be added here"
        }
    }
}

/// When an applied config starts to sound.
public enum ApplyMoment: String, Sendable, Codable {
    /// The next beat. For a small change that should be heard at once: a template's reading of one mark,
    /// applied while a slower writer is still answering.
    case nextBeat
    /// The next bar line: where a patch normally starts.
    case nextBar
    /// The top of the loop.
    case nextLoopTop
}

/// What the canvas holds, as far as a patch is concerned.
public struct CanvasDescription: Sendable, Equatable, Codable {
    /// The loop length in beats. Every span in a patch sits within `0...loopBeats`.
    public var loopBeats: Double
    /// Beats per minute.
    public var tempo: Double
    /// The lanes, in the canvas's order.
    public var lanes: [Lane]
    /// The drawn mark-pen marks a reading may name.
    public var marks: [DrawnMark]

    /// A canvas of `loopBeats` beats at `tempo`, with its lanes and drawn marks.
    public init(loopBeats: Double, tempo: Double, lanes: [Lane], marks: [DrawnMark] = []) {
        self.loopBeats = loopBeats
        self.tempo = tempo
        self.lanes = lanes
        self.marks = marks
    }

    /// A lane on the canvas: one instrument the performer draws for. Several lanes may play through one track or
    /// one Sound block; the layer only needs each to have its own name.
    public struct Lane: Sendable, Equatable, Codable {
        /// The lane's name, unique on the canvas: what `Lane(name, ...)` writes and every reading's `lane` means.
        public var name: String
        /// The instrument family ("hat", "kick", "snare", "bass"...). It decides which targets apply.
        public var family: String
        /// The drawn slice cuts, as beats in ascending order. `n` cuts make `n + 1` slices, numbered from 0. A lane
        /// with no cuts is not sliced, and a program cannot group slices on it.
        public var sliceCuts: [Double]
        /// TONAL: what the lane's notes are, on a lane that has notes (a bass, a lead); nil on every other lane.
        /// A key, a scale and the tonal faders (`ControlTarget.tonalOnly`) mean something only where this is set.
        public var tonal: Tonal?

        /// A lane `name` of the instrument family `family`.
        public init(name: String, family: String, sliceCuts: [Double] = [], tonal: Tonal? = nil) {
            self.name = name
            self.family = family
            self.sliceCuts = sliceCuts
            self.tonal = tonal
        }

        /// A lane's notes, as they stand now.
        public struct Tonal: Sendable, Equatable, Codable {
            /// The key and the scale, as `TonalKey` and `TonalScale` spell them ("custom" for the player's own notes).
            public var key: String
            /// The scale, as `TonalScale` spells it, or "custom".
            public var scale: String
            /// The lowest octave of its window (C2 = 2) and how many octaves the window spans.
            public var lowOctave: Int
            /// How many octaves the window spans.
            public var octaves: Int

            /// Notes in `key` and `scale`, in a window of `octaves` octaves from `lowOctave`.
            public init(key: String, scale: String, lowOctave: Int, octaves: Int) {
                self.key = key
                self.scale = scale
                self.lowOctave = lowOctave
                self.octaves = octaves
            }
        }

        /// How many slices the cuts make: 0 when the lane is not sliced.
        public var sliceCount: Int { sliceCuts.isEmpty ? 0 : sliceCuts.count + 1 }
    }

    /// One drawn mark on the canvas: the id the app gave it, and what the recognizer measured. This is all the gate
    /// needs of a `MarkReading`: which mark a reading statement names, and how far that mark reaches.
    public struct DrawnMark: Sendable, Equatable, Codable {
        /// The app's id for the mark (`m7`). A reading statement names its marks by id.
        public var id: String
        /// The recognized shape. The gate does not interpret it: what a shape means is the writer's business.
        public var kind: MarkKind
        /// An explicit written roll can span several targeted instruments.
        /// Absent in older scores and in all requests made from geometry.
        public var writtenRoll: Bool?
        /// The beats the mark covers.
        public var span: BeatSpan
        /// The lanes the mark lies over, by name.
        public var lanes: [String]
        /// The beats the mark spends in each lane, for a line, wave or zigzag. Empty for the other kinds.
        public var laneSpans: [MarkLaneSpan]
        /// The first of `lanes`: the lane the mark belongs to.
        public var primaryLane: String? { lanes.first }

        /// The lanes the mark covers enough to mean them: its first lane always, and any other lane that holds at
        /// least `minimum` (0-1) of the mark's beats. A mark that only dips into a lane does not cover it. A mark
        /// with no per-lane spans, or no length in beats, covers every lane it lies over.
        public func lanes(covering minimum: Double) -> [String] {
            guard !laneSpans.isEmpty, span.length > 0 else { return lanes }
            return lanes.filter { lane in
                if lane == primaryLane { return true }
                let beats = laneSpans.filter { $0.lane == lane }.reduce(0) { $0 + max(0, $1.to - $1.from) }
                return beats / span.length >= minimum
            }
        }

        /// A mark with no per-lane spans.
        public init(id: String, kind: MarkKind, span: BeatSpan, lanes: [String]) {
            self.init(id: id, kind: kind, span: span, lanes: lanes, laneSpans: [])
        }

        /// A mark with the beats it spends in each lane.
        public init(id: String, kind: MarkKind, span: BeatSpan, lanes: [String], laneSpans: [MarkLaneSpan]) {
            self.id = id
            self.kind = kind
            self.span = span
            self.lanes = lanes
            self.laneSpans = laneSpans
        }

        public init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            try self.init(id: values.decode(String.self, forKey: .id),
                          kind: values.decode(MarkKind.self, forKey: .kind),
                          span: values.decode(BeatSpan.self, forKey: .span),
                          lanes: values.decode([String].self, forKey: .lanes),
                          laneSpans: values.decodeIfPresent([MarkLaneSpan].self, forKey: .laneSpans) ?? [])
            writtenRoll = try values.decodeIfPresent(Bool.self, forKey: .writtenRoll)
        }

        /// The mark a recognized reading describes. The `MarkCanvas` the reading was measured on must name its
        /// lanes as this canvas does, and count beats from the start of the section's loop.
        public init(id: String, reading: MarkReading) {
            self.init(id: id, kind: reading.kind, span: BeatSpan(from: reading.region.from, to: reading.region.to),
                      lanes: reading.region.lanes, laneSpans: reading.laneSpans)
        }
    }

    /// The lane called `name`, if the canvas has one.
    public func lane(named name: String) -> Lane? { lanes.first { $0.name == name } }
    /// The drawn mark with this id, if there is one.
    public func mark(id: String) -> DrawnMark? { marks.first { $0.id == id } }
}

/// A problem the instrument found in a compiled patch.
public struct FreehandIssue: Sendable, Equatable, Codable, CustomStringConvertible {
    /// The statement the problem is in, when it has one.
    public var statement: String?
    /// What is wrong, in a sentence.
    public var message: String

    /// An issue, in `statement` when it is in one.
    public init(statement: String? = nil, message: String) {
        self.statement = statement
        self.message = message
    }

    public var description: String { statement.map { "\($0): \(message)" } ?? message }
}

/// One hit of a previewed loop: what a config makes of the drawing, without playing it.
public struct HitSummary: Sendable, Equatable, Codable {
    /// The lane's name.
    public var lane: String
    /// The drawn stroke the hit came from, or nil for a hit a reading made up.
    public var stroke: String?
    /// Where the hit was drawn, in beats.
    public var drawnBeat: Double
    /// Where it plays, after grid, swing, feel and stutter.
    public var beat: Double
    /// 0 for the hit itself, 1 and up for stutter repeats.
    public var sub: Int
    /// How hard it plays, 0-1.
    public var velocity: Double
    /// A volume multiplier: 1 as drawn, 0 silent.
    public var gain: Double
    /// The value of every other target in effect at this hit, by target name.
    public var values: [String: Double]

    /// A hit in `lane` drawn at `drawnBeat` that plays at `beat`.
    public init(lane: String, stroke: String?, drawnBeat: Double, beat: Double, sub: Int = 0, velocity: Double, gain: Double = 1,
                values: [String: Double] = [:]) {
        self.lane = lane
        self.stroke = stroke
        self.drawnBeat = drawnBeat
        self.beat = beat
        self.sub = sub
        self.velocity = velocity
        self.gain = gain
        self.values = values
    }
}
