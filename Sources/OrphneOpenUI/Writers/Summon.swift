// Summon, the instant path: a written word and where it was written become a panel of controls, with no model.
// The patch goes through the gate like any other.
//
// With a number beside the word ("reverb 55"), the word's main control is set to it in the same patch: one step,
// so one undo takes the panel and the value back together.

/// One written word with no mark beside it, as a request: the word's own strokes as a drawn mark (its id, where
/// it sits in beats, and the lane under it, if any) and the word as read.
public struct SummonRequest: Sendable, Equatable {
    /// The word's strokes, as a drawn mark.
    public var mark: CanvasDescription.DrawnMark
    /// The word as read.
    public var word: String
    /// The number written beside the word, if one was: the word's main control is set to it.
    public var value: SummonValue?
    /// The word read as a setting (`tempo 92`), when it is one.
    public var setting: WrittenSettings.Reading?
    /// A selection can own a send and its depth. Room size affects every instrument in the song.
    public var selectedHits = false

    /// A request for `word`, written as `mark`.
    public init(mark: CanvasDescription.DrawnMark, word: String, value: SummonValue? = nil) {
        self.mark = mark
        self.word = word
        self.value = value
    }

    /// A word written over `lane` (nil: over no lane, so its controls are for every lane).
    public init(id: String, word: String, value: SummonValue? = nil, span: BeatSpan, lane: String?) {
        self.init(mark: CanvasDescription.DrawnMark(id: id, kind: .unknown, span: span, lanes: lane.map { [$0] } ?? []), word: word, value: value)
    }

    /// The lane the controls are for, or nil for every lane.
    public var lane: String? { mark.lanes.first }

    /// The header the code view shows: `"sustain" · hat`, `"reverb 55" · hat`.
    public var title: String {
        "\"\(SummonLexicon.normalized(word))\(value.map { " \($0.written)" } ?? "")\" · \(mark.lanes.isEmpty ? "every lane" : mark.lanes.joined(separator: " + "))"
    }
}

/// A summon's patch.
public struct SummonPatch: Sendable, Equatable {
    /// The patch, as OpenUI Lang: a `$variable` per control, the panel, and a root that lists it.
    public var text: String
    /// The panel's statement name (`p3`).
    public var panel: String
    /// The targets its faders drive, in order.
    public var targets: [ControlTarget]
    /// The `$variable`s the patch declares, one per control, in order.
    public var variables: [String]
    /// One sentence for the performer: `"sustain" on hat → Decay, Tail, Room`, or with a number
    /// `"reverb 55" → Room 55% on every lane · with Depth, Size ◇`.
    public var summary: String
    /// The faders that are the whole canvas's (`FreehandInstrumentAPI.canvasControls`): written with no lane.
    public var canvasWide: [ControlTarget] = []
    /// What the written number set, if it set something.
    public var set: Setting?
    /// Why a written number set nothing ("a drawn line is moving the room"), or nil.
    public var unset: String?

    /// One control set from a written number.
    public struct Setting: Sendable, Equatable {
        /// The control's target.
        public var target: ControlTarget
        /// Its `$variable`.
        public var variable: String
        /// The value it was set to.
        public var value: Double
        /// Where the control stood before.
        public var from: Double
        /// The number was past the end of the control's travel, and the value is the end.
        public var clamped: Bool
        /// The number as written.
        public var written: String
    }
}

extension W0Templates {
    /// The most faders a summoned panel gets: a send and everything that goes with it.
    public static let summonFaders = 6

