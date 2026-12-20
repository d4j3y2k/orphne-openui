// Summon, for a word the table does not know ("dreamy", "punchier", "underwater"): a cloud writer writes the
// panel. This is the one job in the layer that only a model can do. The instrument's table maps a word to a few
// targets; a writer reads a word nobody listed, picks among the targets this lane really has, and sets each
// where the word puts the sound, so the word is heard at once and played from there.
//
// What it writes is held tighter than a mark's patch: `$variables`, Faders on the targets offered and one Panel, all new. The
// gate then holds the panel to its word like any other. Nothing here calls a model: this file is the request's
// text, the rules, and what is offered when no writer can be reached.

import Foundation

/// What a cloud writer is told for a word the table does not know: the request's text, its rules, and what
/// each fader may drive.
public enum SummonPrompt {
    /// One thing a fader may drive for a written word.
    public struct Choice: Sendable, Equatable {
        /// The target.
        public var target: ControlTarget
        /// Where it stands now.
        public var value: Double
        /// The whole canvas's own (a send's size): its fader names no lane.
        public var wide: Bool

        /// A choice of `target`, standing at `value`.
        public init(_ target: ControlTarget, value: Double, wide: Bool = false) {
            self.target = target
            self.value = value
            self.wide = wide
        }
    }

    /// Everything a fader could drive where the word was written, with where each stands now. The same reading
    /// of the canvas as `W0Templates.summon`: a target something drawn is already moving is left out, since a
    /// fader on it would not be heard.
    public static func choices(for request: SummonRequest, program: String, canvas: Gate.Canvas, config: FreehandConfig,
                               hits: [HitSummary], canvasControls: [CanvasControl] = []) -> [Choice] {
        let statements = ProgramText.statements(in: program)
        let lane = request.lane
        let laneStatement = lane.flatMap { W0Templates.laneStatement(for: $0, in: statements) }
        let lanes = lane.map { [$0] } ?? config.lanes.map(\.name)
        let mine = hits.filter { $0.sub == 0 && lanes.contains($0.lane) }
        var out: [Choice] = []
        for target in ControlTarget.allCases where target != .velocity {
            let range = ControlRange.of(target)
            func held(_ value: Double) -> Double { min(max(value, range.lowerBound), range.upperBound).rounded(toPlaces: 2) }
            let lanesOwn = lane.flatMap { lane in canvasControls.first { $0.target == target && $0.lane == lane } }
            if let own = lanesOwn ?? canvasControls.first(where: { $0.target == target && $0.lane == nil }) {
                if own.isDrawn || (own.lane != nil && laneStatement == nil) { continue }
                out.append(Choice(target, value: held(own.value), wide: own.lane == nil))
            } else {
                // TONAL: transpose, octave and glide are a lane with notes' own, offered only where the instrument reports them.
                if ControlTarget.canvasOnly.contains(target) || ControlTarget.tonalOnly.contains(target) || (lane != nil && laneStatement == nil) { continue }
                if let ink = target.inkTarget, !lanes.contains(where: { (canvas.targets[$0] ?? []).contains(ink) }) { continue }
                let playing = mine.compactMap { $0.values[target.rawValue] }
                if let first = playing.first, playing.contains(where: { abs($0 - first) > 1e-6 }) { continue }
                let resting = target == .swing ? (config.lanes.first { lanes.contains($0.name) }?.swingMs ?? 0) : SummonLexicon.resting(target)
                out.append(Choice(target, value: held(playing.first ?? resting)))
            }
        }
        return out
    }

    /// What a target does, in a few words, for a writer choosing among them: which way is more, and what the
    /// ends mean. The request gives one beside each target it offers.
    public static func note(for target: ControlTarget) -> String {
        switch target {
        case .velocity: "how hard the hits play"
        case .open: "how open the hat rings"
        case .decay: "how long each hit rings"
        case .metal: "how metallic the hit is"
        case .punch: "the snap of the attack"
        case .tone: "the drum's own brightness"
        case .tail: "the length of the hit's tail"
        case .late: "how far behind the beat"
        case .lpf: "low-pass filter: 1 is open, lower is darker and more muffled"
        case .hpf: "high-pass filter: 0 is open, higher is thinner"
        case .delay: "echo send"
        case .room: "reverb send"
        case .drive: "distortion"
        case .level: "overall volume"
        case .gain: "the lane's volume, 1 as drawn"
        case .swing: "how late the off-beats play, in ms"
        case .drunk: "loose, uneven timing"
        case .roomSize: "how long the reverb rings"
        case .roomDepth: "how far back the sound sits in the room"
        case .delayTime: "echo spacing: 0 a sixteenth, 1 a quarter note"
        case .delayFeedback: "how long the echoes repeat"
        case .transpose: "semitones up or down, whole numbers, 0 as drawn"
        case .octave: "octaves up or down, whole numbers, 0 as drawn"
        case .glide: "how long each note slides from the one before, in beats"
        case .vibratoRate: "how fast a lead's vibrato waves, in waves a beat"
        }
    }

