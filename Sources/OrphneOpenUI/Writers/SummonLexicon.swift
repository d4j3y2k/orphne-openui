import Foundation

// Summon: one written word summons the controls for an idea. This is the
// instant path's table: words to ideas, and ideas to the instrument's targets. It is data: no model reads it.

/// One idea a word can mean, and the targets that have to do with it, most wanted first.
public struct SummonIdea: Sendable, Equatable {
    /// The idea's name (`space`).
    public var name: String
    /// The words that mean it. Directional words ("louder", "darker") summon the same controls as plain ones.
    public var words: [String]
    /// The targets, most wanted first.
    public var targets: [ControlTarget]

    /// An idea called `name`, meant by `words`, with its `targets`.
    public init(_ name: String, words: [String], targets: [ControlTarget]) {
        self.name = name
        self.words = words
        self.targets = targets
    }
}

/// The instant path's table: written words to ideas, and ideas to the instrument's targets. Data, no model.
public enum SummonLexicon {
    /// The table, in order: when two ideas match equally well, the earlier one wins.
    ///
    /// `velocity` is in no idea: a velocity fader replaces every drawn height, so it cannot appear without
    /// changing the sound.
    public static let ideas: [SummonIdea] = [
        SummonIdea("sustain", words: ["sustain", "hold", "long", "longer", "short", "shorter", "tight", "ring", "decay", "release", "tail"],
                   targets: [.decay, .tail, .room]),
        SummonIdea("filter", words: ["filter", "cutoff", "lowpass", "highpass", "lpf", "hpf", "dark", "darker", "bright", "brighter", "muffled"],
                   targets: [.lpf, .hpf, .tone]),
        SummonIdea("tone", words: ["tone", "colour", "color", "timbre", "metal", "metallic"], targets: [.tone, .metal, .punch]),
        SummonIdea("swing", words: ["swing", "shuffle", "groove", "bounce"], targets: [.swing, .late]),
        SummonIdea("feel", words: ["drunk", "drunker", "loose", "lazy", "lazier", "sloppy", "human"], targets: [.drunk, .late, .swing]),
        SummonIdea("drive", words: ["drive", "dirt", "dirty", "distortion", "crunch", "grit", "fuzz"], targets: [.drive, .level]),
        SummonIdea("delay", words: ["delay", "echo", "dub"], targets: [.delay, .delayTime, .delayFeedback, .room]),
        SummonIdea("time", words: ["time"], targets: [.delayTime]),
        SummonIdea("feedback", words: ["feedback", "repeats"], targets: [.delayFeedback]),
        SummonIdea("space", words: ["reverb", "room", "space", "wet", "hall"], targets: [.room, .roomDepth, .roomSize, .tail]),
        SummonIdea("depth", words: ["depth"], targets: [.roomDepth]),
        SummonIdea("size", words: ["size"], targets: [.roomSize]),
        SummonIdea("loudness", words: ["louder", "loud", "volume", "level", "gain", "quieter", "quiet", "softer", "soft"],
                   targets: [.gain, .level]),
        SummonIdea("punch", words: ["punch", "punchy", "snap", "hard", "harder"], targets: [.punch, .drive]),
        // An envelope's attack is never Drive: Punch where the instrument has it, and nothing where it has not.
        SummonIdea("attack", words: ["attack"], targets: [.punch]),
        SummonIdea("open", words: ["open", "closed", "close"], targets: [.open, .decay]),
        // TONAL: only a lane with notes has these (`ControlTarget.tonalOnly`), so on a drum lane the words summon nothing.
        SummonIdea("pitch", words: ["transpose", "pitch", "octave", "semitone"], targets: [.transpose, .octave]),
        SummonIdea("glide", words: ["glide", "slide", "portamento", "legato"], targets: [.glide]),
    ]

    /// How a written word matched the table.
    public struct Match: Sendable, Equatable {
        /// The idea it matched.
        public var idea: SummonIdea
        /// The table's word it matched.
        public var word: String
        /// 0 for the word itself or a plain ending of it; the number of edits for a misspelling.
        public var distance: Int
    }

