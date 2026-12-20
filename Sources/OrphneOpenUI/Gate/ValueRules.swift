// Gate step 5: our value rules.
//
// The OpenUI parser checks types and enum values and nothing else. It prints `Int` as `number`, has no ranges,
// and knows nothing about the canvas. Everything below is what it cannot check: that numbers make sense, that
// every name points at something drawn, and that a reading reaches no further than the mark it came from.

enum ValueRules {
    /// - Parameter followers: the statements that compute with a `$variable` (`0.2 + 0.6 * $dreamy`). A fader that
    ///   is one of them follows that variable's fader, and is the one kind of control with no variable of its own.
    static func check(_ config: FreehandConfig, canvas: Gate.Canvas, limits: GateLimits, followers: Set<String> = []) -> [GateIssue] {
        var rules = Rules(canvas: canvas, limits: limits, config: config, followers: followers)
        rules.run()
        return rules.issues
    }
}

private struct Rules {
    let canvas: Gate.Canvas
    let limits: GateLimits
    let config: FreehandConfig
    let followers: Set<String>
    var issues: [GateIssue] = []
    /// Who has read each mark so far, and on which lane (a panel has none).
    var owners: [String: [(reading: String, lane: String)]] = [:]

    var loop: Double { canvas.description.loopBeats }

    mutating func add(_ code: String, _ statement: String?, _ path: String? = nil, _ message: String) {
        issues.append(GateIssue(step: .values, code: code, statement: statement, path: path, message: message))
    }

    mutating func run() {
        lanes()
        inks()
        slices()
        readings()
        controls()
        panels()
    }

    // MARK: Lanes and inks

    mutating func lanes() {
        var seen: [String: String] = [:]
        for lane in config.lanes {
            laneExists(lane.name, statement: lane.id, path: "/name")
            if let first = seen[lane.name] {
                add("duplicate-lane", lane.id, "/name", "the lane \"\(lane.name)\" is already set up by \(first); one Lane statement per lane")
            } else {
                seen[lane.name] = lane.id
            }
            range(lane.snap, 0...1, "snap", statement: lane.id)
            range(lane.swingMs, 0...100, "swingMs", statement: lane.id)
            // TONAL: a key or a scale is for a lane with notes.
            if lane.key != nil || lane.scale != nil, canvas.description.lane(named: lane.name) != nil, !hasNotes(lane.name) {
                add("tonal", lane.id, lane.key != nil ? "/key" : "/scale", "\(describe(lane: lane.name)) has no notes: a key or a scale means nothing on it")
            }
        }
    }

    /// Whether the canvas says the lane has notes of its own (a bass, a lead).
    func hasNotes(_ lane: String) -> Bool { canvas.description.lane(named: lane)?.tonal != nil }

    mutating func inks() {
        var seen: [InkColour: String] = [:]
        for ink in config.inks {
            if let first = seen[ink.colour] {
                add("duplicate-ink", ink.id, "/colour", "\(ink.colour.rawValue) is already defined by \(first); one Ink per colour")
            } else {
                seen[ink.colour] = ink.id
            }
            if !(ink.min >= 0 && ink.min < ink.max && ink.max <= 1) {
                add("ink-range", ink.id, "/min", "min \(format(ink.min)) and max \(format(ink.max)) must satisfy 0 <= min < max <= 1")
            }
            // An effect ink is shared by every lane on the canvas, and drives its target on the lanes that accept
            // it. It has to mean something somewhere.
            if !config.lanes.isEmpty, !config.lanes.contains(where: { accepts($0.name, ink.target) }) {
                add("target", ink.id, "/target", "\"\(ink.target.rawValue)\" does not apply to any lane of this patch")
            }
        }
    }

    mutating func slices() {
        var seenLanes: [String: String] = [:]
        for slices in config.slices {
            guard laneListed(slices.lane, statement: slices.id, path: "/lane") else { continue }
            if let first = seenLanes[slices.lane] {
                add("duplicate-slices", slices.id, "/lane", "\(slices.lane) already has its slices grouped by \(first)")
            } else {
                seenLanes[slices.lane] = slices.id
            }
            let cuts = canvas.description.lane(named: slices.lane)?.sliceCuts ?? []
            if cuts.isEmpty {
                add("unknown-slice", slices.id, "/lane", "\(slices.lane) has no slices: nothing is cut on that lane")
                continue
            }
            let count = cuts.count + 1
            var used = Set<Int>()
            for (g, group) in slices.groups.enumerated() {
                for index in group.slices {
                    if index < 0 || index >= count {
                        add("unknown-slice", slices.id, "/groups/\(g)/slices", "there is no slice \(index) on \(slices.lane): it has \(count), numbered from 0")
                    } else if !used.insert(index).inserted {
                        add("duplicate-slice", slices.id, "/groups/\(g)/slices", "slice \(index) is in two groups")
                    }
                }
            }
        }
    }

