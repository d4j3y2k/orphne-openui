// Cheap mistakes: the patches that take back, or read again, something the mark pen made. Each is plain program text for the gate, written with no model.

extension W0Templates {
    /// What a scribble may remove: the things the pen itself made. Lanes, inks and slices are never removed
    /// this way.
    static let removable = ["Stutter", "Repeat", "Copy", "Feel", "Ramp", "Accent", "Mute", "Fader", "Toggle", "Pin", "Panel"]

    /// Scribbling out: the patch that removes readings, controls or panels by name, with whatever only they used
    /// (a panel's or a pin's own controls, and `$variables` nothing else reads). Nil if a name is not one of
    /// those, or if another statement still needs it.
    public static func remove(_ names: [String], program: String) -> String? {
        let statements = ProgramText.statements(in: program)
        func statement(_ name: String) -> ProgramStatement? { statements.first { $0.name == name } }
        func isCall(_ statement: ProgramStatement, _ callees: [String]) -> Bool {
            callees.contains { ProgramText.arguments(of: statement.expression, callee: $0) != nil }
        }
        var going: [String] = []
        for name in names where !going.contains(name) {
            guard let found = statement(name), isCall(found, removable) else { return nil }
            going.append(name)
        }
        guard !going.isEmpty else { return nil }
        going += ownPins(of: Set(going), in: statements).map(\.name).filter { !going.contains($0) }
        // A control a panel or a pin names by reference goes with it, if nothing else lists it.
        var index = 0
        while index < going.count {
            let holder = going[index]
            index += 1
            guard let found = statement(holder) else { continue }
            for name in ProgramText.references(in: found.expression).statements where !going.contains(name) {
                guard let control = statement(name), isCall(control, ["Fader", "Toggle"]) else { continue }
                let listedElsewhere = statements.contains { other in
                    !going.contains(other.name) && other.name != name && ProgramText.references(in: other.expression).statements.contains(name)
                }
                if !listedElsewhere { going.append(name) }
            }
        }
        // Only the root may still name what goes: the gate takes a deleted name out of its lists.
        let needed = statements.contains { other in
            other.name != "root" && !other.isState && !going.contains(other.name)
                && ProgramText.references(in: other.expression).statements.contains(where: going.contains)
        }
        guard !needed else { return nil }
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

    /// The statement a scribble on a control removes: the control's own, or the pin that holds it. Nil for a
    /// reading's own fader (the reading is what goes) and for a control inside a panel (the panel is).
    public static func owner(ofControl id: String, program: String) -> String? {
        let statements = ProgramText.statements(in: program)
        guard let control = statements.first(where: { $0.name == id }) else { return nil }
        guard ["Fader", "Toggle", "Pin"].contains(where: { ProgramText.arguments(of: control.expression, callee: $0) != nil }) else { return nil }
        let holder = statements.first { other in
            ProgramText.arguments(of: other.expression, callee: "Pin") != nil && ProgramText.references(in: other.expression).statements.contains(id)
        }
        return holder?.name ?? id
    }

    /// The readings the program has from one drawn mark, by name.
    public static func readings(of mark: String, program: String) -> [String] {
        ProgramText.statements(in: program).filter { found in
            !found.isState && found.expression.contains("[\"\(mark)\"]") && ProgramText.arguments(of: found.expression, callee: "Panel") == nil
        }.map(\.name)
    }

    // MARK: Read as…

    /// One other way to read a mark: the word for it (`mute`) and the request that reads it so.
    public struct Rereading: Sendable, Equatable {
        /// The word for the other reading (`mute`).
        public var label: String
        /// The same mark, as a request for that reading.
        public var request: MarkRequest
    }

    /// Old scores can still display their readings. Shapes are no longer commands.
    public static func rereadings(of request: MarkRequest, ends: (start: Double, end: Double)? = nil) -> [Rereading] { [] }

    /// A written roll can be moved to a different instrument.
    public static func reaimings(of request: MarkRequest) -> [Rereading] {
        guard request.isWrittenRoll, let aim = request.aim else { return [] }
        let narrower = aim.lanes.count > 1 ? aim.lanes.map { (label: "\($0) only", lane: $0) } : []
        return (narrower + aim.others.map { (label: "on \($0)", lane: $0) }).map {
            Rereading(label: $0.label, request: request.aimed(aim.only($0.lane)))
        }
    }

    /// Reading a mark again as another shape, or on another instrument: the template's patch for it, which
    /// replaces the mark's reading by name, and takes away what the old reading alone used (its `$variable`, and
    /// a line's readings on other lanes).
    public static func reread(_ request: MarkRequest, program: String, canvas: CanvasDescription,
                              limits: GateLimits = .standard, current: FreehandOp.Action? = nil) -> TemplatePatch? {
        guard var patch = patch(for: request, program: program, canvas: canvas, limits: limits, current: current) else { return nil }
        let statements = ProgramText.statements(in: program)
        let written = ProgramText.statements(in: patch.text)
        let names = Set(readings(of: request.mark.id, program: program))
        let old = statements.filter { names.contains($0.name) } + ownPins(of: names, in: statements)
        let oldNames = Set(old.map(\.name))
        var lines = old.filter { found in !written.contains { $0.name == found.name } }.map { "\($0.name) = null" }
        let stillRead = Set(statements.filter { !$0.isState && !oldNames.contains($0.name) }.flatMap { ProgramText.references(in: $0.expression).variables })
            .union(written.filter { !$0.isState }.flatMap { ProgramText.references(in: $0.expression).variables })
        for found in old {
            for variable in ProgramText.references(in: found.expression).variables where !stillRead.contains(variable) && !lines.contains("\(variable) = null") {
                lines.append("\(variable) = null")
            }
        }
        guard !lines.isEmpty else { return patch }
        var text = patch.text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        text.insert(contentsOf: lines, at: max(text.count - 1, 0))
        patch.text = text.joined(separator: "\n")
        return patch
    }
}
