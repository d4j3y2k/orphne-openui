import Foundation

/// Words the performer can write as a setting. Only this closed vocabulary can
/// address native controls. An unknown word continues through the regular reader.
public enum WrittenSettings {
    /// Denominators accepted for a custom whole-note division, including tuplets.
    public static let gridDivisions = 1...64

    /// The setting a word names.
    public enum Target: String, CaseIterable, Sendable {
        case scale, tempo, loop, length, grid, fx, scope, synth, sound, glide, octave, swing, mute, solo, note, selection
        /// A curve to draw with the ink pen: `draw res`, `draw pitch`; `draw` alone shows every curve.
        case draw
        /// A copy of the selected hits, placed immediately after them.
        case duplicate

        /// The control the host shows for this setting.
        public var control: Control { entries.first { $0.target == self }!.control }

        /// A word specific to the targeted instrument, such as `acid` or `span 2` over an arp.
        /// The host receives the word as written and applies it immediately.
        case instrument
    }
    /// The kind of control the host shows for it. `action` acts at once, with no control (mute, solo, a note name
    /// on selected notes). `selection` is the host's one fader for what is selected (velocity, length).
    public enum Control: Equatable, Sendable { case chips, stepper, effects, monitor, patch, faders, action, selection }
    /// Stable row identifiers for Sound settings and saved marks. The host
    /// decides which spellings each instrument supports.
    public enum SoundParameter: String, CaseIterable, Sendable {
        case open, decay, sustain, tone, pitch, metal, shimmer, punch, tail
        case click, sweep, drop, body, sub, crack, burst, rattle, spread
        case fall, ring, skin, grain
        case wash, size, strike, soundSnap = "soundsnap"
        case frequency, resonance, reso, env, filterDecay = "filterdecay"
        case ampAttack = "ampattack", ampRelease = "amprelease", subLevel = "sublevel", slew, voicing, inversion
        case start, end, tune, fine, reverse, choke
        case length, level, filter
        case cutoff, attack, release, glide, blend, output

        /// The spelling shown in the mark's label.
        public var label: String { self == .soundSnap ? "sound snap" : rawValue }
    }

    /// A named control inside an existing native panel. Its stable title is
    /// saved with the panel, so reopening a song keeps the same control.
    public enum Field: String, CaseIterable, Sendable {
        case res, shape, crush, gate, chorus, place, eq
        case fxLevel = "fx level"
        case cutoff = "synth cutoff", resonance = "synth resonance"
        case attack = "synth attack", release = "synth release"
        case blend = "synth blend", output = "synth output"

        /// The editor that owns this control.
        public var target: Target {
            switch self {
            case .res, .shape, .crush, .gate, .chorus, .place, .eq, .fxLevel: .fx
            case .cutoff, .resonance, .attack, .release, .blend, .output: .synth
            }
        }

        // Bare cutoff, attack and release have meanings in SummonLexicon.
        // Sound owns resonance, amp attack and amp release. Qualify the
        // patch controls so the full phrase always has a single owner.
        fileprivate var words: [String] {
            switch self {
            case .res: ["res", "filterresonance"]
            case .shape: ["shape", "waveshape", "waveshaper"]
            case .crush: ["crush", "bitcrush", "bitcrusher", "crusher"]
            case .gate: ["gate", "gating"]
            case .chorus: ["chorus", "ensemble"]
            case .place: ["place", "pan", "panning"]
            case .eq: ["eq", "equalizer", "equaliser"]
            case .fxLevel: ["fxlevel", "fxvolume"]
            case .cutoff: ["synthcutoff", "synthfilter"]
            case .resonance: ["synthres", "synthresonance"]
            case .attack: ["synthattack"]
            case .release: ["synthrelease"]
            case .blend: ["synthblend", "blend", "oscblend"]
            case .output: ["synthoutput", "output", "synthvolume"]
            }
        }
    }
    /// What was written after the word: nothing (`open`: show the control), a key and scale, a number, a grid,
    /// or a fader's value.
    public enum Value: Equatable, Sendable {
        case open
        /// The named control in a native effect or patch editor.
        case field(Field)
        /// An instrument's own word, as written (`Target.instrument`).
        case word(String)
        case tone(TonalKey?, TonalScale?)
        case number(Double)
        case grid(LaneGrid?, snap: Double?)
        /// A denominator in `gridDivisions`, including values outside the named grids.
        case division(Int)
        case fader(SummonValue?)
        /// Nil opens the editor at this row. The host converts display units
        /// using the targeted instrument's range.
        case sound(SoundParameter, Double?)
        /// The curve `draw` names, as `curveWords` spells it (`res`, `dub`, `pitch`); nil for every curve.
        case curve(String?)
    }
    /// One row of the vocabulary.
    public struct Entry: Sendable {
        /// The words that name the setting.
        public let words: [String]
        /// The setting.
        public let target: Target
        /// The control the host shows.
        public let control: Control
        fileprivate let parse: @Sendable (String) -> Value?
    }
    /// A word read as a setting, with the value written after it.
    public struct Reading: Sendable, Equatable {
        /// The setting.
        public let target: Target
        /// What was written after the word.
        public var value: Value
        /// The host resolves the word against the visible instruments on this
        /// canvas. A section can contain instruments belonging to other blocks.
        public var lanes: [String] = []
        /// The control the host shows for this setting.
        public var control: Control { target.control }
        /// A reading of `target`, with `value`.
        public init(_ target: Target, _ value: Value = .open) {
            self.target = target
            self.value = value
        }
    }