    // MARK: Readings

    mutating func readings() {
        for op in config.ops {
            if op.says.count > limits.maxSaysLength {
                add("says", op.id, "/says", "says is \(op.says.count) characters; at most \(limits.maxSaysLength)")
            }
            let spanOK = span(op.span, statement: op.id)
            let laneOK = laneListed(op.lane, statement: op.id, path: "/lane")

            // Marks: each one drawn, and each one read once.
            var drawn: [CanvasDescription.DrawnMark] = []
            if op.marks.isEmpty {
                add("unknown-mark", op.id, "/marks", "marks is empty; a reading names the drawn mark it came from")
            }
            for id in op.marks {
                guard let mark = canvas.description.mark(id: id) else {
                    add("unknown-mark", op.id, "/marks", "there is no drawn mark \"\(id)\" on this canvas")
                    continue
                }
                // A shared roll has a single rate and one Stutter on each
                // addressed lane. Keep old multi-lane line programs loadable.
                if mark.writtenRoll == true {
                    guard case .stutter = op.action else {
                        add("roll-action", op.id, "/marks", "a written roll requires Stutter")
                        continue
                    }
                }
                let earlier = (owners[id] ?? []).filter { $0.reading != op.id }
                if let first = earlier.first {
                    let perLane = (mark.kind == .line || mark.writtenRoll == true)
                        && mark.lanes(covering: limits.minLaneCoverage).count > 1
                    if !perLane {
                        add("mark-reused", op.id, "/marks", "mark \(id) already belongs to \(first.reading); one reading per mark")
                        continue
                    }
                    if let same = earlier.first(where: { $0.lane == op.lane }) {
                        add("mark-reused", op.id, "/marks", "mark \(id) already has a reading on \(op.lane) (\(same.reading)); one reading per addressed lane")
                        continue
                    }
                }
                owners[id, default: []].append((op.id, op.lane))
                drawn.append(mark)
            }

            switch op.action {
            case .stutter(let rate):
                range(Double(rate), ProgramCompiler.Range.stutterRate, "rate", statement: op.id)
            case .repeatCell(let steps, let until):
                if spanOK, let steps {
                    for step in steps where !(step >= 0 && step < op.span.length) {
                        add("span", op.id, "/steps", "step \(format(step)) is outside the cell: offsets run from 0 up to (not including) \(format(op.span.length))")
                    }
                }
                if let until, !(until >= op.span.to && until <= loop) {
                    add("span", op.id, "/until", "until: \(format(until)) must be at or after the cell end (\(format(op.span.to))) and within the loop (\(format(loop)))")
                }
            case .copy(let at, _, let toLane):
                if !(at >= 0 && at < loop) {
                    add("span", op.id, "/at", "at: \(format(at)) is outside the loop (0-\(format(loop)))")
                }
                if let toLane { _ = laneListed(toLane, statement: op.id, path: "/toLane") }
            case .feel(let kind, let amount):
                range(amount, ProgramCompiler.Range.amount, "amount", statement: op.id)
                // A vibrato waves the pitch of a held line: only a lead has one. (A lane the canvas does not
                // describe is another rule's to name.)
                if kind == .vibrato, canvas.description.lane(named: op.lane) != nil, !W0Templates.isLine(op.lane, on: canvas.description) {
                    add("tonal", op.id, "/kind", "\"vibrato\" does not apply to \(describe(lane: op.lane)): only a lead's line has a pitch to wave")
                }
            case .accent(let amount):
                range(amount, ProgramCompiler.Range.amount, "amount", statement: op.id)
            case .ramp(let target, let start, let end):
                range(start, 0...1, "start", statement: op.id)
                range(end, 0...1, "end", statement: op.id)
                if laneOK, !accepts(op.lane, target.inkTarget) {
                    add("target", op.id, "/target", "\"\(target.rawValue)\" does not apply to \(describe(lane: op.lane))")
                }
            case .mute:
                break
            }

            if spanOK, !drawn.isEmpty { scope(op, drawn) }
        }
    }

