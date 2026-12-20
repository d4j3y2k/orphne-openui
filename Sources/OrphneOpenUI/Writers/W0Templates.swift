// W0: the template writer. It turns one confidently recognized mark into a short patch with no model,
// in well under a millisecond. Its patch goes through the same gate as anyone else's.
//
// W0 is applied first, so a mark is heard within a beat; a cloud writer may then refine the same statement
// ("W0 first, W2 upgrades").

/// A template's patch for one mark.
public struct TemplatePatch: Sendable, Equatable {
    /// The patch, as OpenUI Lang: the reading, its variable if it has one, and a root that lists the reading.
    public var text: String
    /// The reading's statement name (`r7`). For a line across lanes, the reading on the mark's first lane.
    public var reading: String
    /// Every reading the patch writes, first lane first: one, except for a line that covers several lanes
    /// (`r4`, `r4_hats`).
    public var readings: [String]
    /// The component the mark was read as (`Stutter`).
    public var component: String
    /// The `$variable` bound to the reading's amount, when it has one.
    public var variable: String?
    /// One sentence for the performer: "roll ×3 · hat".
    public var summary: String
    /// When the patch should start to sound: the next beat for a small change inside one bar, else the next bar.
    public var moment: ApplyMoment
    /// The pinned Fader for a linked Build. Its dependent readings are a single local gesture.
    public var buildControl: String? = nil
}

/// The templates (W0): a written instruction written as OpenUI Lang on the device, at once, with no model.
/// A template's patch goes through the gate like any writer's.
public enum W0Templates {
    /// Below this the recognizer's reading is not trusted enough to play at once.
    public static let confidenceFloor = 0.6

    /// Geometry alone never requests a sound. A roll needs the written word.
    public static func ghost(for request: MarkRequest, canvas: CanvasDescription? = nil) -> String? {
        request.isWrittenRoll ? "roll?" : nil
    }

    /// The pinned rate fader a vibrato reading brings: it is the reading's own, by name, and goes when the reading does.
    static func vibratoRatePin(of reading: String) -> String { "\(reading)_rate" }

    /// The pins readings own: a Build's filter pin, and a vibrato's rate.
    static func ownPins(of readings: Set<String>, in statements: [ProgramStatement]) -> [ProgramStatement] {
        let rates = Set(readings.map(vibratoRatePin(of:)))
        let build = buildPins(ownedBy: readings, in: statements)
        return build + statements.filter { pin in
            guard rates.contains(pin.name), !build.contains(where: { $0.name == pin.name }),
                  let nested = ProgramText.arguments(of: pin.expression, callee: "Pin")?.last,
                  let args = ProgramText.arguments(of: nested, callee: "Fader"), args.count == 4 else { return false }
            return args[1] == "\"vibratoRate\""
        }
    }

    /// Whether a lane's marks are held lines with a pitch (a lead), which a wave, a line and a circle read along.
    public static func isLine(_ lane: String, on canvas: CanvasDescription) -> Bool {
        guard let described = canvas.lane(named: lane) else { return false }
        return described.family == "lead" && described.tonal != nil
    }

