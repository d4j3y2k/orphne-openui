// What a cloud writer is told about one mark: its context packet, as text. No picture of the canvas is sent.

/// What a cloud writer is told about one mark, as text. No picture of the canvas is sent.
public enum MarkPrompt {
    /// The first user turn for a mark.
    ///
    /// - Parameters:
    ///   - applied: the template patch already playing for this mark, if W0 read it.
    ///   - hits: the hits the instrument plays now (`preview`), from which the ones under the mark are listed.
    ///   - limits: the gate's limits, for which lanes the mark covers enough to carry a reading.
    public static func request(_ request: MarkRequest, program: String, state: ProgramState, canvas: CanvasDescription,
                               hits: [HitSummary], applied: TemplatePatch?, limits: GateLimits = .standard) -> String {
        var out: [String] = ["Current program:", program, ""]
        if !state.values.isEmpty {
            let moved = state.values.keys.sorted().map { name -> String in
                switch state.values[name]! {
                case .number(let n): "\(name) = \(format(n))"
                case .bool(let b): "\(name) = \(b)"
                }
            }
            out += ["The performer has set: \(moved.joined(separator: ", ")). Never re-declare these.", ""]
        }
        let lanes = canvas.lanes.map { "\($0.name) (\($0.family))" }.joined(separator: ", ")
        out.append("Canvas: \(format(canvas.loopBeats)) beats at \(format(canvas.tempo)) BPM. Lanes: \(lanes).")
        let mark = request.mark
        let under = hits.filter { mark.lanes.contains($0.lane) && $0.sub == 0 && $0.drawnBeat >= mark.span.from - 0.125 && $0.drawnBeat <= mark.span.to + 0.125 }
        if under.isEmpty {
            out.append("No hits lie under the mark.")
        } else {
            let list = under.prefix(24).map { "\($0.lane) \(format($0.drawnBeat.rounded(toPlaces: 2))) (\(format($0.velocity.rounded(toPlaces: 2))))" }
            out.append("Hits under the mark, as lane beat (loudness): \(list.joined(separator: ", ")).")
        }
        out += ["", "Mark \(mark.id): \(describe(request)). Recognizer confidence \(format(request.confidence.rounded(toPlaces: 2)))."]
        // Which lanes a reading may sit on, when that is not simply every lane the mark touches.
        let covered = mark.lanes(covering: limits.minLaneCoverage)
        let dipped = mark.lanes.filter { !covered.contains($0) }
        if !dipped.isEmpty {
            out.append("It only dips into \(dipped.joined(separator: " and ")): a reading may sit on \(covered.joined(separator: " or ")) only.")
        }
        if let aim = request.aim {
            let on = aim.lanes.joined(separator: " and ")
            let why = switch aim.reason {
            case .selected: "the instrument in the performer's hand"
            case .covered: "the mark lies over \(aim.lanes.count > 1 ? "their" : "its") hits"
            case .under: "the only hits in the mark's beats are \(aim.lanes.count > 1 ? "theirs" : "its")"
            case .selectedNoHits: "the instrument in the performer's hand; the mark covers no hits"
            case .chosen: "the performer picked it"
            }
            out.append("The instruments share one canvas, where height is loudness and does not pick an instrument. This mark acts on \(on) (\(why)): write readings on \(on) only.")
        }
        if let applied {
            let lines = ProgramText.statements(in: applied.text).filter { $0.name != "root" }.map(\.text)
            out += ["", "A template on the instrument has already applied this plain reading of the mark, and it is playing:"] + lines
            let several = applied.readings.count > 1
            var keep = "Now write your own reading of the mark; it replaces the template's by name. Write \(applied.readings.joined(separator: " and ")) again as "
                + "\(several ? "\(applied.component)s, each" : "a \(applied.component)") with the same marks, span and lane, and give \(several ? "each" : "it") a `says` that names what it does in this music "
                + "(for example where in the bar it falls), in 32 characters or fewer"
            if let variable = applied.variable { keep += ". Keep \(variable) as its amount and do not re-declare it" }
            out.append(keep + ". You may add up to three more statements if the hits under the mark call for them. Delete nothing.")
        }
        out += ["", "Reply with the patch only: the statements, then root. No prose."]
        return out.joined(separator: "\n")
    }

    /// The repair turn: the gate's own messages.
    public static func repair(_ messages: [String]) -> String {
        (["The instrument did not accept that patch:"] + messages.map { "- \($0)" }
            + ["Send only the corrected statements; the lines you already wrote still count."]).joined(separator: "\n")
    }

    /// The mark as measured, in words.
    static func describe(_ request: MarkRequest) -> String {
        let mark = request.mark
        let lanes = mark.lanes.isEmpty ? "no lane" : mark.lanes.joined(separator: ", ")
        func beats(_ from: Double, _ to: Double) -> String { "beats \(format(from.rounded(toPlaces: 2)))–\(format(to.rounded(toPlaces: 2)))" }
        // A mark that crosses lanes is described lane by lane, first lane first: that is the lane it mostly lies on.
        let place = mark.laneSpans.count > 1
            ? "across " + mark.laneSpans.map { "\($0.lane) (\(beats($0.from, $0.to)))" }.joined(separator: " and ") + ", \(beats(mark.span.from, mark.span.to)) in all"
            : "on \(lanes), \(beats(mark.span.from, mark.span.to))"
        return "\(request.word ?? "ink") \(place)"
    }
}