    /// The vocabulary, in the order words are tried.
    public static let entries: [Entry] = [
        Entry(words: ["scale", "key", "root"], target: .scale, control: .chips, parse: tone),
        Entry(words: ["bpm", "tempo"], target: .tempo, control: .stepper, parse: number),
        Entry(words: ["looplength", "loop", "cycle"], target: .loop, control: .stepper, parse: number),
        Entry(words: ["taplength", "length", "duration", "tap"], target: .length, control: .chips, parse: length),
        Entry(words: ["grid", "quantize", "quantise"], target: .grid, control: .chips, parse: grid),
        Entry(words: ["snap"], target: .grid, control: .chips, parse: snap),
        Entry(words: ["fx", "effects"], target: .fx, control: .effects) { $0.isEmpty ? .open : nil },
        Entry(words: ["scope"], target: .scope, control: .monitor) { $0.isEmpty ? .open : nil },
        Entry(words: ["synth", "patch", "patches"], target: .synth, control: .patch) { $0.isEmpty ? .open : nil },
        Entry(words: ["sound"], target: .sound, control: .patch) { $0.isEmpty ? .open : nil },
        Entry(words: ["mute", "silence"], target: .mute, control: .action) { $0.isEmpty ? .open : nil },
        Entry(words: ["solo", "isolate"], target: .solo, control: .action) { $0.isEmpty ? .open : nil },
        // The host resolves note names only on selected notes. No global keyword.
        Entry(words: [], target: .note, control: .action) { _ in nil },
        // The host resolves this action only with a live selection.
        Entry(words: [], target: .duplicate, control: .action) { _ in nil },
        // The host's own selection edit owns one continuous fader.
        Entry(words: [], target: .selection, control: .selection) { _ in nil },
        // The host looks up the instrument's own words. No global keyword.
        Entry(words: [], target: .instrument, control: .action) { _ in nil },
        Entry(words: ["glide", "slide", "legato", "portamento"], target: .glide, control: .faders, parse: fader),
        Entry(words: ["octave"], target: .octave, control: .faders, parse: fader),
        Entry(words: ["swing", "shuffle", "groove", "bounce"], target: .swing, control: .faders, parse: fader),
        // A curve to draw: `draw` and its name, so no curve's name takes a word from the lexicon ("res" stays the
        // filter's resonance field, "pitch" the instrument's tuning).
        Entry(words: ["draw"], target: .draw, control: .monitor) { suffix in
            suffix.isEmpty ? .curve(nil) : curveWords[suffix].map { .curve($0) }
        }
    ] + Field.allCases.map { field in
        Entry(words: field.words, target: field.target, control: field.target == .fx ? .effects : .patch) {
            $0.isEmpty ? .field(field) : nil
        }
    }

