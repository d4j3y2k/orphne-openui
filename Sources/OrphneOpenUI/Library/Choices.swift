import OpenUI

// The closed value sets a program may write. The raw values are what the model writes, in case order, and the
// OpenUI parser rejects anything else. Each is `Codable` so a compiled `FreehandConfig` can hold it.

/// An effect ink's colour. Colours say what an effect ink drives; they never say which lane a hit belongs to.
public enum InkColour: String, OpenUIChoice, Codable, Hashable, Sendable {
    case blue, cyan, green, indigo, violet
}

/// What an effect ink's height can drive. Which of these a lane accepts depends on its instrument family
/// (`FreehandInstrumentAPI.availableTargets(lane:)`). How hard a hit plays is not here: that is the hit's own
/// height in its lane.
public enum Target: String, OpenUIChoice, Codable, Hashable, Sendable {
    case open, decay, metal, punch, tone, tail, late, lpf, hpf, delay, room, drive, level
}

/// What a fader can drive: every ink target, plus the four that only a control sets.
public enum ControlTarget: String, OpenUIChoice, Codable, Hashable, Sendable {
    case velocity, open, decay, metal, punch, tone, tail, late, lpf, hpf, delay, room, drive, level
    case gain, swing, drunk
    /// What goes with a send, on an instrument that has them (`FreehandInstrumentAPI.canvasControls`): how big the
    /// room is and how far back in it the canvas sits, how long the echo is and how much of it comes round again.
    case roomSize, roomDepth, delayTime, delayFeedback
    /// TONAL: what moves a lane's notes, on a lane that has notes (a bass, a lead). `transpose` in semitones and
    /// `octave` in octaves move every note the fader covers, after the lane's scale; `glide` is how long a note
    /// takes to slide from the one before it, in beats.
    case transpose, octave, glide
    /// A LEAD's line: how fast its vibrato waves (`Feel` with kind "vibrato"), in waves a beat, 1 to 8.
    case vibratoRate

    /// The ink target of the same name, or nil for what only a control sets: `velocity`, `gain`, `swing`, `drunk`
    /// and the four that go with a send.
    public var inkTarget: Target? { Target(rawValue: rawValue) }

    /// Targets no lane has by itself: a fader on one exists only where the instrument says the canvas has it.
    public static let canvasOnly: Set<ControlTarget> = [.roomSize, .roomDepth, .delayTime, .delayFeedback]

    /// Targets only a lane with notes has: a fader on one exists only where the instrument says the lane has it
    /// (`FreehandInstrumentAPI.canvasControls`, with the lane named, or `CanvasDescription.Lane.tonal`).
    public static let tonalOnly: Set<ControlTarget> = [.transpose, .octave, .glide, .vibratoRate]

    /// Targets a written number sets as it stands, with its sign ("transpose 2" is two semitones up, "octave -1" an
    /// octave down), where every other number is a percentage of the fader's travel.
    /// A vibrato's rate counts too: "vibrato 5" is five waves a beat.
    public static let counted: Set<ControlTarget> = [.transpose, .octave, .vibratoRate]
}

/// The note a lane's scale starts on. One spelling per pitch class, the app's own.
public enum TonalKey: String, OpenUIChoice, Codable, Hashable, Sendable {
    case c = "C", cSharp = "C#", d = "D", eFlat = "Eb", e = "E", f = "F", fSharp = "F#", g = "G", aFlat = "Ab", a = "A", bFlat = "Bb", b = "B"
}

/// The scale a lane's notes play on.
public enum TonalScale: String, OpenUIChoice, Codable, Hashable, Sendable {
    case pentMin, pentMaj, minor, major, dorian, mixolydian, blues, chromatic, free
}

/// A lane's timing grid. `free` plays marks exactly where they were drawn.
public enum LaneGrid: String, OpenUIChoice, Codable, Hashable, Sendable {
    case free, eighth, sixteenth, triplet

    /// The grid step in beats, or nil for `free`.
    public var stepBeats: Double? {
        switch self {
        case .free: nil
        case .eighth: 0.5
        case .sixteenth: 0.25
        case .triplet: 1.0 / 3.0
        }
    }
}

/// How an effect ink behaves between two marks: hold the last value, or ramp to the next.
public enum Hold: String, OpenUIChoice, Codable, Hashable, Sendable {
    case step, ramp
}

/// What a group of slices does.
public enum SliceMode: String, OpenUIChoice, Codable, Hashable, Sendable {
    case play, reverse, choke, mute
}

/// What a wavy line can ask for: two kinds of loose timing for hits, and on a lead's line (a held note drawn as one
/// line) a vibrato, the pitch waving about the note.
public enum FeelKind: String, OpenUIChoice, Codable, Hashable, Sendable {
    case swing, drunk, vibrato
}

/// What a rising or falling line can move.
public enum RampTarget: String, OpenUIChoice, Codable, Hashable, Sendable {
    case level, lpf, delay, room, drive

    /// The ink target a lane must offer for this ramp to mean something on it.
    public var inkTarget: Target {
        switch self {
        case .level: .level
        case .lpf: .lpf
        case .delay: .delay
        case .room: .room
        case .drive: .drive
        }
    }
}

/// Whether an arrow copies its source or moves it (a move also silences the source).
public enum CopyMode: String, OpenUIChoice, Codable, Hashable, Sendable {
    case copy, move
}