    /// A reading reaches no further than the marks it came from, give or take one 16th: not in beats, and not
    /// onto another lane. This is what keeps a model, or a scribbled word, from widening what a mark asked for.
    mutating func scope(_ op: FreehandOp, _ drawn: [CanvasDescription.DrawnMark]) {
        let from = drawn.map(\.span.from).min() ?? 0
        let to = drawn.map(\.span.to).max() ?? 0
        let tolerance = limits.scopeTolerance
        let names = drawn.map(\.id).joined(separator: ", ")
        let reach = "\(names) (\(format(from))-\(format(to)))"
        if op.span.from < from - tolerance || op.span.to > to + tolerance {
            add("scope", op.id, op.span.from < from - tolerance ? "/from" : "/to",
                "beats \(format(op.span.from))-\(format(op.span.to)) reach past its mark \(reach); a reading covers only what its mark covers")
        }
        let lanes = Set(drawn.flatMap { $0.lanes(covering: limits.minLaneCoverage) })
        guard !lanes.isEmpty else { return }
        if !lanes.contains(op.lane) {
            if drawn.contains(where: { $0.lanes.contains(op.lane) }) {
                add("scope", op.id, "/lane", "its mark \(names) only dips into \(op.lane); a reading sits on a lane the mark covers (\(lanes.sorted().joined(separator: ", ")))")
            } else {
                add("scope", op.id, "/lane", "\(op.lane) is not a lane its mark \(names) lies over (\(lanes.sorted().joined(separator: ", ")))")
            }
        }
        if case .copy(let at, _, let toLane) = op.action {
            if at < from - tolerance || at > to + tolerance {
                add("scope", op.id, "/at", "at: \(format(at)) is outside its mark \(reach)")
            }
            if let toLane, !lanes.contains(toLane) {
                add("scope", op.id, "/toLane", "\(toLane) is not a lane its mark \(names) lies over (\(lanes.sorted().joined(separator: ", ")))")
            }
        }
    }

    // MARK: Controls

    mutating func controls() {
        // Rows, not copies (`GateLimits.rows`): a fader put on three instruments is one fader to the performer.
        let rows = GateLimits.rows(config.controls)
        if rows > limits.maxControls {
            add("cap", nil, nil, "\(rows) controls; at most \(limits.maxControls)")
        }
        let pins = config.controls.filter { $0.span != nil }.count
        if pins > limits.maxPins {
            add("cap", nil, nil, "\(pins) pinned controls; at most \(limits.maxPins)")
        }
        for control in config.controls {
            if let pinned = control.span { _ = span(pinned, statement: control.statement) }
            guard case .fader(let target, let lane) = control.kind else {
                if control.variable == nil {
                    add("unbound", control.statement, nil, "a switch is bound to a $variable, so the performer's value is kept beside the program; write `$name` and declare it")
                }
                continue
            }
            if control.variable == nil {
                // A fader with no variable of its own is only ever a follower: a statement of its own whose value
                // is computed from another fader's variable. It has to stay on its travel wherever that one goes.
                guard control.id == control.statement, followers.contains(control.id) else {
                    add("unbound", control.statement, nil, "a control is bound to a $variable, so the performer's value is kept beside the program; write `$name` and declare it. "
                        + "(A fader that follows another is a statement of its own, with its value computed from that fader's $variable.)")
                    continue
                }
                range(control.value, ControlRange.of(target), "value", statement: control.statement)
            }
            if let lane {
                guard laneListed(lane, statement: control.statement, path: "/lane") else { continue }
                if let inkTarget = target.inkTarget, !accepts(lane, inkTarget) {
                    add("target", control.statement, "/target", "\"\(target.rawValue)\" does not apply to \(describe(lane: lane))")
                }
                if ControlTarget.tonalOnly.contains(target), !hasNotes(lane) {
                    add("target", control.statement, "/target", "\"\(target.rawValue)\" does not apply to \(describe(lane: lane)): it has no notes")
                } else if target == .vibratoRate, !W0Templates.isLine(lane, on: canvas.description) {
                    add("target", control.statement, "/target", "\"vibratoRate\" does not apply to \(describe(lane: lane)): only a lead's line has a vibrato")
                }
            } else if ControlTarget.tonalOnly.contains(target) {
                // With no lane it moves every lane that has notes: there has to be one.
                if !canvas.description.lanes.contains(where: { $0.tonal != nil }) {
                    add("target", control.statement, "/target", "\"\(target.rawValue)\" needs a lane with notes (a bass, a lead); this canvas has none")
                }
            } else if canvas.canvasTargets.contains(target) {
                continue   // the canvas's own control: it needs no lane to apply to
            } else if let inkTarget = target.inkTarget, !config.lanes.isEmpty, !config.lanes.contains(where: { accepts($0.name, inkTarget) }) {
                add("target", control.statement, "/target", "\"\(target.rawValue)\" does not apply to any lane of this patch")
            }
        }
    }

    // MARK: Panels