    /// The curves `draw` names: each written spelling → the curve's name (the ink's chip word). The closed list the
    /// host maps to its inks; anything else after `draw` is no setting.
    public static let curveWords: [String: String] = [
        "filter": "filter", "lowpass": "filter", "lpf": "filter",
        "highpass": "high-pass", "hpf": "high-pass",
        "res": "res", "reso": "res", "resonance": "res",
        "delay": "delay", "echo": "delay",
        "time": "time", "delaytime": "time", "echotime": "time",
        "dub": "dub", "space": "dub", "feedback": "dub", "repeats": "dub",
        "room": "room", "reverb": "room", "verb": "room",
        "air": "air",
        "drive": "drive", "dirt": "drive", "distortion": "drive",
        "crush": "crush", "bitcrush": "crush", "crusher": "crush",
        "level": "level", "volume": "level",
        "place": "place", "pan": "place", "panning": "place",
        "pitch": "pitch",
    ]

    /// Parse the entire amount after a host has identified its instrument's
    /// control. An empty amount opens the editor at that row.
    public static func soundValue(_ field: SoundParameter, suffix text: String, drum: Bool = false) -> Value? {
        let suffix = SummonValue.correctingDigits(in: text.filter { !$0.isWhitespace }).lowercased()
        if suffix.isEmpty { return .sound(field, nil) }
        if field == .cutoff || field == .frequency || field == .filter {
            guard let number = SummonValue.frequency(text) ?? SummonValue(suffix) else { return nil }
            let band = field == .filter ? SummonValue.lowPassRange : 20...18_000
            return .sound(field, number.cutoff(in: band))
        }
        if field == .voicing {
            guard let index = ["low", "mid", "high", "spread"].firstIndex(of: suffix) else { return nil }
            return .sound(field, Double(index))
        }
        if field == .reverse {
            switch suffix {
            case "on", "1": return .sound(field, 1)
            case "off", "0": return .sound(field, 0)
            default: return nil
            }
        }
        if field == .choke {
            if suffix == "off" { return .sound(field, 0) }
            if suffix == "self" { return .sound(field, -1) }
            let group = suffix.hasPrefix("group") ? String(suffix.dropFirst(5)) : suffix
            guard group.allSatisfy(\.isNumber), let n = Int(group), (1...16).contains(n) else { return nil }
            return .sound(field, Double(n))
        }
        if field == .pitch || field == .env || field == .output || field == .tune || field == .fine {
            let negative = suffix.first.map { "-−–".contains($0) } ?? false
            let signed = negative || suffix.first == "+"
            guard !suffix.hasSuffix("%"), let number = SummonValue(String(suffix.dropFirst(signed ? 1 : 0))) else { return nil }
            return .sound(field, negative ? -number.count : number.count)
        }
        guard let number = SummonValue(suffix) else { return nil }
        // A drum re-reads the same word in percent after the target is known.
        if field == .attack || field == .decay {
            if drum || suffix.hasSuffix("%") { return .sound(field, min(100, max(0, number.percent))) }
            return .sound(field, number.count)
        }
        switch field {
        case .filterDecay, .ampAttack, .ampRelease, .release, .slew, .glide, .inversion:
            guard !suffix.hasSuffix("%") else { return nil }
            if field == .inversion, number.count.rounded() != number.count || number.count > 4 { return nil }
            return .sound(field, number.count)
        default: break
        }
        return .sound(field, min(100, max(0, number.percent)))
    }

    private static func compact(_ phrase: String) -> String {
        phrase.replacingOccurrences(of: "♯", with: "#")
            .replacingOccurrences(of: "♭", with: "b").replacingOccurrences(of: "⁄", with: "/")
            .filter { !$0.isWhitespace && $0 != ":" }.trimmingCharacters(in: CharacterSet(charactersIn: "."))
    }

    /// When the target doesn't own a Sound word, keep its exact spelling and
    /// corrected number for the general control, including signed transpose.
    public static func generalReading(of word: SoundParameter, in phrase: String) -> SummonLexicon.Reading? {
        let text = compact(phrase)
        let name = word == .open && text.lowercased() == "closed" ? "closed" : word.rawValue
        guard text.lowercased().hasPrefix(name) else { return nil }
        let amount = SummonValue.correctingDigits(in: String(text.dropFirst(name.count)))
        guard let reading = SummonLexicon.read(phrase: name + " " + amount), reading.match.word == name else { return nil }
        return reading
    }

    // Whole phrases only. Keep these out of the prefix and spelling tables
    // so a near miss cannot turn off snap. A key followed by "free" still
    // names a scale, and both spellings use the existing value parsers.
    private static let exactPhrases = [
        "free": "gridfree",
        "freescale": "scalefree"
    ]