    /// The first user turn for a written word: the word, the names to use, and what a fader may drive there. It
    /// is short on purpose. The rules and examples are the system prompt's (`OrphneLibrary.panelPrompt`), the same
    /// for every word, and the program is not sent: a panel only adds, under names nothing else has.
    ///
    /// - Parameters:
    ///   - panel: the name the panel statement takes (`p9`).
    ///   - suffix: what each new name ends in (`9`), so nothing collides with what is in the program.
    ///   - laneStatement: the statement of the lane the word lies over (`hats`), if it lies over one.
    public static func request(_ request: SummonRequest, panel: String, suffix: String, choices: [Choice], laneStatement: String?) -> String {
        let word = SummonLexicon.normalized(request.word)
        let mark = request.mark.id
        let place = request.lane.map { "over the \($0) lane" } ?? "over no lane, so it is for every lane"
        var out = ["The word \"\(word)\", mark \(mark), written \(place). Name the panel \(panel), and end every other new name with \(suffix).", ""]
        func list(_ some: [Choice]) -> [String] {
            some.map { choice in
                let range = ControlRange.of(choice.target)
                let travel = range == 0...1 ? "" : " (\(format(range.lowerBound))-\(format(range.upperBound)))"
                return "  \(choice.target.rawValue)\(travel), now \(format(choice.value)): \(note(for: choice.target))"
            }
        }
        out.append("What a fader may drive here (0-1 unless a range is given):")
        let own = choices.filter { !$0.wide }, wide = choices.filter(\.wide)
        if !own.isEmpty {
            let whose = request.lane.map { lane in "The \(lane) lane's own" + (laneStatement.map { " (fourth argument `\($0)`)" } ?? "") }
                ?? "Every lane's (no fourth argument)"
            out.append("- \(whose):")
            out += list(own)
        }
        if !wide.isEmpty {
            out.append("- The whole canvas's own (no fourth argument):")
            out += list(wide)
        }
        out += ["", "Write `\(panel) = Panel([\"\(mark)\"], \"\(word)\", [...])` and its controls, then `root = Patch([], [], [], [], [\(panel)])`."]
        return out.joined(separator: "\n")
    }
}

/// What a writer's patch for a word is held to, before the gate sees it: it only adds, and what it adds is one
/// panel and what the panel needs.
enum SummonRules {
    /// - Parameter choices: what the request offered a fader to drive. Given, the panel is held to it: Faders only,
    ///   each on one of those targets by name. A written word builds its panel from the controls the instrument
    ///   already has; a switch that points a fader elsewhere, or a target worked out in an expression, is a kind of
    ///   control it does not have.
    static func issues(in patch: [ProgramStatement], request: SummonRequest, panel: String, suffix: String, program: [ProgramStatement],
                       choices: [SummonPrompt.Choice]? = nil) -> [GateIssue] {
        var issues: [GateIssue] = []
        func add(_ statement: String?, _ message: String) {
            issues.append(GateIssue(step: .values, code: "word", statement: statement, message: message))
        }
        let existing = Set(program.map(\.name))
        var panels: [ProgramStatement] = []
        for statement in patch where statement.name != "root" {
            if statement.isDeletion {
                add(statement.name, "a written word only adds: delete nothing")
            } else if existing.contains(statement.name), statement.name != panel {
                add(statement.name, statement.isState ? "it is already declared: give the new control a new name ending in \(suffix)"
                                                      : "it is already in the program: a written word changes nothing that is there")
            } else if statement.isState {
                continue
            } else if ProgramText.arguments(of: statement.expression, callee: "Panel") != nil {
                panels.append(statement)
            } else if ProgramText.arguments(of: statement.expression, callee: "Fader") == nil,
                      ProgramText.arguments(of: statement.expression, callee: "Toggle") == nil {
                add(statement.name, "a written word's patch holds $variables, Faders and one Panel; this is none of them")
            }
            if let choices, statement.isState == false, statement.isDeletion == false {
                for message in offered(statement.expression, choices: choices) { add(statement.name, message) }
            }
        }
        let wanted = "`\(panel) = Panel([\"\(request.mark.id)\"], \"\(SummonLexicon.normalized(request.word))\", [...])`"
        if panels.count != 1 {
            add(nil, panels.isEmpty ? "there is no panel: write \(wanted)" : "\(panels.count) panels: a word summons one, \(wanted)")
        } else if let only = panels.first {
            if only.name != panel { add(only.name, "name the panel \(panel)") }
            if ProgramText.arguments(of: only.expression, callee: "Panel")?.first?.replacingOccurrences(of: " ", with: "") != "[\"\(request.mark.id)\"]" {
                add(only.name, "the panel's first argument is its word's mark: [\"\(request.mark.id)\"]")
            }
        }
        if !patch.contains(where: { $0.isState && !$0.isDeletion }) {
            add(nil, "the panel has nothing to move: bind at least one Fader to a new $variable")
        }
        if !patch.contains(where: { $0.name == "root" }) {
            add(nil, "there is no root: end with `root = \(OrphneLibrary.rootName)([], [], [], [], [\(panel)])`")
        }
        return issues
    }