    /// A summoned panel is held to its word the way a reading is held to its mark: it names the one word it came
    /// from, that word is read once, and its faders reach only the lane the word lies over (every lane, when it
    /// lies over none). So a word can add controls, and nothing wider than where it was written. The one thing
    /// wider is what is the whole canvas's anyway (`Gate.Canvas.canvasTargets`): a send has no lane to name.
    mutating func panels() {
        if config.panels.count > limits.maxPanels {
            add("cap", nil, nil, "\(config.panels.count) panels; at most \(limits.maxPanels)")
        }
        for panel in config.panels {
            if panel.title.count > limits.maxSaysLength {
                add("says", panel.id, "/title", "title is \(panel.title.count) characters; at most \(limits.maxSaysLength)")
            }
            // Rows, not copies: a word for hits on three instruments has each of its faders three times, and the
            // performer sees and moves one row of each (Dec 16: `delay` on circled hits of three instruments was 9).
            let known = panel.controls.compactMap { id in config.controls.first { $0.id == id } }
            let rows = GateLimits.rows(known) + (panel.controls.count - known.count)
            if panel.controls.isEmpty || rows > limits.maxPanelControls {
                add("cap", panel.id, "/controls", "a panel holds 1 to \(limits.maxPanelControls) controls, not \(rows)")
            }
            guard panel.marks.count == 1, let id = panel.marks.first else {
                add("unknown-mark", panel.id, "/marks", "a panel names the one written word it was summoned by")
                continue
            }
            guard let word = canvas.description.mark(id: id) else {
                add("unknown-mark", panel.id, "/marks", "there is no drawn mark \"\(id)\" on this canvas")
                continue
            }
            if let first = (owners[id] ?? []).first(where: { $0.reading != panel.id }) {
                add("mark-reused", panel.id, "/marks", "mark \(id) already belongs to \(first.reading); one reading or panel per mark")
                continue
            }
            owners[id, default: []].append((panel.id, ""))
            let lanes = word.lanes(covering: limits.minLaneCoverage)
            for control in config.controls where control.panel == panel.id {
                guard case .fader(let target, let lane) = control.kind else { continue }
                if lane == nil, canvas.canvasTargets.contains(target) { continue }
                switch (lane, lanes.isEmpty) {
                case (nil, true):
                    break
                case (let lane?, true):
                    add("scope", control.statement, "/controls", "its word \(id) lies over no lane, so its faders are for every lane; \(lane) is out of reach")
                case (nil, false):
                    add("scope", control.statement, "/controls", "its word \(id) lies over \(lanes.joined(separator: ", ")); each fader names that lane")
                case (let lane?, false):
                    if !lanes.contains(lane) {
                        add("scope", control.statement, "/controls", "\(lane) is not a lane its word \(id) lies over (\(lanes.joined(separator: ", ")))")
                    }
                }
            }
        }
    }

    // MARK: Shared checks

    @discardableResult
    mutating func laneExists(_ name: String, statement: String, path: String) -> Bool {
        if canvas.description.lane(named: name) != nil { return true }
        let lanes = canvas.description.lanes.map(\.name).joined(separator: ", ")
        add("unknown-lane", statement, path, "there is no lane \"\(name)\" on this canvas (lanes: \(lanes))")
        return false
    }

    /// The lane is on the canvas and one of the patch's lanes.
    mutating func laneListed(_ name: String, statement: String, path: String) -> Bool {
        guard laneExists(name, statement: statement, path: path) else { return false }
        if config.lanes.contains(where: { $0.name == name }) { return true }
        add("unlisted-lane", statement, path, "the lane for \"\(name)\" is not in Patch's lanes")
        return false
    }

    @discardableResult
    mutating func span(_ span: BeatSpan, statement: String) -> Bool {
        if span.from < 0 {
            add("span", statement, "/from", "from: \(format(span.from)) is before the loop start (0)")
            return false
        }
        if span.to > loop {
            add("span", statement, "/to", "to: \(format(span.to)) is past the loop end (\(format(loop)))")
            return false
        }
        if !(span.from < span.to) {
            add("span", statement, "/from", "from: \(format(span.from)) must be before to: \(format(span.to))")
            return false
        }
        return true
    }

    mutating func range(_ value: Double, _ range: ClosedRange<Double>, _ name: String, statement: String) {
        if !range.contains(value) {
            add("range", statement, "/\(name)", "\(name): \(format(value)) is outside \(format(range.lowerBound))-\(format(range.upperBound))")
        }
    }

    func accepts(_ lane: String, _ target: Target) -> Bool {
        (canvas.targets[lane] ?? []).contains(target)
    }

    func describe(lane: String) -> String {
        guard let family = canvas.description.lane(named: lane)?.family, family != lane else { return "\"\(lane)\"" }
        return "\"\(lane)\" (\(family))"
    }
}