    /// The panel for a written word, or nil when nothing can be summoned: the word means nothing in the table
    /// (and no `targets` were chosen for it), the lane has no statement, or the lane accepts none of the targets.
    ///
    /// - Parameters:
    ///   - targets: targets a router chose for a word the table does not know. Nil: look the word up.
    ///   - config: the live config, for the lanes' own swing.
    ///   - hits: the hits playing now (`preview`), from which each fader's starting value is read.
    ///   - canvasControls: the controls the instrument has outside its hits, as they stand now
    ///     (`FreehandInstrumentAPI.canvasControls`). A fader on one starts where the control stands. The word's
    ///     lane's own is taken where there is one; otherwise the whole canvas's, and that fader names no lane,
    ///     whatever lane the word was written for.
    ///   - isRealWord: see `SummonLexicon.match`.
    public static func summon(for request: SummonRequest, targets chosen: [ControlTarget]? = nil, program: String, canvas: Gate.Canvas,
                              config: FreehandConfig, hits: [HitSummary], canvasControls: [CanvasControl] = [],
                              isRealWord: ((String) -> Bool)? = nil) -> SummonPatch? {
        if let setting = request.setting, setting.control != .faders || request.mark.lanes.count > 1 {
            return settingsPanel(setting, for: request, program: program, canvas: canvas.description, controls: canvasControls)
        }
        let match = SummonLexicon.match(request.word, isRealWord: isRealWord)
        // ONE WORD, ONE CONTROL: an effect's own name asks for that effect's sliders only (`SummonLexicon.targets`).
        guard var wanted = chosen ?? match.map(SummonLexicon.targets), let first = wanted.first else { return nil }
        // The control a written number sets comes first, so it is at the top of the panel and never left off.
        let main = chosen == nil ? (match.map(SummonLexicon.main) ?? first) : first
        wanted.removeAll { $0 == main }
        wanted.insert(main, at: 0)
        if request.selectedHits { wanted.removeAll { $0 == .roomSize } }
        let statements = ProgramText.statements(in: program)
        let lane = request.lane
        let laneStatement = lane.flatMap { W0Templates.laneStatement(for: $0, in: statements) }
        let lanes = lane.map { [$0] } ?? config.lanes.map(\.name)
        let mine = hits.filter { $0.sub == 0 && lanes.contains($0.lane) }

        var faders: [(target: ControlTarget, value: Double, wide: Bool)] = []
        var set: SummonPatch.Setting?
        var unset: String?
        for target in wanted where faders.count < summonFaders && !faders.contains(where: { $0.target == target }) && target != .velocity {
            var value: Double
            var wide = false
            let lanesOwn = lane.flatMap { lane in canvasControls.first { $0.target == target && $0.lane == lane } }
            if let own = lanesOwn ?? canvasControls.first(where: { $0.target == target && $0.lane == nil })
                ?? request.blockSetting(for: target, controls: canvasControls) {
                // Something drawn is moving it: a fader would not be heard. The lane's own needs the lane's line.
                if own.isDrawn {
                    if target == main, request.value != nil { unset = "a drawn line is moving the \(SummonLexicon.label(for: target).lowercased()): erase it to set a number" }
                    continue
                }
                if own.lane != nil, laneStatement == nil { continue }
                (value, wide) = (own.value, own.lane == nil)
            } else {
                // A lane's own. One that only goes with a canvas's send is not here; the lane has to be in the
                // program and accept the target. What only a control sets (gain, swing, drunk) applies everywhere.
                // Nor is one that only a lane with notes has (a transpose on a hat): the instrument says where.
                if ControlTarget.canvasOnly.contains(target) || ControlTarget.tonalOnly.contains(target) || (lane != nil && laneStatement == nil) { continue }
                if let ink = target.inkTarget, !lanes.contains(where: { (canvas.targets[$0] ?? []).contains(ink) }) { continue }
                let playing = mine.compactMap { $0.values[target.rawValue] }
                // An effect ink or a ramp is already drawing this target over the loop: a fader would flatten it.
                if let first = playing.first, playing.contains(where: { abs($0 - first) > 1e-6 }) {
                    if target == main, request.value != nil { unset = "a drawn line is moving the \(SummonLexicon.label(for: target).lowercased()): erase it to set a number" }
                    continue
                }
                value = playing.first ?? (target == .swing ? (config.lanes.first { lanes.contains($0.name) }?.swingMs ?? 0) : SummonLexicon.resting(target))
            }
            let range = ControlRange.of(target)
            value = min(max(value, range.lowerBound), range.upperBound).rounded(toPlaces: 2)
            if target == main, let number = request.value {
                let resolved = number.resolved(for: target)
                set = SummonPatch.Setting(target: target, variable: "", value: resolved.value, from: value, clamped: resolved.clamped, written: number.written)
                value = resolved.value
            }
            faders.append((target, value, wide))
        }
        guard !faders.isEmpty else { return nil }
        if request.value != nil, set == nil, unset == nil { unset = "there is no \(SummonLexicon.label(for: main).lowercased()) here to set" }

        // Names: p3 for mark m3, and $decay3. A panel this word already summoned is replaced by name.
        let digits = String(request.mark.id.filter(\.isNumber))
        var taken = Set(statements.map(\.name))
        let earlier = statements.first { ProgramText.arguments(of: $0.expression, callee: "Panel")?.first == "[\"\(request.mark.id)\"]" }
        let panel = earlier?.name ?? fresh("p\(digits)", taken: taken)
        var lines: [String] = []
        if let earlier {
            for variable in variables(usedOnlyBy: earlier, in: statements) {
                lines.append("\(variable) = null")
                taken.remove(variable)
            }
        }
        var variables: [String] = []
        var controls: [String] = []
        for fader in faders {
            let variable = fresh("$\(fader.target.rawValue)\(digits)", taken: taken)
            taken.insert(variable)
            variables.append(variable)
            lines.removeAll { $0 == "\(variable) = null" }
            lines.append("\(variable) = \(format(fader.value))")
            if set?.target == fader.target { set?.variable = variable }
            let on = fader.wide ? "" : (laneStatement.map { ", \($0)" } ?? "")
            controls.append("Fader(\"\(SummonLexicon.label(for: fader.target))\", \"\(fader.target.rawValue)\", \(variable)\(on))")
        }
        let title = SummonLexicon.normalized(request.word)
        lines.append("\(panel) = Panel([\"\(request.mark.id)\"], \"\(title)\", [\(controls.joined(separator: ", "))])")
        lines.append("root = \(OrphneLibrary.rootName)([], [], [], [], [\(panel)])")
        let names = faders.map { SummonLexicon.label(for: $0.target) }
        var summary = "\"\(title)\" on \(lane ?? "every lane") → \(names.joined(separator: ", "))"
        if let set, let number = request.value {
            let place = faders.first { $0.target == set.target }?.wide == true ? "every lane" : (lane ?? "every lane")
            summary = "\"\(title) \(number.written)\" → \(SummonLexicon.label(for: set.target)) \(SummonValue.displayText(set.value, of: set.target)) on \(place)"
            if set.clamped { summary += " (\(number.written) is past the end)" }
            if names.count > 1 { summary += " · with \(names.dropFirst().joined(separator: ", "))" }
        } else if let unset {
            summary += " · \(unset)"
        }
        return SummonPatch(text: lines.joined(separator: "\n"), panel: panel, targets: faders.map(\.target), variables: variables,
                           summary: summary, canvasWide: faders.filter(\.wide).map(\.target), set: set, unset: unset)
    }

    /// The patch that takes a panel away: the panel and the `$variables` nothing else uses. Nil if `panel` is not
    /// a panel of this program.
    public static func dismiss(panel: String, program: String) -> String? {
        let statements = ProgramText.statements(in: program)
        guard let statement = statements.first(where: { $0.name == panel }),
              ProgramText.arguments(of: statement.expression, callee: "Panel") != nil else { return nil }
        return remove([panel], program: program)
    }

    /// The `$variables` that `statement` reads and no other statement does.
    static func variables(usedOnlyBy statement: ProgramStatement, in statements: [ProgramStatement]) -> [String] {
        let elsewhere = Set(statements.filter { $0.name != statement.name && !$0.isState }.flatMap { ProgramText.references(in: $0.expression).variables })
        var out: [String] = []
        for variable in ProgramText.references(in: statement.expression).variables where !elsewhere.contains(variable) && !out.contains(variable) {
            out.append(variable)
        }
        return out
    }

    static func fresh(_ base: String, taken: Set<String>) -> String {
        var name = base
        var n = 2
        while taken.contains(name) {
            name = "\(base)_\(n)"
            n += 1
        }
        return name
    }
}