    /// What is wrong with the controls in one statement, held to the targets offered: every Fader in it (one written
    /// in a Panel too) drives one of them by name, and there is no Toggle.
    static func offered(_ expression: String, choices: [SummonPrompt.Choice]) -> [String] {
        let allowed = Set(choices.map(\.target))
        let names = choices.map(\.target.rawValue).joined(separator: ", ")
        var out: [String] = []
        if expression.range(of: #"(^|[^A-Za-z0-9_])Toggle\("#, options: .regularExpression) != nil {
            out.append("a written word's panel has no Toggle: write Faders on the targets offered (\(names))")
        }
        for arguments in faders(in: expression) where arguments.count >= 2 {
            let written = arguments[1].trimmingCharacters(in: .whitespaces)
            let target = SummonDirection.unquoted(written)
            if target == written || target.contains(where: { $0.isLetter == false }) {
                out.append("a fader drives one of the targets offered, named in quotes, not \(written): \(names)")
            } else if let found = ControlTarget(rawValue: target), allowed.contains(found) {
                continue
            } else {
                out.append("\"\(target)\" was not offered here: a fader drives one of \(names)")
            }
        }
        return out
    }

    /// The arguments of every `Fader(...)` call in an expression, outside strings.
    static func faders(in expression: String) -> [[String]] {
        let text = Array(expression)
        let callee = Array("Fader(")
        var out: [[String]] = []
        var i = 0
        var quote: Character?
        while i < text.count {
            let ch = text[i]
            if let open = quote {
                if ch == "\\" { i += 1 } else if ch == open { quote = nil }
                i += 1
                continue
            }
            if ch == "\"" || ch == "'" {
                quote = ch
                i += 1
                continue
            }
            let starts = i + callee.count <= text.count && Array(text[i..<(i + callee.count)]) == callee
                && (i == 0 || !(text[i - 1].isLetter || text[i - 1].isNumber || text[i - 1] == "_"))
            guard starts, let close = SummonLanes.closing(of: i + callee.count - 1, in: text) else {
                i += 1
                continue
            }
            out.append(ProgramText.splitTopLevel(String(text[(i + callee.count)..<close])))
            i += callee.count
        }
        return out
    }
}

/// A fader on something that is the whole canvas's names no lane, whatever the writer wrote.
///
/// The request says which targets are the canvas's own (a block's room, echo, drive, level and filters) and that
/// a fader on one takes no fourth argument. A writer asked with no thinking now and then adds the lane the word
/// lies over all the same: `Fader("Dreamy", "room", $dreamy1, hat)`. The gate takes that, since a lane has a room
/// send of its own, and then only the hat sits in the room. The lane is taken off after the reply is whole and
/// before the gate. It is text and a lookup: no model reads or writes it.
public enum SummonLanes {
    /// One fader whose lane was taken off.
    public struct Widened: Sendable, Equatable {
        /// The statement it is written in: its own, or its panel's.
        public var statement: String
        /// The fader's label.
        public var label: String
        /// What it drives.
        public var target: ControlTarget
        /// The lane statement it had named.
        public var lane: String
    }