    /// Render an explicit written roll. Neither turn count nor pen height sets its rate.
    public static func patch(for request: MarkRequest, program: String, canvas: CanvasDescription,
                             limits: GateLimits = .standard, current: FreehandOp.Action? = nil) -> TemplatePatch? {
        guard request.isWrittenRoll, request.confidence >= confidenceFloor,
              let canvasLane = request.mark.lanes.first, request.mark.lanes.count == 1 || request.mark.writtenRoll == true else { return nil }
        let statements = ProgramText.statements(in: program)
        guard let lane = laneStatement(for: canvasLane, in: statements),
              let span = snapped(request.mark.span, loop: canvas.loopBeats) else { return nil }
        let taken = Set(statements.map(\.name))
        let reading = readingName(mark: request.mark.id, taken: taken, statements: statements, lane: lane)
        let rate = request.rollRate ?? 3
        guard (1...8).contains(rate) else { return nil }
        let held = statements.first { !$0.isState && $0.expression.hasPrefix("Stutter([\"\(request.mark.id)\"]") }
        let variable: String
        var lines = [String]()
        var heard = rate
        if request.rollRate == nil, let held, let kept = ProgramText.arguments(of: held.expression, callee: "Stutter")?.last,
           kept == ProgramText.references(in: held.expression).variables.first {
            variable = kept
            if case let .stutter(live) = current { heard = live }
        } else {
            variable = freshVariable("roll", taken: taken)
            lines.append("\(variable) = \(rate)")
        }
        var ids: [String] = []
        for name in request.mark.lanes {
            guard let instrument = laneStatement(for: name, in: statements) else { return nil }
            let id = ids.isEmpty ? reading : readingName(mark: request.mark.id, taken: taken.union(ids),
                                                         statements: statements, lane: instrument, further: true)
            let where_ = "\(instrument), \(format(span.from)), \(format(span.to))"
            lines.append("\(id) = Stutter([\"\(request.mark.id)\"], \"roll these hits\", \(where_), \(variable))")
            ids.append(id)
        }
        lines.append("root = \(OrphneLibrary.rootName)([], [], [], [\(ids.joined(separator: ", "))], [])")
        let target = request.mark.lanes.joined(separator: " + ")
        return TemplatePatch(text: lines.joined(separator: "\n"), reading: reading, readings: ids,
                             component: "Stutter", variable: variable, summary: "roll ×\(heard) · \(target)",
                             moment: span.length <= 4 ? .nextBeat : .nextBar)
    }

    /// The name of the program's `Lane` statement for a lane of the canvas (`hats` for "hat").
    static func laneStatement(for lane: String, in statements: [ProgramStatement]) -> String? {
        statements.first { statement in
            ProgramText.arguments(of: statement.expression, callee: "Lane")?.first == "\"\(lane)\""
        }?.name
    }

    /// The span on the 16th grid, inside the loop. The gate holds a reading to its mark within a 16th, so
    /// rounding stays in scope.
    static func snapped(_ span: BeatSpan, loop: Double) -> BeatSpan? {
        var from = min(max(0, (span.from * 4).rounded() / 4), loop)
        var to = min(max(0, (span.to * 4).rounded() / 4), loop)
        if to <= from {
            // A mark narrower than a 16th: give it the 16th it sits in.
            from = min(max(0, (span.from * 4).rounded(.down) / 4), loop - 0.25)
            to = from + 0.25
        }
        return from >= 0 && to <= loop && from < to ? BeatSpan(from: from, to: to) : nil
    }

    /// `r7` for mark `m7`, and `r4_hats` for a further reading of a line, on the lane statement `hats`. A reading
    /// already read from this mark keeps its name, so a second reading replaces it.
    static func readingName(mark: String, taken: Set<String>, statements: [ProgramStatement], lane: String, further: Bool = false) -> String {
        let fromMark = statements.filter { !$0.isState && $0.expression.contains("[\"\(mark)\"]") }
        // Readings are written `Kind(marks, says, lane, ...)`.
        func isOnLane(_ statement: ProgramStatement) -> Bool {
            guard let open = statement.expression.firstIndex(of: "("), statement.expression.hasSuffix(")") else { return false }
            let arguments = ProgramText.splitTopLevel(String(statement.expression[statement.expression.index(after: open)...].dropLast()))
            return arguments.count > 2 && arguments[2] == lane
        }
        if let existing = fromMark.first(where: isOnLane) { return existing.name }
        if !further, fromMark.count == 1 { return fromMark[0].name }
        let digits = mark.drop { !$0.isNumber }
        let plain = digits.isEmpty || !digits.allSatisfy(\.isNumber) ? "r_" + mark.filter { $0.isLetter || $0.isNumber } : "r" + digits
        // The mark's first reading has the plain name; a further one says which lane it is on.
        let base = further ? "\(plain)_\(lane)" : plain
        var name = base
        var n = 2
        while taken.contains(name) {
            name = "\(base)_\(n)"
            n += 1
        }
        return name
    }

    static func freshVariable(_ base: String, taken: Set<String>) -> String {
        var name = "$\(base)"
        var n = 2
        while taken.contains(name) {
            name = "$\(base)\(n)"
            n += 1
        }
        return name
    }
}