    /// The idea a written word means, or nil. Case and anything but letters are ignored.
    ///
    /// In order: the word itself; the word without a plain ending (`filters`, `sustained`); a misspelling, one
    /// edit for five letters or more and two for eight or more; a prefix of four letters or more that only one
    /// idea has (`sust`).
    ///
    /// - Parameter isRealWord: says whether the text is a word in its own right. A real word is never treated as
    ///   a misspelling of another ("light" is not "tight"); it is left for a router. The app passes its spelling
    ///   checker; with nil, misspellings are always tried.
    public static func match(_ written: String, isRealWord: ((String) -> Bool)? = nil) -> Match? {
        let word = normalized(written)
        guard word.count >= 3 else { return nil }
        if let exact = exactly(word) { return exact }
        let allowed = word.count >= 8 ? 2 : (word.count >= 5 ? 1 : 0)
        if allowed > 0, isRealWord?(word) != true {
            var best: Match?
            for idea in ideas {
                for candidate in idea.words where abs(candidate.count - word.count) <= allowed {
                    let distance = edits(word, candidate)
                    if distance <= allowed, distance < (best?.distance ?? .max) { best = Match(idea: idea, word: candidate, distance: distance) }
                }
            }
            if let best { return best }
        }
        if word.count >= 4 {
            let starts = ideas.compactMap { idea in idea.words.first { $0.hasPrefix(word) }.map { Match(idea: idea, word: $0, distance: 0) } }
            if starts.count == 1 { return starts[0] }
        }
        return nil
    }

    /// For what the handwriting reader returns, which may be a few words though one is all that is asked for:
    /// the first of them that means something ("more swing here" is `swing`), and what it matched.
    ///
    /// In a phrase a word counts only as itself or with a plain ending. Three words give a misspelling three
    /// chances to be read into something that was never written.
    public static func match(phrase: String, isRealWord: ((String) -> Bool)? = nil) -> (word: String, match: Match)? {
        let words = phrase.split(whereSeparator: { !$0.isLetter }).map { String($0).lowercased() }
        guard words.count > 1 else { return match(phrase, isRealWord: isRealWord).map { (normalized(phrase), $0) } }
        // A control qualified by its send ("delay time 40") wins over
        // the send alone. Handwriting can split a word anywhere, too.
        let joined = words.joined()
        if let exact = find(joined) { return (exact.word, exact) }
        for word in words.prefix(4) where word.count >= 3 {
            if let exact = exactly(word) { return (word, exact) }
        }
        return nil
    }

    private static let endings = ["s", "ed", "d", "ing", "ness"]

    /// The idea a word means as itself or with a plain ending (`filters`, `sustained`), and nothing looser.
    private static func exactly(_ word: String) -> Match? {
        if let exact = find(word) { return exact }
        for ending in endings where word.hasSuffix(ending) && word.count - ending.count >= 3 {
            if let stem = find(String(word.dropLast(ending.count))) { return stem }
        }
        return nil
    }

    /// Lower case, letters only.
    public static func normalized(_ written: String) -> String {
        String(written.lowercased().filter { $0.isLetter })
    }

    // These are phrases, not longer spellings. "delay" and "reverb"
    // still act as the pen lifts, before a second word arrives.
    private static let qualified = [
        "delaytime": "time", "echotime": "time", "delayfeedback": "feedback", "echofeedback": "feedback",
        "reverbdepth": "depth", "roomdepth": "depth", "roomsize": "size", "reverbsize": "size"
    ]

    private static func find(_ written: String) -> Match? {
        let word = qualified[written] ?? written
        for idea in ideas where idea.words.contains(word) { return Match(idea: idea, word: word, distance: 0) }
        return nil
    }

    /// Edit distance where swapping two neighbouring letters is one edit ("sustian").
    static func edits(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        guard !a.isEmpty, !b.isEmpty else { return max(a.count, b.count) }
        var rows = [[Int]](repeating: [Int](repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in 0...a.count { rows[i][0] = i }
        for j in 0...b.count { rows[0][j] = j }
        for i in 1...a.count {
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                rows[i][j] = min(rows[i - 1][j] + 1, rows[i][j - 1] + 1, rows[i - 1][j - 1] + cost)
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] { rows[i][j] = min(rows[i][j], rows[i - 2][j - 2] + 1) }
            }
        }
        return rows[a.count][b.count]
    }

    /// The name on a summoned fader. The ones that go with a send have Orphne's own names; ◇ marks the one
    /// room every block of the song shares.
    public static func label(for target: ControlTarget) -> String {
        switch target {
        case .lpf: "Low-pass"
        case .hpf: "High-pass"
        case .roomSize: "Size ◇"
        case .roomDepth: "Depth"
        case .delayTime: "Time"
        case .delayFeedback: "Dub"
        case .vibratoRate: "Vibrato rate"
        default: target.rawValue.prefix(1).uppercased() + target.rawValue.dropFirst()
        }
    }