    /// The patch with the lane taken off every Fader that should name none: one on a target offered as the
    /// whole canvas's, and any fader at all when the word lies over no lane. Faders written inside the Panel
    /// are found too. A fader whose target is not a plain name (a ternary) is left as it is.
    public static func widened(_ patch: [ProgramStatement], request: SummonRequest, choices: [SummonPrompt.Choice]) -> (patch: [ProgramStatement], widened: [Widened]) {
        let wide = Set(choices.filter(\.wide).map(\.target))
        var out = patch
        var widened: [Widened] = []
        for (index, statement) in patch.enumerated() where !statement.isState && !statement.isDeletion && statement.expression.contains("Fader(") {
            let text = Array(statement.expression)
            var rebuilt = ""
            var i = 0
            var quote: Character? = nil
            let callee = Array("Fader(")
            while i < text.count {
                let ch = text[i]
                if let open = quote {
                    rebuilt.append(ch)
                    if ch == "\\", i + 1 < text.count { rebuilt.append(text[i + 1]); i += 1 } else if ch == open { quote = nil }
                    i += 1
                    continue
                }
                if ch == "\"" || ch == "'" { quote = ch }
                let starts = i + callee.count <= text.count && Array(text[i..<(i + callee.count)]) == callee
                    && (i == 0 || !(text[i - 1].isLetter || text[i - 1].isNumber || text[i - 1] == "_"))
                guard starts, let close = closing(of: i + callee.count - 1, in: text) else {
                    rebuilt.append(ch)
                    i += 1
                    continue
                }
                var arguments = ProgramText.splitTopLevel(String(text[(i + callee.count)..<close]))
                if arguments.count == 4, let target = ControlTarget(rawValue: SummonDirection.unquoted(arguments[1])),
                   SummonDirection.unquoted(arguments[1]) != arguments[1], wide.contains(target) || request.lane == nil {
                    widened.append(Widened(statement: statement.name, label: SummonDirection.unquoted(arguments[0]), target: target, lane: arguments[3]))
                    arguments.removeLast()
                    rebuilt += "Fader(" + arguments.joined(separator: ", ") + ")"
                } else {
                    rebuilt += String(text[i...close])
                }
                i = close + 1
            }
            if rebuilt != statement.expression { out[index] = ProgramStatement(name: statement.name, expression: rebuilt) }
        }
        return (out, widened)
    }

    /// The index of the bracket that closes the one at `open`, outside any string.
    fileprivate static func closing(of open: Int, in text: [Character]) -> Int? {
        var depth = 0
        var quote: Character? = nil
        var i = open
        while i < text.count {
            let ch = text[i]
            if let inside = quote {
                if ch == "\\" { i += 1 } else if ch == inside { quote = nil }
            } else if ch == "\"" || ch == "'" {
                quote = ch
            } else if "([{".contains(ch) {
                depth += 1
            } else if ")]}".contains(ch) {
                depth -= 1
                if depth == 0 { return i }
            }
            i += 1
        }
        return nil
    }
}

/// What is said, and offered, when a word the table does not know could not be written.
public struct SummonOffer: Sendable, Equatable {
    /// Why the word could not be written.
    public enum Why: Sendable, Equatable {
        /// A writer is set up, and the device has no network.
        case offline
        /// No writer is set up.
        case noWriter
        /// The writer was asked and nothing came of it.
        case failed(String)
    }

    /// The word's own mark.
    public var mark: String
    /// The word as read, lower case.
    public var word: String
    /// Why it could not be written.
    public var why: Why
    /// The nearest word the table knows (`SummonLexicon.closest`), if there is one: it summons at once.
    public var closest: String?

    /// One sentence for the performer.
    public var text: String {
        switch why {
        case .offline: "“\(word)” needs the cloud writer, and the iPad is offline"
        case .noWriter: "“\(word)” is not a word the iPad knows, and no cloud writer is set up"
        case .failed(let reason): "“\(word)” · \(reason)"
        }
    }
}

extension SummonLexicon {
    /// Words the table leaves to a writer, and the idea nearest each. They are not in `ideas` on purpose: each
    /// asks for more than one idea's controls, set somewhere, which is what a writer is for. This is only what
    /// is offered when no writer can be reached.
    static let near: [String: String] = [
        "dreamy": "space", "dream": "space", "hazy": "space", "airy": "space", "wide": "space", "wider": "space", "huge": "space",
        "distant": "space", "washed": "space", "washy": "space", "cathedral": "space",
        "underwater": "filter", "submerged": "filter", "muddy": "filter", "warm": "filter", "warmer": "filter", "thin": "filter",
        "thinner": "filter", "crisp": "filter", "telephone": "filter",
        "snappy": "punch", "aggressive": "drive", "angry": "drive", "heavy": "drive", "heavier": "drive", "nasty": "drive",
        "fat": "drive", "fatter": "drive", "bouncy": "swing", "wonky": "feel", "messy": "feel", "tipsy": "feel",
        "gentle": "loudness", "gentler": "loudness", "big": "loudness", "bigger": "loudness",
        "spacey": "delay", "trippy": "delay", "choppy": "sustain", "staccato": "sustain", "smooth": "sustain",
    ]