    /// Spaces are unreliable between handwritten letters and digits. Consume
    /// the entire phrase, including accidentals, before trying fuzzy words.
    public static func read(_ phrase: String, overTempo: Bool = false, overRoll: Bool = false) -> Reading? {
        let spelling = compact(phrase).lowercased()
        let text = exactPhrases[spelling] ?? spelling
        guard !text.isEmpty else { return nil }
        for entry in entries {
            for prefix in entry.words where text.hasPrefix(prefix) {
                if let value = entry.parse(String(text.dropFirst(prefix.count))) {
                    return Reading(entry.target, value)
                }
            }
        }
        // A tempo with its unit after it: "100 bpm".
        if text.hasSuffix("bpm"), text.count > 3, case .number(let bpm)? = number(String(text.dropLast(3))) { return Reading(.tempo, .number(bpm)) }
        if let value = tone(text) { return Reading(.scale, value) }
        if overRoll, text.hasPrefix("1/"), let value = grid(text) { return Reading(.grid, value) }
        if let value = length(text) { return Reading(.length, value) }
        if overTempo, let value = number(text) { return Reading(.tempo, value) }
        return nil
    }

    private static func number(_ text: String) -> Value? {
        if text.isEmpty { return .open }
        guard text.contains(where: \.isNumber) else { return nil }
        let digits = text.replacingOccurrences(of: "o", with: "0").replacingOccurrences(of: "l", with: "1")
        guard let n = SummonValue(digits), !digits.contains("%") else { return nil }
        return .number(n.count)
    }

    private static func fader(_ text: String) -> Value? {
        if text.isEmpty { return .fader(nil) }
        guard let value = SummonValue.first(in: text) else { return nil }
        return .fader(value)
    }

    private static func length(_ text: String) -> Value? {
        switch text {
        case "": .open
        case "slice": .number(0)
        case "1/16", "sixteenth": .number(0.25)
        case "1/8", "⅛", "eighth": .number(0.5)
        case "1/4", "¼", "quarter": .number(1)
        case "1/2", "½", "half": .number(2)
        case "1/1", "whole": .number(4)
        default: nil
        }
    }

    private static func grid(_ text: String) -> Value? {
        switch text {
        case "": return .open
        case "free", "off": return .grid(.free, snap: 0)
        case "8", "1/8", "⅛", "eighth": return .grid(.eighth, snap: 1)
        case "16", "1/16", "sixteenth", "on": return .grid(.sixteenth, snap: 1)
        case "triplet", "1/8t": return .grid(.triplet, snap: 1)
        case "¼", "quarter": return .division(4)
        case "1/4t": return .division(6)
        case "1/16t": return .division(24)
        case "1/32t": return .division(48)
        default:
            let digits = text.hasPrefix("1/") ? text.dropFirst(2) : text[...]
            guard digits.allSatisfy(\.isNumber), let n = Int(digits), gridDivisions.contains(n) else { return nil }
            return .division(n)
        }
    }

    private static func snap(_ text: String) -> Value? {
        if let value = SummonValue(text) { return .grid(nil, snap: min(1, value.percent / 100)) }
        return grid(text)
    }

    private static func tone(_ text: String) -> Value? {
        if text.isEmpty { return .open }
        let scales: [String: TonalScale] = [
            "minor": .minor, "min": .minor, "major": .major, "maj": .major,
            "blues": .blues, "dorian": .dorian, "mixolydian": .mixolydian, "mixo": .mixolydian,
            "minorpentatonic": .pentMin, "pentmin": .pentMin,
            "majorpentatonic": .pentMaj, "pentmaj": .pentMaj, "pentatonic": .pentMaj,
            "chromatic": .chromatic,
            "chrom": .chromatic, "free": .free
        ]
        if let scale = scales[text] { return .tone(nil, scale) }
        let aliases: [String: TonalKey] = ["db": .cSharp, "d#": .eFlat, "gb": .fSharp, "g#": .aFlat, "a#": .bFlat]
        for n in [2, 1] where text.count >= n {
            let spelling = String(text.prefix(n))
            guard let key = aliases[spelling] ?? TonalKey.allCases.first(where: { $0.rawValue.lowercased() == spelling }) else { continue }
            let rest = String(text.dropFirst(n))
            if rest.isEmpty { return .tone(key, nil) }
            if let scale = scales[rest] { return .tone(key, scale) }
        }
        return nil
    }
}