    /// ONE WORD, ONE CONTROL: an effect's own name summons that effect's sliders and nothing that only
    /// goes well with it. "delay" is the send, its time and how much comes round; "reverb" the send, the depth and
    /// the room's size; "drive" the drive; "lpf" and "hpf" one filter each, "filter" the two. A word that describes
    /// a sound ("dark", "long", "punchy") still summons everything its idea has.
    public static func targets(for match: Match) -> [ControlTarget] {
        switch match.idea.name {
        case "delay": return [.delay, .delayTime, .delayFeedback]
        case "space": return [.room, .roomDepth, .roomSize]
        case "drive": return [.drive]
        case "filter":
            switch match.word {
            case "lpf", "lowpass", "cutoff": return [.lpf]
            case "hpf", "highpass": return [.hpf]
            case "filter": return [.lpf, .hpf]
            default: return match.idea.targets
            }
        default: return match.idea.targets
        }
    }

    /// The one control a word means first: what a number written beside it sets. A word that is itself the name
    /// of one of its idea's controls means that one ("tail 40" sets the tail, though "tail" summons the sustain
    /// controls); any other word means the idea's first.
    public static func main(for match: Match) -> ControlTarget {
        let named: [String: ControlTarget] = ["highpass": .hpf, "lowpass": .lpf, "cutoff": .lpf, "level": .level,
                                              "volume": .level, "dub": .delayFeedback]
        if let own = named[match.word] ?? ControlTarget(rawValue: match.word), match.idea.targets.contains(own) { return own }
        return targets(for: match)[0]
    }

    /// A written word with, perhaps, a number beside it.
    public struct Reading: Sendable, Equatable {
        /// The word as written, lower case.
        public var word: String
        /// How the word matched the table.
        public var match: Match
        /// The number written with it, if any.
        public var value: SummonValue?
    }

    /// What the handwriting reader returned, as a word of the table and the number written with it, if any:
    /// "reverb 55", "Reverb .55", "reverb: 55%", "delay30". The word is found as `match(phrase:)` finds it.
    public static func read(phrase: String, isRealWord: ((String) -> Bool)? = nil) -> Reading? {
        guard let found = match(phrase: phrase, isRealWord: isRealWord) else { return nil }
        return Reading(word: found.word, match: found.match, value: amount(in: phrase, for: found.match))
    }

    /// For a text the handwriting reader thought possible without putting it first (PencilKit's other candidates):
    /// as `read(phrase:)`, but every word counts only as itself or with a plain ending, never as a misspelling or
    /// the start of a longer word. A near miss of a guess would read in a word that was never written.
    public static func readExactly(phrase: String) -> Reading? {
        let words = phrase.split(whereSeparator: { !$0.isLetter }).map { String($0).lowercased() }
        for word in words.prefix(4) where word.count >= 3 {
            if let match = exactly(word) { return Reading(word: word, match: match, value: amount(in: phrase, for: match)) }
        }
        return nil
    }

    /// The recognizer can put spaces inside the number or unit. Only
    /// combine them when the complete suffix belongs to a filter.
    private static func amount(in phrase: String, for match: Match) -> SummonValue? {
        if SummonValue.filterRange(main(for: match)) != nil {
            let compact = phrase.filter { !$0.isWhitespace && $0 != ":" }
            if compact.lowercased().hasPrefix(match.word) {
                let digits = String(compact.dropFirst(match.word.count))
                if let value = SummonValue.frequency(digits) ?? SummonValue(SummonValue.correctingDigits(in: digits)) {
                    return value
                }
            }
        }
        return SummonValue.first(in: phrase)
    }

    /// Where a fader sits when the instrument reports no value for its target: the value that changes least.
    /// (`swing` rests at the lane's own swing, which the caller knows.)
    public static func resting(_ target: ControlTarget) -> Double {
        switch target {
        case .gain: 1
        case .swing, .drunk, .late, .roomDepth, .transpose, .octave, .glide: 0
        case .vibratoRate: 3
        default: 0.5
        }
    }
}