    /// The nearest word the table knows to one it does not: by meaning for the words in `near`, else by a shared
    /// stem ("punchier" is near "punch"). Nil for a word the table knows, and when nothing is near.
    public static func closest(to written: String) -> String? {
        let word = normalized(written)
        guard word.count >= 3, match(word, isRealWord: { _ in true }) == nil else { return nil }
        if let name = near[word], let idea = ideas.first(where: { $0.name == name }) { return idea.words[0] }
        var best: (word: String, shared: Int)?
        for idea in ideas {
            for candidate in idea.words {
                let shared = zip(word, candidate).prefix { $0 == $1 }.count
                if shared >= 4, shared >= candidate.count - 1, shared > (best?.shared ?? 0) { best = (candidate, shared) }
            }
        }
        return best?.word
    }
}

// MARK: - Scope: a panel's faders put on other instruments

public extension SummonLanes {
    /// The panel with its faders on `lanes` (lane statements; none means everyone), as the statements that change.
    /// Empty when nothing does.
    ///
    /// - A fader each of those instruments has of its own (`own`) is written once for each of them, all on the
    ///   one variable, so one hand moves them together. One the instruments do not have stays where it is.
    /// - With no lanes, a fader the whole canvas has (`wide`) names no lane. One that only an instrument has (a
    ///   gain, a transpose) stays on its instruments.
    /// - The same fader on several instruments (same label, target and value) is one fader for this: it is
    ///   taken together and written again together. The first keeps its statement; the others are written
    ///   inside the panel.
    /// - Anything else in the panel (a switch, a fader on a target that is not a plain name) is left as it is.
    static func rescoped(panel: String, in statements: [ProgramStatement], to lanes: [String],
                         own: (ControlTarget, String) -> Bool, wide: (ControlTarget) -> Bool) -> [ProgramStatement] {
        struct Found {
            var item: String
            var name: String?
            var label: String, target: String, value: String
            var lane: String?
            var key: String { [label, target, value].joined(separator: "\u{1}") }
        }
        func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard let at = statements.first(where: { $0.name == panel }),
              let arguments = ProgramText.arguments(of: at.expression, callee: "Panel"), arguments.count == 3 else { return [] }
        let list = trimmed(arguments[2])
        guard list.hasPrefix("["), list.hasSuffix("]") else { return [] }
        let items = ProgramText.splitTopLevel(String(list.dropFirst().dropLast())).map(trimmed).filter { !$0.isEmpty }
        let found: [(item: String, fader: Found?)] = items.map { item in
            let named = statements.first { $0.name == item }
            guard let parts = ProgramText.arguments(of: named?.expression ?? item, callee: "Fader")?.map(trimmed), parts.count == 3 || parts.count == 4 else { return (item, nil) }
            return (item, Found(item: item, name: named?.name, label: parts[0], target: parts[1], value: parts[2], lane: parts.count == 4 ? parts[3] : nil))
        }
        var groups: [String: [Found]] = [:]
        for case let fader? in found.map(\.fader) { groups[fader.key, default: []].append(fader) }

        var out: [String] = []
        var changed: [ProgramStatement] = []
        var done = Set<String>()
        for entry in found {
            guard let fader = entry.fader else { out.append(entry.item); continue }
            guard done.insert(fader.key).inserted, let members = groups[fader.key] else { continue }
            let had = members.map(\.lane)
            var next = had
            let plain = SummonDirection.unquoted(fader.target)
            if plain != fader.target, let target = ControlTarget(rawValue: plain) {
                if lanes.isEmpty {
                    if wide(target) { next = [nil] }
                } else {
                    let theirs = lanes.filter { own(target, $0) }
                    if !theirs.isEmpty { next = theirs }
                }
            }
            guard next != had else { out += members.map(\.item); continue }
            let kept = members.first { $0.name != nil }?.name
            for (index, lane) in next.enumerated() {
                let expression = "Fader(\(fader.label), \(fader.target), \(fader.value)\(lane.map { ", \($0)" } ?? ""))"
                if index == 0, let kept {
                    changed.append(ProgramStatement(name: kept, expression: expression))
                    out.append(kept)
                } else {
                    out.append(expression)
                }
            }
            // A second statement of the same fader has nothing to say any more.
            for name in members.compactMap(\.name) where name != kept { changed.append(ProgramStatement(name: name, expression: "null")) }
        }
        let expression = "Panel(\(trimmed(arguments[0])), \(trimmed(arguments[1])), [\(out.joined(separator: ", "))])"
        if expression != at.expression { changed.append(ProgramStatement(name: panel, expression: expression)) }
        return changed.filter { change in statements.first { $0.name == change.name }?.expression != change.expression }
    }
}
