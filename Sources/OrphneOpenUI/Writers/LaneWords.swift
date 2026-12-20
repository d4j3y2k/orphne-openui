// Writing an instrument's name adds its lane. This is the
// lookup from a written word to one of the lanes the instrument offers, and the patch that puts the new lane in
// the program. It is data and string work: no model reads it.

/// Writing an instrument's name adds its lane: the lookup from a written word to a lane the instrument offers,
/// and the patch that puts the new lane in the program.
public enum LaneWords {
    /// Other things people write for a lane, by the lane's name with its spaces removed.
    static let synonyms: [String: [String]] = [
        "hat": ["hh", "hats", "hihat", "hihats", "closedhat"],
        "openhat": ["openhats", "openhihat"],
        "kick": ["kicks", "kickdrum", "bassdrum"],
        "snare": ["snares", "snaredrum"],
        "clap": ["claps", "handclap"],
        "rim": ["rims", "rimshot"],
        "tom": ["toms"],
        "perc": ["percs", "percussion"],
        "cymbal": ["cymbals", "crash", "ride"],
        "chords": ["chord", "keys"],
        "bass": ["bassline"],
    ]

    /// How a written word named a lane.
    public struct Match: Sendable, Equatable {
        /// The lane's name, as the instrument offers it ("open hat").
        public var lane: String
        /// The word that was written, lower case ("hihats").
        public var word: String
        /// 0 for the name or another word for it; 1 for a misspelling.
        public var distance: Int
    }

    /// Keep digits in lane names. "bass" cannot match "bass 2", and a number is never autocorrected.
    /// Ignore case and spaces, so "Open hat" names `open hat`.
    ///
    /// In order: the name itself, or another word for it; then, for five letters or more, a misspelling one edit
    /// away, unless `isRealWord` says the text is a word of its own. A few written words name a lane only as a
    /// whole ("open hat") or by one of them alone ("add snare").
    public static func match(_ written: String, among offered: [String], isRealWord: ((String) -> Bool)? = nil) -> Match? {
        func key(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }
        let whole = key(written)
        guard whole.count >= 3 || whole == "hh" else { return nil }
        func exact(_ word: String) -> String? {
            offered.first { lane in
                let name = key(lane)
                if name == word || name + "s" == word { return true }
                let base = name.prefix(while: { !$0.isNumber })
                let suffix = name.dropFirst(base.count)
                return (synonyms[String(base)] ?? []).contains { $0 + suffix == word }
            }
        }
        if let lane = exact(whole) { return Match(lane: lane, word: whole, distance: 0) }
        if whole.contains(where: \.isNumber) {
            if whole.hasPrefix("add"), let lane = exact(String(whole.dropFirst(3))) {
                return Match(lane: lane, word: String(whole.dropFirst(3)), distance: 0)
            }
            return nil
        }
        let words = written.split(whereSeparator: { !$0.isLetter }).map { String($0).lowercased() }
        if words.count > 1 {
            for word in words.prefix(4) where word.count >= 3 || word == "hh" {
                if let lane = exact(word) { return Match(lane: lane, word: word, distance: 0) }
            }
            return nil
        }
        guard whole.count >= 5 else { return nil }
        for lane in offered where !lane.contains(where: \.isNumber) {
            let key = SummonLexicon.normalized(lane)
            for candidate in [key] + (synonyms[key] ?? []) where candidate.count >= 5 && SummonLexicon.edits(whole, candidate) == 1 {
                // The dictionary can veto a correction. Leave it cold for
                // unrelated words like "delay" that need no correction.
                guard isRealWord?(whole) != true else { return nil }
                return Match(lane: lane, word: whole, distance: 1)
            }
        }
        return nil
    }
}

extension W0Templates {
    /// The patch that puts a lane the instrument has just added into the program: `snare = Lane("snare", "free", 0)`
    /// and a root that lists it. A piano roll starts on sixteenths. Other instruments start in free time.
    /// Nil if the program already has a statement for that lane.
    public static func addLane(named lane: String, program: String, instrument: CanvasDescription.Lane? = nil) -> (text: String, statement: String)? {
        let statements = ProgramText.statements(in: program)
        guard laneStatement(for: lane, in: statements) == nil, !lane.contains("\""), !lane.isEmpty else { return nil }
        let letters = lane.lowercased().filter { $0.isLetter || $0.isNumber }
        let base = letters.first?.isLetter == true ? letters : "lane" + letters
        let name = fresh(base, taken: Set(statements.map(\.name)))
        // The root lists the lanes it has, in their order, and then the new one: a new lane goes last.
        var lanes: [String] = []
        if let root = statements.first(where: { $0.name == "root" }),
           let first = ProgramText.arguments(of: root.expression, callee: OrphneLibrary.rootName)?.first, first.hasPrefix("["), first.hasSuffix("]") {
            lanes = ProgramText.splitTopLevel(String(first.dropFirst().dropLast())).filter { !$0.isEmpty }
        }
        lanes.append(name)
        let timing = instrument?.family == "melody" && instrument?.tonal != nil ? "\"sixteenth\", 1" : "\"free\", 0"
        let text = "\(name) = Lane(\"\(lane)\", \(timing))\nroot = \(OrphneLibrary.rootName)([\(lanes.joined(separator: ", "))], [], [], [], [])"
        return (text, name)
    }

    /// The patch that takes out lanes the canvas no longer has (the performer removed them, or undid adding them,
    /// in the instrument's own UI): each lane's line, and everything written on it, since a reading or a fader on
    /// a lane that is gone would make the instrument turn every later patch down. `$variables` nothing else reads
    /// go too. Nil if the program has no line for any of them.
    public static func dropLanes(_ gone: [String], program: String) -> String? {
        let statements = ProgramText.statements(in: program)
        var going = gone.compactMap { laneStatement(for: $0, in: statements) }
        guard !going.isEmpty else { return nil }
        // Whatever names something that goes, goes with it, all the way up to the root.
        var grew = true
        while grew {
            grew = false
            for other in statements where other.name != "root" && !other.isState && !going.contains(other.name) {
                guard ProgramText.references(in: other.expression).statements.contains(where: going.contains) else { continue }
                going.append(other.name)
                grew = true
            }
        }
        var lines = going.map { "\($0) = null" }
        let kept = Set(statements.filter { !going.contains($0.name) && !$0.isState }.flatMap { ProgramText.references(in: $0.expression).variables })
        var variables: [String] = []
        for found in statements where going.contains(found.name) {
            for variable in ProgramText.references(in: found.expression).variables where !kept.contains(variable) && !variables.contains(variable) {
                variables.append(variable)
            }
        }
        lines += variables.map { "\($0) = null" }
        lines.append("root = \(OrphneLibrary.rootName)([], [], [], [], [])")
        return lines.joined(separator: "\n")
    }
}