/// A number written beside a word: "55", "55%", "0.55" and ".55" all mean 55%.
///
/// A number with a point, up to 1, is a fraction; any other is a percentage. What the percentage comes to on a
/// control depends on the control (`resolved(for:)`), and a number past the end of its travel stops at the end.
public struct SummonValue: Sendable, Equatable {
    /// The number as written.
    public var written: String
    /// What it means, as a percentage. Not held to 0-100: "140" is 140.
    public var percent: Double
    /// A minus sign was written right before it ("octave -1"). It matters only to a control a number sets as it
    /// stands (`ControlTarget.counted`); a percentage has no sign.
    public var isNegative = false

    /// A number as written, and what it means as a percentage.
    public init(written: String, percent: Double, isNegative: Bool = false) {
        self.written = written
        self.percent = percent
        self.isNegative = isNegative
    }

    /// The number as it stands, with its sign, for a control that counts steps: "2" is 2, "-1" is -1, "0.5" is 0.5.
    var count: Double {
        let digits = written.filter { $0.isNumber || $0 == "." || $0 == "," }.replacingOccurrences(of: ",", with: ".")
        let number = Double(digits.hasPrefix(".") ? "0" + digits : digits) ?? percent
        return isNegative ? -number : number
    }

    private static let lookalikes: [Character: Character] = ["O": "0", "o": "0", "l": "1", "I": "1"]

    /// Correct only a number with at least one real digit. Keep every other
    /// character for the caller's whole-value validation.
    static func correctingDigits(in token: String) -> String {
        guard token.contains(where: { $0.isASCII && $0.isNumber }),
              !token.contains(where: { $0.isLetter && lookalikes[$0] == nil }) else { return token }
        return String(token.map { lookalikes[$0] ?? $0 })
    }

    /// One written number. Nil for anything else: no digit, two points, letters.
    public init?(_ text: String) {
        var body = text.trimmingCharacters(in: .whitespaces)
        let isPercent = body.hasSuffix("%")
        if isPercent { body.removeLast() }
        body = body.replacingOccurrences(of: ",", with: ".")
        while body.hasSuffix(".") { body.removeLast() }
        guard body.contains(where: \.isNumber), body.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }),
              body.filter({ $0 == "." }).count <= 1, let number = Double(body.hasPrefix(".") ? "0" + body : body), number.isFinite else { return nil }
        written = text.trimmingCharacters(in: .whitespaces)
        percent = !isPercent && body.contains(".") && number <= 1 ? number * 100 : number
    }

    /// A frequency suffix is only meaningful on a filter. Keep it off
    /// the ordinary number grammar (tempo, note duration, gain, etc.).
    public static func frequency(_ text: String) -> SummonValue? {
        let compact = text.filter { !$0.isWhitespace }
        let lower = compact.lowercased()
        guard let suffix = ["khz", "hz", "k"].first(where: { lower.hasSuffix($0) }) else { return nil }
        let digits = correctingDigits(in: String(compact.dropLast(suffix.count)))
        guard !digits.contains("%"), var value = SummonValue(digits) else { return nil }
        value.written += suffix
        return value
    }

    public var hasFrequencyUnit: Bool { written.hasSuffix("hz") || written.hasSuffix("k") }

    /// A number in the usual 0–100 travel stays a percentage unless the
    /// writer supplies a unit. Keep fractional Hz distinct from fractions
    /// of the travel, and clamp in Hz before taking a logarithm.
    private var hertz: Double? {
        if hasFrequencyUnit { return count * (written.contains("k") ? 1_000 : 1) }
        return percent > 100 && !written.hasSuffix("%") ? percent : nil
    }

    static let lowPassRange: ClosedRange<Double> = 20...20_000

    static func filterRange(_ target: ControlTarget) -> ClosedRange<Double>? {
        switch target {
        case .lpf: lowPassRange
        case .hpf: 20...2_000
        default: nil
        }
    }

    static func frequency(at position: Double, in range: ClosedRange<Double>) -> Double {
        range.lowerBound * pow(range.upperBound / range.lowerBound, min(1, max(0, position)))
    }

    /// Sound rows take physical units. FX rows take logarithmic travel.
    func cutoff(in range: ClosedRange<Double>) -> Double {
        if let hz = hertz { return min(range.upperBound, max(range.lowerBound, hz)) }
        return Self.frequency(at: percent / 100, in: range)
    }

    /// The value on a control, and whether the number was past the end of its travel. A percentage is of the
    /// control's whole travel, except that 100 on a gain is "as loud as drawn" (150 is half as loud again).
    public func resolved(for target: ControlTarget) -> (value: Double, clamped: Bool) {
        if let band = Self.filterRange(target), let hz = hertz {
            let held = cutoff(in: band)
            return (log(held / band.lowerBound) / log(band.upperBound / band.lowerBound), held != hz)
        }
        let range = ControlRange.of(target)
        if ControlTarget.counted.contains(target) {
            // Steps, as written and whole: "transpose 2" is two semitones up.
            let wanted = count.rounded()
            let value = min(max(wanted, range.lowerBound), range.upperBound)
            return (value, abs(value - wanted) > 1e-9)
        }
        let wanted = target == .gain ? percent / 100 : range.lowerBound + percent / 100 * (range.upperBound - range.lowerBound)
        let value = min(max(wanted, range.lowerBound), range.upperBound)
        return (value.rounded(toPlaces: 2), abs(value - wanted) > 1e-9)
    }

    /// Use the frequency heard, including when the amount hit a limit.
    public static func displayText(_ value: Double, of target: ControlTarget) -> String {
        if let band = filterRange(target) { return "\(Int(frequency(at: value, in: band).rounded())) Hz" }
        return percentText(value, of: target)
    }

    /// How a value reads back as the percentage it was written as: "55%". A counted control reads back as its
    /// steps: "+2", "-1", "0".
    public static func percentText(_ value: Double, of target: ControlTarget) -> String {
        if ControlTarget.counted.contains(target) {
            // A sign only where the control goes both ways from 0: "+2" semitones, but "5" waves a beat.
            let steps = Int(value.rounded())
            return steps > 0 && ControlRange.of(target).lowerBound < 0 ? "+\(steps)" : "\(steps)"
        }
        let range = ControlRange.of(target)
        let percent = target == .gain ? value * 100 : (value - range.lowerBound) / (range.upperBound - range.lowerBound) * 100
        return "\(Int(percent.rounded()))%"
    }

    /// The first number in what the handwriting reader returned. It reads a zero as the letter O now and then,
    /// and a one as l or I: beside a digit or a point those count as the digits they look like ("O.55", "5O").
    /// A point set apart from its digits by a space ("0. 55") still belongs to them.
    public static func first(in phrase: String) -> SummonValue? {
        var tokens: [String] = []
        var negative: [Bool] = []   // per token: a minus sign stood right before it
        var current = ""
        var currentIsNegative = false
        func close() {
            if !current.isEmpty {
                tokens.append(current)
                negative.append(currentIsNegative)
            }
            current = ""
            currentIsNegative = false
        }
        let characters = Array(phrase)
        let minuses: Set<Character> = ["-", "\u{2212}", "\u{2013}"]
        for (index, character) in characters.enumerated() {
            let isNumeric = character.isASCII && character.isNumber || character == "." || character == "," || character == "%"
            if isNumeric {
                if current.isEmpty, index > 0, minuses.contains(characters[index - 1]) { currentIsNegative = true }
                current.append(character)
            } else if let digit = lookalikes[character] {
                // Only between or beside the number's own characters, and never as part of a longer word.
                func numeric(_ offset: Int) -> Bool {
                    let at = index + offset
                    guard characters.indices.contains(at) else { return false }
                    return characters[at].isASCII && characters[at].isNumber || characters[at] == "."
                }
                func letter(_ offset: Int) -> Bool {
                    let at = index + offset
                    return characters.indices.contains(at) && characters[at].isLetter && lookalikes[characters[at]] == nil
                }
                if (numeric(-1) || numeric(1)) && !letter(-1) && !letter(1) { current.append(digit) } else { close() }
            } else {
                close()
            }
        }
        close()
        // "0." and "55" are one number written with a gap.
        var merged: [String] = []
        var mergedNegative: [Bool] = []
        for (token, isNegative) in zip(tokens, negative) {
            if let last = merged.last, last.hasSuffix("."), last.contains(where: \.isNumber), token.first?.isNumber == true {
                merged[merged.count - 1] = last + token
            } else {
                merged.append(token)
                mergedNegative.append(isNegative)
            }
        }
        for (token, isNegative) in zip(merged, mergedNegative) {
            if var value = SummonValue(token) {
                if isNegative {
                    value.isNegative = true
                    value.written = "-" + value.written   // read back as it was written: "octave -1"
                }
                return value
            }
        }
        return nil
    }
}
